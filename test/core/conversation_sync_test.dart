import 'dart:convert';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/assistant/application/conversation_controller.dart';
import 'package:diexu/features/assistant/domain/assistant_conversation.dart';
import 'package:diexu/features/assistant/domain/assistant_turn.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'batch_import_test.dart' show DraftDatabase;
import 'profile_sync_test.dart' show ProfileAuth, ProfileAccount;

void main() {
  test(
    'history queues offline, restores on another device, isolates accounts and synchronizes deletion',
    () async {
      dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test');
      final records = <String, Map<String, Map<String, Object?>>>{};
      final versions = <String, Map<String, int>>{};
      final deleted = <String, Set<String>>{};
      var offline = false;
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          if (offline) throw StateError('offline');
          final owner = request.headers['Authorization']!.replaceFirst(
            'Bearer token-',
            '',
          );
          final rows = records.putIfAbsent(owner, () => {}),
              v = versions.putIfAbsent(owner, () => {}),
              d = deleted.putIfAbsent(owner, () => {});
          Object result;
          if (request.url.path.endsWith('closet_chat_snapshot') ||
              request.url.path.endsWith('closet_chat_snapshot_delta')) {
            result = {
              'rows': rows.values.toList(),
              'versions': v,
              'deleted': d.toList(),
            };
          } else {
            expect(request.url.path, endsWith('closet_chat_apply'));
            final command =
                (jsonDecode(request.body) as Map)['p_command'] as Map;
            final id = command['op'] == 'delete'
                ? command['id'] as String
                : command['value']['id'] as String;
            if (command['_base'][id] != (v[id] ?? 0)) {
              result = {'status': 'conflict', 'deleted': d.contains(id)};
            } else {
              v[id] = (v[id] ?? 0) + 1;
              if (command['op'] == 'delete') {
                rows.remove(id);
                d.add(id);
              } else {
                rows[id] = {
                  ...Map<String, Object?>.from(command['value'] as Map),
                  'sync_version': v[id],
                };
              }
              result = {
                'status': 'ok',
                'versions': {id: v[id]},
              };
            }
          }
          return http.Response(
            jsonEncode(result),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(client.close);
      Future<ProviderContainer> device(
        String owner, {
        DraftDatabase? db,
      }) async {
        final auth = ProfileAuth()..owner = owner;
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db ?? DraftDatabase(owner)),
            cloudBaseClientProvider.overrideWithValue(client),
            authRepositoryProvider.overrideWithValue(auth),
            authSessionProvider.overrideWith(ProfileAccount.new),
          ],
        );
        addTearDown(c.dispose);
        await c.read(authSessionProvider.future);
        await c.read(conversationsProvider.future);
        return c;
      }

      final db = DraftDatabase('10001');
      final a = await device('10001', db: db);
      offline = true;
      final now = DateTime(2026);
      final conversation = AssistantConversation(
        id: 'chat',
        title: '通勤',
        createdAt: now,
        updatedAt: now,
        requiredItemId: 'shirt',
        requiredItemName: '白衬衫',
        turns: [
          const AssistantTurn(role: 'user', text: '通勤'),
          const AssistantTurn(
            role: 'assistant',
            text: '**推荐**',
            proposals: [
              OutfitProposal(
                id: 'proposal',
                title: '推荐',
                reason: '适合通勤',
                itemIds: ['shirt'],
                status: 'rejected',
                feedback: '风格不喜欢',
              ),
            ],
          ),
        ],
        pendingMessage: '换一套',
      );
      await a.read(conversationsProvider.notifier).save(conversation);
      await a.read(conversationsProvider.notifier).refresh();
      expect(a.read(syncStatusProvider)['assistant_sessions']!.pending, 1);
      final reopened = await device('10001', db: db);
      expect(
        (await reopened.read(
          conversationsProvider.future,
        )).single.pendingMessage,
        '换一套',
      );
      offline = false;
      await reopened.read(conversationsProvider.notifier).refresh();
      final b = await device('10001');
      await b.read(conversationsProvider.notifier).refresh();
      final restored = (await b.read(conversationsProvider.future)).single;
      expect(restored.requiredItemId, 'shirt');
      expect(restored.turns.last.proposals.single.status, 'rejected');
      expect(restored.turns.last.proposals.single.feedback, '风格不喜欢');
      final other = await device('10002');
      await other.read(conversationsProvider.notifier).refresh();
      expect(await other.read(conversationsProvider.future), isEmpty);
      await b.read(conversationsProvider.notifier).remove(restored.id);
      await b.read(conversationsProvider.notifier).refresh();
      await a.read(conversationsProvider.notifier).refresh();
      expect(await a.read(conversationsProvider.future), isEmpty);
      final old = await device('10001');
      await old.read(conversationsProvider.notifier).refresh();
      expect(await old.read(conversationsProvider.future), isEmpty);
    },
  );
}
