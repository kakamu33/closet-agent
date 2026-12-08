import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/core/sync/sync_commands.dart';

class MemoryJournal implements SyncJournal {
  final entries = <String, String>{};
  @override
  Future<Json?> readSyncState(String name) async => entries[name] == null
      ? null
      : Map<String, Object?>.from(jsonDecode(entries[name]!) as Map);
  @override
  Future<void> writeSyncState(String name, Json state) async {
    entries[name] = jsonEncode(state);
  }
}

void main() {
  late MemoryJournal journal;
  late Map<String, String> local;
  late Map<String, String> remote;
  var offline = false;
  var crashLocal = false;
  late SyncCollection<String> collection;
  SyncCollection<String> make() => SyncCollection<String>(
    name: 'items',
    journal: journal,
    executor: SerialExecutor(),
    readLocal: () async => local.values.toList(),
    applyLocal: (cmd) async {
      if (crashLocal) throw StateError('disk interrupted');
      if (cmd['op'] == 'delete') {
        local.remove(cmd['id']);
      } else {
        local[cmd['id']! as String] = cmd['value']! as String;
      }
    },
    applyRemote: (cmd) async {
      if (offline) throw StateError('network down');
      if (cmd['op'] == 'delete') {
        remote.remove(cmd['id']);
      } else {
        remote[cmd['id']! as String] = cmd['value']! as String;
      }
    },
    fetchRemote: () async {
      if (offline) throw StateError('network down');
      return remote.values.toList();
    },
    replaceLocal: (values) async {
      local = Map.fromEntries(values.map((v) => MapEntry('a', v)));
    },
  );
  setUp(() {
    journal = MemoryJournal();
    local = {};
    remote = {};
    offline = false;
    crashLocal = false;
    collection = make();
  });

  test(
    'offline edit survives failed refresh and is uploaded on reconnect',
    () async {
      local['a'] = remote['a'] = 'old';
      offline = true;
      await collection.mutate({'op': 'save', 'id': 'a', 'value': 'new'});
      expect(await collection.synchronize(), ['new']);
      expect((await journal.readSyncState('items'))!['pending'], hasLength(1));
      offline = false;
      expect(await collection.synchronize(), ['new']);
      expect(remote['a'], 'new');
      expect((await journal.readSyncState('items'))!['pending'], isEmpty);
    },
  );

  test('journal repairs interrupted local write after restart', () async {
    crashLocal = true;
    await expectLater(
      collection.mutate({'op': 'save', 'id': 'a', 'value': 'recovered'}),
      throwsStateError,
    );
    crashLocal = false;
    collection = make();
    expect(await collection.load(), ['recovered']);
    await collection.synchronize();
    expect(remote['a'], 'recovered');
  });

  test('offline delete is not resurrected by stale remote data', () async {
    local['a'] = remote['a'] = 'old';
    offline = true;
    await collection.mutate({'op': 'delete', 'id': 'a'});
    expect(await collection.synchronize(), isEmpty);
    offline = false;
    expect(await collection.synchronize(), isEmpty);
    expect(remote, isEmpty);
  });

  test(
    'disposed account cannot accept new writes or fetch remote data',
    () async {
      collection.dispose();
      await expectLater(
        collection.mutate({'op': 'save', 'id': 'a', 'value': 'wrong user'}),
        throwsStateError,
      );
      expect(await collection.synchronize(), isEmpty);
      expect(remote, isEmpty);
    },
  );

  test(
    'concurrent refresh shares one operation and later mutation wins locally',
    () async {
      await collection.mutate({'op': 'save', 'id': 'a', 'value': 'first'});
      final first = collection.synchronize();
      expect(identical(first, collection.synchronize()), isTrue);
      final second = collection.mutate({
        'op': 'save',
        'id': 'a',
        'value': 'second',
      });
      await Future.wait([first, second]);
      expect(local['a'], 'second');
      await collection.synchronize();
      expect(remote['a'], 'second');
    },
  );
  test(
    'slow remote snapshot cannot overwrite an edit and does not block it',
    () async {
      final fetched = Completer<List<String>>();
      final started = Completer<void>();
      final slow = SyncCollection<String>(
        name: 'items',
        journal: journal,
        executor: SerialExecutor(),
        readLocal: () async => local.values.toList(),
        applyLocal: (cmd) async {
          local['a'] = cmd['value']! as String;
        },
        applyRemote: (_) async {},
        fetchRemote: () {
          started.complete();
          return fetched.future;
        },
        replaceLocal: (values) async {
          local['a'] = values.single;
        },
      );
      final refresh = slow.synchronize();
      await started.future;
      await slow
          .mutate({'op': 'save', 'value': 'edited while fetching'})
          .timeout(const Duration(seconds: 1));
      fetched.complete(['stale cloud snapshot']);
      expect(await refresh, ['edited while fetching']);
      expect((await journal.readSyncState('items'))!['pending'], hasLength(1));
    },
  );

  test(
    'acknowledging a slow upload does not discard a newer queued edit',
    () async {
      final upload = Completer<void>();
      final started = Completer<void>();
      final uploaded = <String>[];
      final slow = SyncCollection<String>(
        name: 'items',
        journal: journal,
        executor: SerialExecutor(),
        readLocal: () async => local.values.toList(),
        applyLocal: (cmd) async {
          local['a'] = cmd['value']! as String;
        },
        applyRemote: (cmd) async {
          if (uploaded.isEmpty) {
            started.complete();
            await upload.future;
          }
          uploaded.add(cmd['value']! as String);
        },
        fetchRemote: () async => [uploaded.last],
        replaceLocal: (values) async {
          local['a'] = values.single;
        },
      );
      await slow.mutate({'op': 'save', 'value': 'first'});
      final refresh = slow.synchronize();
      await started.future;
      await slow.mutate({'op': 'save', 'value': 'second'});
      upload.complete();
      expect(await refresh, ['second']);
      expect(uploaded, ['first', 'second']);
      expect((await journal.readSyncState('items'))!['pending'], isEmpty);
    },
  );
  test(
    'corrected edit can supersede a permanently rejected queued save',
    () async {
      final corrected = SyncCollection<String>(
        name: 'items',
        journal: journal,
        executor: SerialExecutor(),
        supersedes: supersedesCommand,
        readLocal: () async => local.values.toList(),
        applyLocal: (cmd) async {
          local['a'] = cmd['value']! as String;
        },
        applyRemote: (cmd) async {
          if (cmd['value'] == 'invalid') throw StateError('validation failed');
          remote['a'] = cmd['value']! as String;
        },
        fetchRemote: () async => remote.values.toList(),
        replaceLocal: (values) async {
          local['a'] = values.single;
        },
      );
      await corrected.mutate({'op': 'save', 'id': 'a', 'value': 'invalid'});
      await corrected.synchronize();
      expect((await journal.readSyncState('items'))!['pending'], hasLength(1));
      await corrected.mutate({'op': 'save', 'id': 'a', 'value': 'corrected'});
      expect(await corrected.synchronize(), ['corrected']);
      expect(remote['a'], 'corrected');
      expect((await journal.readSyncState('items'))!['pending'], isEmpty);
    },
  );
}
