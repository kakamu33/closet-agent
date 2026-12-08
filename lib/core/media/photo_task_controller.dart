import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../cloudbase/cloudbase_client.dart';
import '../sync/sync_collection.dart';
import '../../features/wardrobe/data/background_removal_service.dart';
import '../../features/wardrobe/domain/wardrobe_item.dart';
import '../../features/wardrobe/batch/batch_import_controller.dart';
import 'photo_editor.dart';
import 'photo_task_runtime.dart';
import '../database/app_database.dart';

final photoTasksProvider = AsyncNotifierProvider.autoDispose
    .family<PhotoTasks, Map<String, Object?>, AppDatabase>(PhotoTasks.new);

class PhotoTasks extends AsyncNotifier<Map<String, Object?>> {
  PhotoTasks(this.database);
  final AppDatabase database;
  static const journalKey = 'photo_batch_task';
  final _writes = SerialExecutor();
  final _runtime = PhotoTaskRuntime();
  Map<String, Object?> _task = {};
  bool _alive = true, _running = false, _stop = false;
  bool get _active =>
      _alive && ref.mounted && identical(ref.read(databaseProvider), database);
  Completer<void>? _cancel;
  Completer<void>? _finished;
  Timer? _completionTimer;
  CloudBaseClient? _client;
  late Future<void> Function(Map<String, Object?>) _write;
  @override
  Future<Map<String, Object?>> build() async {
    final db = database;
    _alive = true;
    ref.onDispose(() {
      _completionTimer?.cancel();
      _alive = false;
      _stop = true;
      _client?.close();
      if (_cancel?.isCompleted == false) _cancel!.complete();
      unawaited(_runtime.end());
    });
    _write = (value) => db.runLocal(() => db.writeSyncState(journalKey, value));
    _task = await db.readSyncState(journalKey) ?? {};
    if (_task.isNotEmpty && _task['status'] == 'running') {
      _task['status'] = 'paused';
      // Only prepared commits survive. An interrupted network operation restarts.
      for (final row in entries) {
        if (row['status'] == 'processing') row['status'] = 'pending';
      }
      await _write(_task);
    }
    _scheduleNotice();
    return _snapshot();
  }

  List<Map<String, Object?>> get entries => (_task['entries'] as List? ?? [])
      .map((e) => e as Map<String, Object?>)
      .toList();
  Map<String, Object?> _snapshot() =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(_task)) as Map);
  Future<void> _persist() async {
    final snapshot = _snapshot();
    await _writes.run(() => _write(snapshot));
    if (_active) state = AsyncData(_snapshot());
  }

  void _scheduleNotice() {
    _completionTimer?.cancel();
    if (_task['status'] == 'done' && _task['notice_dismissed'] != true) {
      _completionTimer = Timer(const Duration(seconds: 5), () {
        if (_active) unawaited(dismissCompletion().catchError((Object _) {}));
      });
    }
  }

  Future<void> dismissCompletion() async {
    if (!_active || _task['status'] != 'done') return;
    _completionTimer?.cancel();
    _task['notice_dismissed'] = true;
    state = AsyncData(_snapshot());
    await _persist();
  }

  Future<void> start({
    required String scope,
    required List<String> ids,
    required bool removing,
    required bool allPhotos,
    bool cloud = false,
    int turns = 0,
    bool flipX = false,
    bool flipY = false,
  }) async {
    await future;
    if (_running || (_task.isNotEmpty && _task['status'] != 'done')) {
      throw StateError('请先继续或清除已有图片任务');
    }
    _task = {
      'scope': scope,
      'removing': removing,
      'all': allPhotos,
      'cloud': cloud,
      'turns': turns,
      'flipX': flipX,
      'flipY': flipY,
      'status': 'paused',
      'entries': ids
          .toSet()
          .map((id) => <String, Object?>{'id': id, 'status': 'pending'})
          .toList(),
    };
    await _persist();
    unawaited(resume());
  }

  Future<void> retryWithCloud({bool all = false}) async {
    if (_running) throw StateError('请先暂停任务');
    if (_task['removing'] != true) return;
    _task['cloud'] = true;
    if (all) {
      for (final row in entries) {
        row['status'] = 'pending';
        row.remove('before');
        row.remove('after');
        row.remove('error');
      }
    }
    _task['status'] = 'paused';
    await _persist();
    unawaited(resume());
  }

  Future<void> pause() async {
    if (!_active || _task.isEmpty) return;
    _stop = true;
    _client?.close();
    if (_cancel?.isCompleted == false) _cancel!.complete();
    _task['status'] = 'paused';
    await _persist();
    await _runtime.end();
  }

  Future<void> discard() async {
    final finished = _finished;
    await pause();
    if (_running && finished != null) await finished.future;
    await clear();
  }

  Future<void> clear() async {
    if (_running) throw StateError('请先暂停，等待保存结束');
    _task = {};
    await _persist();
  }

  Future<WardrobeItem?> readItem(String id) async {
    if (!_active) throw const _Paused();
    if (_task['scope'] == 'batch') {
      return (await ref.read(batchImportProvider.future))
          .where((r) => r.item.id == id && !r.submitted && !r.committing)
          .firstOrNull
          ?.item;
    }
    return (await ref.read(
      wardrobeItemsProvider.future,
    )).where((i) => i.id == id).firstOrNull;
  }

  Future<bool> _samePhotos(WardrobeItem a, WardrobeItem b) async {
    if (a.imagePaths.length != b.imagePaths.length) return false;
    final media = ref.read(cloudMediaStoreProvider);
    final token =
        await ref.read(authRepositoryProvider).currentAccessToken() ?? '';
    for (var i = 0; i < a.imagePaths.length; i++) {
      if (a.imagePaths[i] == b.imagePaths[i]) continue;
      final left = await media.read(a.imagePaths[i], token);
      final right = await media.read(b.imagePaths[i], token);
      if (sha256.convert(left) != sha256.convert(right)) return false;
    }
    return true;
  }

  Future<void> commitPrepared(Map<String, Object?> row) async {
    final before = WardrobeItem.fromMap(
      Map<String, Object?>.from(row['before'] as Map),
    );
    final after = WardrobeItem.fromMap(
      Map<String, Object?>.from(row['after'] as Map),
    );
    final current = await readItem(before.id);
    if (!_active) throw const _Paused();
    if (current == null) throw StateError('单品已删除或草稿已录入，已跳过');
    if (await _samePhotos(current, after)) return; // Lost acknowledgement.
    if (!await _samePhotos(current, before)) {
      throw StateError('照片已被另一次编辑修改，未覆盖新照片');
    }
    if (!_active) throw const _Paused();
    // Resolve local-to-cloud aliases without treating synchronization as an edit.
    final next = current.copyWith(
      imagePaths: after.imagePaths,
      details: current.details.copyWith(originals: after.details.originals),
      updatedAt: DateTime.now(),
    );
    if (_task['scope'] == 'batch') {
      await ref.read(batchImportProvider.notifier).replacePhotos(current, next);
    } else {
      await ref
          .read(wardrobeItemsProvider.notifier)
          .replacePhotos(current, next);
    }
  }

  Future<String> processPhoto(String path) async {
    if (!_active || _stop) throw const _Paused();
    final store = ref.read(imageStoreProvider);
    final auth = ref.read(authRepositoryProvider);
    final client = CloudBaseClient(requestTimeout: const Duration(seconds: 60));
    _client = client;
    final work = () async {
      if (_task['removing'] == true) {
        return BackgroundRemovalService(
          client: client,
          token: () async {
            if (!_active || _stop) throw const _Paused();
            final token = await auth.currentAccessToken();
            if (!_active || _stop) throw const _Paused();
            return token;
          },
          userId: () async {
            if (!_active || _stop) throw const _Paused();
            final user = await auth.currentUser();
            if (!_active || _stop) throw const _Paused();
            return user?.id;
          },
        ).removeBackground(imagePath: path, cloud: _task['cloud'] == true);
      }
      final token = await auth.currentAccessToken() ?? '';
      final bytes = await ref.read(cloudMediaStoreProvider).read(path, token);
      if (_stop || !_active) throw const _Paused();
      final output = await transformPhotoBytes(
        bytes,
        turns: _task['turns'] as int,
        flipX: _task['flipX'] == true,
        flipY: _task['flipY'] == true,
      );
      return store.persistBytes(output);
    }();
    try {
      return await work;
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  Future<String> _nextPhoto(String path) async {
    if (!_active || _stop) throw const _Paused();
    final cancellation = _cancel!;
    final store = ref.read(imageStoreProvider);
    final work = processPhoto(path).then((output) async {
      if (!_active ||
          _stop ||
          !identical(cancellation, _cancel) ||
          cancellation.isCompleted) {
        await store.delete(output);
        throw const _Paused();
      }
      return output;
    });
    return Future.any([
      work,
      cancellation.future.then<String>((_) => throw const _Paused()),
    ]);
  }

  Future<void> resume() async {
    await future;
    if (_running || _task.isEmpty || !_active) return;
    _running = true;
    final finished = Completer<void>();
    _finished = finished;
    _stop = false;
    _cancel = Completer<void>();
    final store = ref.read(imageStoreProvider);
    _completionTimer?.cancel();
    _task.remove('notice_dismissed');
    _task['status'] = 'running';
    _task.remove('error');
    try {
      _task['runtime'] = await _runtime.begin(
        () => unawaited(pause()),
        entries.length,
      );
      await _persist();
      for (final row in entries) {
        if (_stop || !_active) break;
        if (row['status'] == 'done' || row['status'] == 'skipped') continue;
        final created = <String>[];
        var prepared = row['after'] != null;
        try {
          row.remove('error');
          if (!prepared) {
            final before = await readItem(row['id'] as String);
            if (_stop || !_active) throw const _Paused();
            if (before == null || before.imagePaths.isEmpty) {
              row['status'] = 'skipped';
              await _persist();
              continue;
            }
            row['name'] = before.name;
            row['status'] = 'processing';
            await _persist();
            final paths = [...before.imagePaths];
            final originals = {...before.details.originals};
            final count = _task['all'] == true ? paths.length : 1;
            for (var i = 0; i < count; i++) {
              final old = paths[i];
              final source = _task['cloud'] == true
                  ? before.details.originals[old] ?? old
                  : old;
              final next = await _nextPhoto(source);
              created.add(next);
              if (_stop || !_active) throw const _Paused();
              paths[i] = next;
              originals.remove(old);
              originals[next] = before.details.originals[old] ?? old;
            }
            final after = before.copyWith(
              imagePaths: paths,
              details: before.details.copyWith(originals: originals),
              updatedAt: DateTime.now(),
            );
            if (_stop || !_active) throw const _Paused();
            row['before'] = before.toMap();
            row['after'] = after.toMap();
            row['status'] = 'prepared';
            // Write-ahead boundary: keep output for safe commit retry after termination.
            prepared = true;
            await _persist();
          }
          if (!_active) throw const _Paused();
          await commitPrepared(row);
          row['status'] = 'done';
          row.remove('before');
          row.remove('after');
          await _persist();
          await _runtime.progress(
            entries
                .where((e) => e['status'] == 'done' || e['status'] == 'skipped')
                .length,
            entries.length,
          );
        } on _Paused {
          if (!prepared) row['status'] = 'pending';
          break;
        } catch (error) {
          if (_stop || !_active) {
            if (!prepared) row['status'] = 'pending';
            break;
          }
          row['status'] = 'failed';
          row['error'] = error.toString();
          await _persist();
        } finally {
          if (!prepared) {
            for (final path in created) {
              try {
                await store.delete(path);
              } catch (_) {}
            }
          }
        }
      }
      if (_active) {
        _task['status'] =
            entries.every(
              (e) => e['status'] == 'done' || e['status'] == 'skipped',
            )
            ? 'done'
            : 'paused';
        await _persist();
        _scheduleNotice();
      }
    } catch (error) {
      if (_active) {
        _task['status'] = 'paused';
        _task['error'] = error.toString();
        state = AsyncData(_snapshot());
      }
    } finally {
      await _runtime.end();
      _running = false;
      if (!finished.isCompleted) finished.complete();
    }
  }
}

class _Paused implements Exception {
  const _Paused();
}
