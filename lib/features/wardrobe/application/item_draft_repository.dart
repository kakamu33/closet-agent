import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/dependencies.dart';
import '../../../core/database/app_database.dart';
import '../../../core/sync/sync_collection.dart';

final itemDraftRepositoryProvider = Provider<ItemDraftRepository>((ref) {
  final repository = ItemDraftRepository(ref.watch(databaseProvider));
  ref.onDispose(repository.dispose);
  return repository;
});

/// One account-scoped writer shared by form instances. Coalesce typing while
/// flush/read/save keep ordering and surface disk errors to callers.
class ItemDraftRepository {
  ItemDraftRepository(this.db);
  final AppDatabase db;
  final _writes = SerialExecutor();
  final _pending = <String, Map<String, Object?>>{};
  final _timers = <String, Timer>{};
  void stage(
    String key,
    Map<String, Object?> value, {
    void Function(Object)? onError,
  }) {
    _pending[key] = Map<String, Object?>.from(
      jsonDecode(jsonEncode(value)) as Map,
    );
    _timers.remove(key)?.cancel();
    _timers[key] = Timer(const Duration(milliseconds: 250), () {
      unawaited(
        flush(key).catchError((Object error) {
          onError?.call(error);
        }),
      );
    });
  }

  Future<void> flush(String key) {
    _timers.remove(key)?.cancel();
    final value = _pending.remove(key);
    return _writes.run(() async {
      if (value != null) {
        try {
          await db.runLocal(() => db.writeSyncState(key, value));
        } catch (_) {
          _pending.putIfAbsent(key, () => value);
          rethrow;
        }
      }
    });
  }

  Future<Map<String, Object?>?> read(String key) async {
    await flush(key);
    return db.readSyncState(key);
  }

  Future<void> clear(String key) {
    _timers.remove(key)?.cancel();
    _pending.remove(key);
    return _writes.run(() => db.runLocal(() => db.writeSyncState(key, {})));
  }

  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    for (final key in _pending.keys.toList()) {
      unawaited(flush(key).catchError((Object _) {}));
    }
  }
}
