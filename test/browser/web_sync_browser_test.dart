@TestOn('browser')
library;

import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:diexu/core/database/app_database_web.dart';
import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/features/auth/data/auth_store_web.dart';

void main() {
  test(
    'browser Web Locks serialize independent writers to the shared journal',
    () async {
      final id = 'web-lock-test-${DateTime.now().microsecondsSinceEpoch}';
      final a = AppDatabase(userId: id), b = AppDatabase(userId: id);
      addTearDown(a.clearLocalData);
      SyncCollection<String> make(AppDatabase db) => SyncCollection(
        name: 'items',
        journal: db,
        executor: SerialExecutor(),
        readLocal: () async => [],
        applyLocal: (_) async {},
        applyRemote: (_) async {},
        fetchRemote: () async => [],
        replaceLocal: (_) async {},
      );
      final first = make(a), second = make(b);
      await Future.wait([
        for (var i = 0; i < 30; i++)
          (i.isEven ? first : second).mutate({'op': 'save', 'id': '$i'}),
      ]);
      final pending = (await a.readSyncState('items'))!['pending'] as List;
      expect(pending, hasLength(30));
      expect(
        pending.map((command) => (command as Map)['_mutation']).toSet(),
        hasLength(30),
      );
    },
  );
  test('network synchronization has a separate shared browser lock', () async {
    final id = 'web-sync-test-${DateTime.now().microsecondsSinceEpoch}';
    final a = AppDatabase(userId: id), b = AppDatabase(userId: id);
    addTearDown(a.clearLocalData);
    final start = Completer<void>(), release = Completer<void>();
    var active = 0, peak = 0, calls = 0;
    SyncCollection<String> make(AppDatabase db) => SyncCollection(
      name: 'items',
      journal: db,
      executor: SerialExecutor(),
      readLocal: () async => [],
      applyLocal: (_) async {},
      applyRemote: (_) async {},
      fetchRemote: () async {
        active++;
        if (active > peak) peak = active;
        calls++;
        if (!start.isCompleted) start.complete();
        await release.future;
        active--;
        return [];
      },
      replaceLocal: (_) async {},
    );
    final one = make(a).synchronize();
    await start.future;
    final two = make(b).synchronize();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, 1);
    release.complete();
    await Future.wait([one, two]);
    expect(peak, 1);
    expect(calls, 2);
  });
  test('browser auth events notify only session changes', () async {
    var notifications = 0;
    final subscription = AuthStore().sessionChanges.listen(
      (_) => notifications++,
    );
    addTearDown(subscription.cancel);
    web.window.dispatchEvent(
      web.StorageEvent('storage', web.StorageEventInit(key: 'unrelated')),
    );
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 0);
    web.window.dispatchEvent(
      web.StorageEvent(
        'storage',
        web.StorageEventInit(key: 'diexu.cloudbase.auth.session.v1'),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 1);
  });
}
