import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/sync/synced_controller.dart';
import '../../../core/sync/sync_collection.dart';
import '../../../core/sync/sync_commands.dart';
import '../../../core/cloudbase/cloudbase_client.dart';
import '../domain/assistant_conversation.dart';

final conversationSyncProvider = Provider<SyncCollection<AssistantConversation>>(
  (ref) {
    final db = ref.watch(databaseProvider);
    final user = ref.watch(authSessionProvider).value;
    final auth = ref.watch(authRepositoryProvider);
    final client = ref.watch(cloudBaseClientProvider);
    Future<String> token() async {
      if (user == null ||
          !ref.mounted ||
          (await auth.currentUser())?.id != user.id) {
        throw const CloudBaseException('请登录后同步历史会话');
      }
      final token = await auth.currentAccessToken();
      if (!ref.mounted ||
          token == null ||
          (await auth.currentUser())?.id != user.id) {
        throw const CloudBaseException('账号已切换');
      }
      return token;
    }

    Future<List<AssistantConversation>> read() async =>
        ((await db.readSyncState('assistant_sessions_cache'))?['rows']
                    as List? ??
                [])
            .map(
              (v) => AssistantConversation.fromMap(
                Map<String, Object?>.from(v as Map),
              ),
            )
            .toList();
    Future<void> write(List<AssistantConversation> rows) => db.writeSyncState(
      'assistant_sessions_cache',
      {'rows': rows.map((r) => r.toMap()).toList()},
    );
    Future<Map<String, Object?>> request(
      String rpc, {
      Map<String, Object?>? command,
      Map<String, Object?>? parameters,
    }) async {
      final access = await token();
      try {
        final result = await client.requestObject(
          'POST',
          '/v1/rdb/rest/rpc/$rpc',
          accessToken: access,
          body: parameters ?? (command == null ? {} : {'p_command': command}),
        );
        await token();
        return result;
      } on CloudBaseException catch (error) {
        if (rpc == 'closet_chat_snapshot_delta') rethrow;
        if (error.statusCode == 404 || error.message.contains('PGRST202')) {
          throw const CloudBaseException(
            '历史会话已保存在本机；云端同步请执行数据库迁移 006_assistant_conversations.sql',
          );
        }
        rethrow;
      }
    }

    var deltaAvailable = true;
    Future<RemoteSnapshot<AssistantConversation>> snapshot() async {
      // Keep an authoritative remote base separate from the materialized local
      // cache, which may include conflicting pending edits.
      final previous =
          await db.readSyncState('assistant_remote_snapshot') ?? {};
      Map<String, Object?> data;
      if (deltaAvailable) {
        try {
          final delta = await request(
            'closet_chat_snapshot_delta',
            parameters: {'p_versions': previous['versions'] ?? {}},
          );
          final versions = delta['versions'] as Map;
          final deleted = (delta['deleted'] as List).cast<String>().toSet();
          final rows = <String, Map>{
            for (final row in previous['rows'] as List? ?? [])
              if (versions.containsKey((row as Map)['id']) &&
                  !deleted.contains(row['id']))
                row['id'] as String: row,
            for (final row in delta['rows'] as List)
              (row as Map)['id'] as String: row,
          };
          data = {...delta, 'rows': rows.values.toList()};
        } on CloudBaseException catch (error) {
          if (error.statusCode != 404 && !error.message.contains('PGRST202')) {
            rethrow;
          }
          deltaAvailable = false;
          data = await request('closet_chat_snapshot');
        }
      } else {
        data = await request('closet_chat_snapshot');
      }
      await token();
      await db.runLocal(
        () => db.writeSyncState('assistant_remote_snapshot', data),
      );
      return RemoteSnapshot(
        (data['rows']! as List)
            .map(
              (v) => AssistantConversation.fromMap(
                Map<String, Object?>.from(v as Map),
              ),
            )
            .toList(),
        (data['versions']! as Map).map(
          (k, v) => MapEntry(k as String, (v as num).toInt()),
        ),
        deleted: (data['deleted']! as List).cast<String>().toSet(),
      );
    }

    final collection = SyncCollection<AssistantConversation>(
      name: 'assistant_sessions',
      journal: db,
      executor: SerialExecutor(),
      supersedes: supersedesCommand,
      readLocal: read,
      replaceLocal: write,
      applyRemote: (_) async {},
      recoverLocal: () async => [
        for (final row in await read())
          if (row.syncVersion == 0) {'op': 'save', 'value': row.toMap()},
      ],
      applyLocal: (command) async {
        final rows = await read();
        if (command['op'] == 'delete') {
          await write(rows.where((r) => r.id != command['id']).toList());
        } else {
          final row = AssistantConversation.fromMap(
            Map<String, Object?>.from(command['value'] as Map),
          );
          await write([...rows.where((r) => r.id != row.id), row]);
        }
      },
      onAcknowledged: (versions) async => write([
        for (final row in await read())
          AssistantConversation.fromMap({
            ...row.toMap(),
            'sync_version': versions[row.id] ?? row.syncVersion,
          }),
      ]),
      onStatus: (status) {
        if (ref.mounted) {
          ref
              .read(syncStatusProvider.notifier)
              .update('assistant_sessions', status);
        }
      },
      commitRemote: (command) async {
        final result = await request('closet_chat_apply', command: command);
        if (result['status'] == 'conflict') {
          throw SyncConflictException(
            '此会话已在其他设备更新，请保留需要的版本',
            deleted: result['deleted'] == true,
          );
        }
        if (result['status'] != 'ok') {
          throw const CloudBaseException('历史会话同步未确认');
        }
        return (result['versions']! as Map).map(
          (k, v) => MapEntry(k as String, (v as num).toInt()),
        );
      },
      fetchSnapshot: snapshot,
      fetchRemote: () async => (await snapshot()).values,
    );
    ref.onDispose(collection.dispose);
    return collection;
  },
);
final conversationsProvider =
    AsyncNotifierProvider<ConversationController, List<AssistantConversation>>(
      ConversationController.new,
    );

class ConversationController extends SyncedController<AssistantConversation> {
  @override
  get collectionProvider => conversationSyncProvider;
  Future<void> save(AssistantConversation value, {String? expectedContent}) =>
      saveCommand((rows) {
        final current = rows.where((r) => r.id == value.id).firstOrNull;
        if (current != null &&
            expectedContent != null &&
            current.toMap()['content_json'] != expectedContent) {
          throw const SyncConflictException('此会话已更新，请从历史会话重新打开');
        }
        return {
          'op': 'save',
          'value': {
            ...value.toMap(),
            'sync_version': current?.syncVersion ?? value.syncVersion,
          },
        };
      });
  Future<void> remove(String id) => saveCommand(
    (rows) => {
      'op': 'delete',
      'id': id,
      '_base': {
        id: rows.where((r) => r.id == id).firstOrNull?.syncVersion ?? 0,
      },
    },
  );
}
