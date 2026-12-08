import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/core/sync/sync_commands.dart';
import 'package:diexu/core/sync/synced_controller.dart';
import 'package:diexu/core/sync/cloud_sync_protocol.dart';
import 'package:diexu/core/sync/reference_integrity.dart';
import 'package:diexu/core/database/app_database_native.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/outfits/domain/outfit.dart';

Json clone(Json value) =>
    Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);

class Journal implements SyncJournal {
  Json state = {'pending': <Json>[]};
  @override
  Future<Json?> readSyncState(String _) async => clone(state);
  @override
  Future<void> writeSyncState(String _, Json value) async {
    state = clone(value);
  }
}

class Server {
  final values = <String, Json>{};
  final versions = <String, int>{};
  final deleted = <String>{};
  final receipts = <String, Map<String, int>>{};
  Future<Map<String, int>> commit(Json cmd) async {
    final mutation = cmd['_mutation']! as String;
    if (receipts[mutation] case final result?) return result;
    final id = commandIds(cmd).single;
    if (deleted.contains(id)) {
      throw const SyncConflictException('deleted', deleted: true);
    }
    if (((cmd['_base'] as Map?)?[id] ?? 0) != (versions[id] ?? 0)) {
      throw const SyncConflictException('conflict');
    }
    versions[id] = (versions[id] ?? 0) + 1;
    if (cmd['op'] == 'delete') {
      values.remove(id);
      deleted.add(id);
    } else {
      values[id] = Map<String, Object?>.from(cmd['value'] as Map);
    }
    return receipts[mutation] = {id: versions[id]!};
  }

  Future<RemoteSnapshot<Json>> snapshot() async => RemoteSnapshot(
    [
      for (final entry in values.entries)
        {...entry.value, 'sync_version': versions[entry.key]},
    ],
    Map.of(versions),
    deleted: Set.of(deleted),
  );
}

SyncCollection<Json> device(
  Journal journal,
  Map<String, Json> local,
  Server server, {
  Future<Map<String, int>> Function(Json)? commit,
}) => SyncCollection(
  name: 'items',
  journal: journal,
  executor: SerialExecutor(),
  supersedes: supersedesCommand,
  readLocal: () async => local.values.map(clone).toList(),
  applyLocal: (cmd) async {
    if (cmd['op'] == 'delete') {
      local.remove(cmd['id']);
    } else {
      final v = Map<String, Object?>.from(cmd['value'] as Map);
      local[v['id'] as String] = v;
    }
  },
  applyRemote: (_) async {},
  commitRemote: commit ?? server.commit,
  fetchRemote: () async => (await server.snapshot()).values,
  fetchSnapshot: server.snapshot,
  replaceLocal: (rows) async {
    local.clear();
    for (final row in rows) {
      local[row['id'] as String] = clone(row);
    }
  },
);
Json save(String id, String name, int version) => {
  'op': 'save',
  'value': {'id': id, 'name': name, 'sync_version': version},
};

class Owner extends Notifier<String> {
  @override
  String build() => 'A';
  void change(String value) {
    state = value;
  }
}

final ownerProvider = NotifierProvider<Owner, String>(Owner.new);

class Harness {
  final ready = Completer<void>(), release = Completer<void>();
  final writes = <String, List<String>>{'A': [], 'B': []};
}

final harnessProvider = Provider((_) => Harness());
final sourceProvider = Provider<SyncCollection<String>>((ref) {
  final owner = ref.watch(ownerProvider), h = ref.watch(harnessProvider);
  final local = <String>[];
  final source = SyncCollection<String>(
    name: 'items',
    journal: Journal(),
    executor: SerialExecutor(),
    readLocal: () async {
      if (owner == 'A') {
        if (!h.ready.isCompleted) h.ready.complete();
        await h.release.future;
      }
      return local;
    },
    applyLocal: (cmd) async {
      h.writes[owner]!.add(cmd['value'] as String);
      local.add(cmd['value'] as String);
    },
    applyRemote: (_) async {},
    fetchRemote: () async => local,
    replaceLocal: (_) async {},
  );
  ref.onDispose(source.dispose);
  return source;
});

class Controller extends SyncedController<String> {
  @override
  Provider<SyncCollection<String>> get collectionProvider => sourceProvider;
  Future<void> save(String value) =>
      saveCommand((_) => {'op': 'save', 'value': value});
}

final controllerProvider = AsyncNotifierProvider<Controller, List<String>>(
  Controller.new,
);
void main() {
  test(
    'stable batch mutation retries do not duplicate outbox or cloud versions',
    () async {
      final journal = Journal();
      final server = Server();
      final local = <String, Json>{};
      final collection = device(journal, local, server);
      final command = {
        'op': 'save',
        'value': {'id': 'batch-item', 'name': 'shirt', 'sync_version': 0},
      };
      await collection.mutate(command, mutationId: 'batch-operation');
      await collection.mutate(command, mutationId: 'batch-operation');
      expect(journal.state['pending'], hasLength(1));
      await collection.synchronize();
      expect(server.values.length, 1);
      expect(server.versions['batch-item'], 1);
      await collection.mutate(command, mutationId: 'batch-operation');
      await collection.synchronize();
      expect(server.versions['batch-item'], 1);
      expect(journal.state['pending'], isEmpty);
    },
  );

  test(
    'account switch rejects A operation suspended before initialization',
    () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final h = c.read(harnessProvider);
      c.read(controllerProvider);
      await h.ready.future;
      final assertion = expectLater(
        c.read(controllerProvider.notifier).save('private-A'),
        throwsStateError,
      );
      c.read(ownerProvider.notifier).change('B');
      await c.read(controllerProvider.future);
      h.release.complete();
      await assertion;
      expect(h.writes['B'], isEmpty);
    },
  );
  test(
    'stale edit remains pending and cannot resurrect another device deletion',
    () async {
      final server = Server(), ja = Journal(), jb = Journal();
      final la = <String, Json>{}, lb = <String, Json>{};
      final a = device(ja, la, server), b = device(jb, lb, server);
      await a.mutate(save('id', 'old', 0));
      await a.synchronize();
      await b.synchronize();
      await b.mutate(save('id', 'offline', 1));
      await a.mutate({
        'op': 'delete',
        'id': 'id',
        '_base': {'id': 1},
      });
      await a.synchronize();
      await b.synchronize();
      expect(server.values, isEmpty);
      expect(lb['id']!['name'], 'offline');
      expect((jb.state['pending'] as List).single['_conflict'], true);
      final id = (jb.state['pending'] as List).single['_mutation'] as String;
      await expectLater(b.resolve(id, useLocal: true), throwsStateError);
      await b.resolve(id, useLocal: false);
      expect(lb, isEmpty);
    },
  );
  test(
    'different-field stale update conflicts and explicit local resolution rebases safely',
    () async {
      final server = Server(), ja = Journal(), jb = Journal();
      final la = <String, Json>{}, lb = <String, Json>{};
      final a = device(ja, la, server), b = device(jb, lb, server);
      await a.mutate(save('id', 'old', 0));
      await a.synchronize();
      await b.synchronize();
      final stale = save('id', 'old', 1);
      (stale['value'] as Map)['notes'] = 'new note';
      await a.mutate(stale);
      await b.mutate(save('id', 'new name', 1));
      await b.synchronize();
      await a.synchronize();
      expect(server.values['id']!['name'], 'new name');
      expect(la['id']!['notes'], 'new note');
      final mutation =
          (ja.state['pending'] as List).single['_mutation'] as String;
      await a.resolve(mutation, useLocal: true);
      expect(server.values['id']!['notes'], 'new note');
      expect(ja.state['pending'], isEmpty);
      expect(la['id']!['sync_version'], 3);
    },
  );
  test(
    'failure on one entity does not block deletion of an unrelated record',
    () async {
      final server = Server(), j = Journal();
      final local = <String, Json>{};
      final good = device(Journal(), {}, server);
      await good.mutate(save('other', 'old', 0));
      await good.synchronize();
      final c = device(
        j,
        local,
        server,
        commit: (cmd) async {
          if (commandIds(cmd).contains('bad')) {
            throw StateError('upload unavailable');
          }
          return server.commit(cmd);
        },
      );
      await c.mutate(save('bad', 'photo', 0));
      await c.mutate({
        'op': 'delete',
        'id': 'other',
        '_base': {'other': 1},
      });
      await c.synchronize();
      expect(server.values.containsKey('other'), false);
      expect(j.state['pending'], hasLength(1));
      expect((j.state['pending'] as List).single['_error'], contains('upload'));
    },
  );
  test(
    'sequential local edits rebase only after acknowledged predecessor',
    () async {
      final server = Server(), j = Journal();
      final local = <String, Json>{};
      final gate = Completer<void>(), started = Completer<void>();
      var calls = 0;
      final c = device(
        j,
        local,
        server,
        commit: (cmd) async {
          if (calls++ == 0) {
            started.complete();
            await gate.future;
          }
          return server.commit(cmd);
        },
      );
      await c.mutate(save('id', 'first', 0));
      final sync = c.synchronize();
      await started.future;
      await c.mutate(save('id', 'second', 0));
      gate.complete();
      await sync;
      expect(server.values['id']!['name'], 'second');
      expect(j.state['pending'], isEmpty);
      expect(local['id']!['sync_version'], 2);
    },
  );
  test(
    'a pre-protocol journal never guesses the latest remote version',
    () async {
      final server = Server();
      final seed = device(Journal(), {}, server);
      await seed.mutate(save('id', 'cloud', 0));
      await seed.synchronize();
      final j = Journal()
        ..state = {
          'pending': [
            {
              'op': 'save',
              'value': {'id': 'id', 'name': 'legacy edit'},
            },
          ],
        };
      final local = <String, Json>{};
      final c = device(j, local, server);
      await c.synchronize();
      expect(server.values['id']!['name'], 'cloud');
      expect(local['id']!['name'], 'legacy edit');
      expect(j.state['pending'], hasLength(1));
    },
  );
  test(
    'server protocol reads one consistent RPC snapshot beyond a page boundary',
    () async {
      dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test');
      final requests = <http.Request>[];
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'rows': [
                for (var i = 0; i < 205; i++) {'id': '$i'},
              ],
              'versions': {},
              'deleted': [],
            }),
            200,
          );
        }),
      );
      addTearDown(client.close);
      final rows = await CloudSyncProtocol(
        client,
      ).snapshot('items', 'test', (row) => row);
      expect(rows.values, hasLength(205));
      expect(requests, hasLength(1));
      expect(requests.single.url.path, endsWith('/rpc/closet_sync_snapshot'));
    },
  );
  group('real account-scoped SQLite', () {
    late Directory dir;
    late AppDatabase db;
    final now = DateTime.utc(2026);
    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      dir = await Directory.systemTemp.createTemp('closet-sync-regression-');
      await databaseFactory.setDatabasesPath(dir.path);
      db = AppDatabase(userId: 'A');
    });
    tearDown(() async {
      await (await db.instance).close();
      await dir.delete(recursive: true);
    });
    test(
      'upgrading a version 18 cache preserves records and adds server versions',
      () async {
        await db.saveItem(
          WardrobeItem(id: 'old', name: 'keep', createdAt: now, updatedAt: now),
        );
        final connection = await db.instance;
        for (final table in [
          'wardrobe_items',
          'outfits',
          'wardrobe_tags',
          'outfit_tags',
        ]) {
          await connection.execute(
            'ALTER TABLE $table DROP COLUMN sync_version',
          );
        }
        await connection.execute('ALTER TABLE wardrobe_items DROP COLUMN details_json');
        await connection.execute('PRAGMA user_version=18');
        await connection.close();
        db = AppDatabase(userId: 'A');
        final item = (await db.items()).single;
        expect(item.name, 'keep');
        expect(item.syncVersion, 0);
      },
    );
    test(
      'unknown legacy ownership is not claimed without explicit confirmation',
      () async {
        final legacy = AppDatabase();
        await legacy.saveItem(
          WardrobeItem(
            id: 'legacy',
            name: 'private old data',
            createdAt: now,
            updatedAt: now,
          ),
        );
        await (await legacy.instance).close();
        await db.importLegacyData();
        expect(await db.items(), isEmpty);
        expect(await db.hasLegacyDataForImport(), true);
        await db.importLegacyData(confirmed: true);
        expect((await db.items()).single.name, 'private old data');
      },
    );
    test(
      'acknowledged versions persist even when the following snapshot fails',
      () async {
        final item = WardrobeItem(
          id: 'ack',
          name: 'keep',
          createdAt: now,
          updatedAt: now,
        );
        final c = SyncCollection<WardrobeItem>(
          name: 'items',
          journal: db,
          executor: SerialExecutor(),
          readLocal: db.items,
          applyLocal: (cmd) => db.saveItem(
            WardrobeItem.fromMap(
              Map<String, Object?>.from(cmd['value'] as Map),
            ),
          ),
          applyRemote: (_) async {},
          commitRemote: (_) async => {'ack': 1},
          onAcknowledged: (versions) =>
              db.acknowledgeVersions('items', versions),
          fetchRemote: () async => throw StateError('snapshot unavailable'),
          replaceLocal: db.replaceItems,
        );
        await c.mutate({'op': 'save', 'value': item.toMap()});
        await c.synchronize();
        expect((await db.items()).single.syncVersion, 1);
        expect((await db.readSyncState('items'))!['pending'], isEmpty);
      },
    );
    test(
      'independent sources cannot overwrite the shared pending journal',
      () async {
        final second = AppDatabase(userId: 'A');
        SyncCollection<String> make(AppDatabase store) => SyncCollection(
          name: 'items',
          journal: store,
          executor: SerialExecutor(),
          readLocal: () async => [],
          applyLocal: (_) async {},
          applyRemote: (_) async {},
          fetchRemote: () async => [],
          replaceLocal: (_) async {},
        );
        await Future.wait([
          make(db).mutate({'op': 'save', 'id': 'first'}),
          make(second).mutate({'op': 'save', 'id': 'second'}),
        ]);
        expect((await db.readSyncState('items'))!['pending'], hasLength(2));
      },
    );
    test(
      'legacy local-only data gets a durable upload before snapshot replacement',
      () async {
        final old = AppDatabase();
        await old.saveItem(
          WardrobeItem(
            id: 'legacy',
            name: 'local only',
            createdAt: now,
            updatedAt: now,
          ),
        );
        await old.writeSyncState('outfits', {
          'pending': [
            {'op': 'delete', 'id': 'old-deleted'},
          ],
        });
        await (await old.instance).close();
        await db.importLegacyData(confirmed: true);
        expect((await db.readSyncState('outfits'))!['pending'], hasLength(1));
        WardrobeItem? remote;
        var uploads = 0;
        final c = SyncCollection<WardrobeItem>(
          name: 'items',
          journal: db,
          executor: SerialExecutor(),
          readLocal: db.items,
          recoverLocal: () async => [
            for (final item in await db.items())
              {'op': 'save', 'value': item.toMap()},
          ],
          applyLocal: (cmd) => db.saveItem(
            WardrobeItem.fromMap(
              Map<String, Object?>.from(cmd['value'] as Map),
            ),
          ),
          applyRemote: (_) async {},
          commitRemote: (cmd) async {
            uploads++;
            final map = Map<String, Object?>.from(cmd['value'] as Map)
              ..['sync_version'] = 1;
            remote = WardrobeItem.fromMap(map);
            return {'legacy': 1};
          },
          fetchRemote: () async => [if (remote != null) remote!],
          fetchSnapshot: () async =>
              RemoteSnapshot([if (remote != null) remote!], {'legacy': 1}),
          replaceLocal: db.replaceItems,
        );
        await c.synchronize();
        expect(uploads, 1);
        expect((await db.items()).single.name, 'local only');
        expect((await db.items()).single.syncVersion, 1);
        await c.load();
        expect((await db.readSyncState('items'))!['pending'], isEmpty);
      },
    );
    test(
      'pending outfit replay cannot restore a removed item reference',
      () async {
        await db.saveItem(
          WardrobeItem(
            id: 'item',
            name: 'shirt',
            createdAt: now,
            updatedAt: now,
          ),
        );
        final outfit = Outfit(
          id: 'look',
          name: 'look',
          occasion: '',
          season: '',
          tags: [],
          entries: [OutfitEntry(itemId: 'item', name: 'shirt')],
          createdAt: now,
          updatedAt: now,
        );
        final c = SyncCollection<Outfit>(
          name: 'outfits',
          journal: db,
          executor: SerialExecutor(),
          readLocal: () => db.outfits(),
          normalize: (cmd) => normalizeReferences(db, 'outfits', cmd),
          applyLocal: (cmd) => db.saveOutfit(
            Outfit.fromMap(Map<String, Object?>.from(cmd['value'] as Map)),
          ),
          applyRemote: (_) async {},
          fetchRemote: () async => [],
          replaceLocal: db.replaceOutfits,
        );
        await c.mutate({'op': 'save', 'value': outfit.toMap()});
        await db.runLocal(() async {
          await normalizeReferences(db, 'items', {
            'op': 'delete',
            'id': 'item',
          });
          await db.deleteItem('item');
        });
        await c.load();
        expect((await db.outfits()).single.entries.single.itemId, isNull);
        expect(await db.items(), isEmpty);
      },
    );
  });
}
