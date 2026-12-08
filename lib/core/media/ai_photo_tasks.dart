import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/app_database.dart';
import '../providers.dart';
import '../cloudbase/cloudbase_client.dart';
import '../sync/sync_collection.dart';
import '../../features/wardrobe/batch/batch_import_controller.dart';
import '../../features/wardrobe/recognition/recognition_image.dart';

final aiPhotoTasksProvider = AsyncNotifierProvider.autoDispose
    .family<AiPhotoTasks, List<Map<String, Object?>>, AppDatabase>(
      AiPhotoTasks.new,
    );

/// Account-local queue. Results are drafts until an explicit acceptance.
class AiPhotoTasks extends AsyncNotifier<List<Map<String, Object?>>> {
  AiPhotoTasks(this.database);
  final AppDatabase database;
  static const journalKey = 'ai_photo_edits';
  final _writes = SerialExecutor();
  final List<Map<String, Object?>> _rows = [];
  bool _running = false, _continueAfterCancel = false;
  int _generation = 0;
  CloudBaseClient? _client;
  bool get active =>
      ref.mounted && identical(ref.read(databaseProvider), database);
  @override
  Future<List<Map<String, Object?>>> build() async {
    ref.onDispose(() {
      _generation++;
      _client?.close();
    });
    final stored = await database.readSyncState(journalKey);
    _rows.addAll(
      (stored?['rows'] as List? ?? []).map(
        (r) => Map<String, Object?>.from(r as Map),
      ),
    );
    for (final row in _rows) {
      if (row['status'] == 'running') row['status'] = 'paused';
    }
    return snapshot();
  }

  List<Map<String, Object?>> snapshot() =>
      _rows.map((r) => Map<String, Object?>.from(r)).toList();
  Future<void> persist() async {
    final value = {'rows': snapshot()};
    await _writes.run(
      () => database.runLocal(() => database.writeSyncState(journalKey, value)),
    );
    if (active) state = AsyncData(snapshot());
  }

  Future<void> enqueue({
    required String scope,
    required List<Map<String, String>> photos,
    required String prompt,
  }) async {
    await future;
    if (!active) throw StateError('账号已变化，请重新选择照片');
    if (prompt.trim().isEmpty || prompt.length > 1000) {
      throw StateError('请填写 1000 字以内的修图要求');
    }
    if (photos.isEmpty) throw StateError('请先选择有照片的衣物');
    if (_rows.length + photos.length > 100) {
      throw StateError('请先处理已有修图结果，最多保留 100 个任务');
    }
    for (final photo in photos) {
      if (_rows.any(
        (r) =>
            r['scope'] == scope &&
            r['target'] == photo['id'] &&
            r['source'] == photo['path'] &&
            ['pending', 'running', 'ready', 'paused'].contains(r['status']),
      )) {
        continue;
      }
      _rows.add({
        'id': '${DateTime.now().microsecondsSinceEpoch}-${_rows.length}',
        'scope': scope,
        'target': photo['id'],
        'name': photo['name'],
        'source': photo['path'],
        'prompt': prompt.trim(),
        'status': 'pending',
      });
    }
    await persist();
    unawaited(run());
  }

  Future<String> edit(String path, String prompt, {String? jobId}) async {
    final auth = ref.read(authRepositoryProvider);
    final token = await auth.currentAccessToken();
    if (!active || token == null) throw StateError('请登录后修图');
    final bytes = await ref.read(cloudMediaStoreProvider).read(path, token);
    final png = await recognitionImage(bytes);
    if (png.length > 4 * 1024 * 1024) throw StateError('图片过大，请先裁剪');
    if (!active) throw StateError('账号已变化');
    final client = CloudBaseClient(
      requestTimeout: const Duration(seconds: 120),
    );
    _client = client;
    try {
      final response = await client.requestObject(
        'POST',
        '/v1/functions/wardrobePhotoEdit',
        accessToken: token,
        body: {
          'accessToken': token,
          'image': base64Encode(png),
          'prompt': prompt,
          'jobId': ?jobId,
        },
      );
      final image = response['image'];
      if (image is! String || image.length > 6 * 1024 * 1024) {
        throw StateError('修图结果无效');
      }
      final output = base64Decode(image);
      // Decode before accepting provider bytes as an image.
      await recognitionImage(output);
      return await ref.read(imageStoreProvider).persistBytes(output);
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  Future<void> run() async {
    await future;
    if (_running || !active) return;
    _running = true;
    final generation = _generation;
    var writeFailed = false;
    final store = ref.read(imageStoreProvider);
    try {
      for (final row in _rows.toList()) {
        if (!active || generation != _generation) break;
        if (row['status'] != 'pending') continue;
        row['status'] = 'running';
        row.remove('error');
        await persist();
        try {
          final result = await edit(
            row['source'] as String,
            row['prompt'] as String,
            jobId: row['id'] as String,
          );
          if (!active ||
              generation != _generation ||
              row['status'] != 'running') {
            await store.delete(result);
            break;
          }
          row['output'] = result;
          row['status'] = 'ready';
          await persist();
        } catch (e) {
          if (!active || generation != _generation) break;
          row['status'] = row['output'] is String ? 'ready' : 'failed';
          row['error'] = e.toString();
          await persist();
        }
      }
    } catch (_) {
      writeFailed = true;
      if (active) {
        for (final row in _rows) {
          if (row['status'] == 'running') row['status'] = 'paused';
        }
        state = AsyncData(snapshot());
      }
    } finally {
      _running = false;
      if (!writeFailed &&
          active &&
          (generation == _generation || _continueAfterCancel) &&
          _rows.any((r) => r['status'] == 'pending')) {
        _continueAfterCancel = false;
        unawaited(run());
      }
    }
  }

  Future<void> revise(String id, String prompt) async {
    if (prompt.trim().isEmpty || prompt.length > 1000) {
      throw StateError('请填写 1000 字以内的修图要求');
    }
    final row = _rows.firstWhere((r) => r['id'] == id);
    if (row['status'] != 'ready') return;
    final previous = row.remove('output');
    row['prompt'] = prompt.trim();
    row['status'] = 'pending';
    await persist();
    if (previous is String) await ref.read(imageStoreProvider).delete(previous);
    unawaited(run());
  }

  Future<void> pause() async {
    _continueAfterCancel = false;
    _generation++;
    _client?.close();
    for (final row in _rows) {
      if (['pending', 'running'].contains(row['status'])) {
        row['status'] = 'paused';
      }
    }
    await persist();
  }

  Future<void> retry(String id) async {
    if (_running) throw StateError('请等待当前请求停止后重试');
    final row = _rows.firstWhere((r) => r['id'] == id);
    row['status'] = 'pending';
    await persist();
    unawaited(run());
  }

  Future<void> remove(String id) async {
    final row = _rows.firstWhere((r) => r['id'] == id);
    if (row['status'] == 'running') {
      _continueAfterCancel = true;
      _generation++;
      _client?.close();
    }
    _rows.remove(row);
    await persist();
    if (row['output'] is String) {
      await ref.read(imageStoreProvider).delete(row['output'] as String);
    }
  }

  Future<void> accept(
    String id, {
    Future<void> Function(String source, String output)? apply,
  }) async {
    if (!active) throw StateError('账号已变化，结果未应用');
    final row = _rows.firstWhere((r) => r['id'] == id);
    if (row['status'] != 'ready') return;
    final source = row['source'] as String, output = row['output'] as String;
    if (apply != null) {
      await apply(source, output);
    } else if ((row['scope'] == 'item/${row['target']}' ||
        row['scope'] == 'wardrobe')) {
      final current = (await ref.read(
        wardrobeItemsProvider.future,
      )).where((item) => item.id == row['target']).firstOrNull;
      if (!active) throw StateError('账号已变化，结果未应用');
      if (current == null) throw StateError('单品已删除，修图结果未应用');
      if (!current.imagePaths.contains(source) &&
          !current.imagePaths.contains(output)) {
        throw StateError('照片已更改，修图结果不会覆盖新照片');
      }
      if (!current.imagePaths.contains(output)) {
        final originals = {...current.details.originals}..remove(source);
        originals[output] = current.details.originals[source] ?? source;
        await ref
            .read(wardrobeItemsProvider.notifier)
            .replacePhotos(
              current,
              current.copyWith(
                imagePaths: current.imagePaths
                    .map((path) => path == source ? output : path)
                    .toList(),
                details: current.details.copyWith(originals: originals),
                updatedAt: DateTime.now(),
              ),
            );
      }
    } else if (row['scope'] == 'batch') {
      final current = (await ref.read(batchImportProvider.future))
          .where(
            (r) => r.item.id == row['target'] && !r.submitted && !r.committing,
          )
          .firstOrNull
          ?.item;
      if (!active) throw StateError('账号已变化，结果未应用');
      if (current == null) throw StateError('草稿已录入或移除，结果未应用');
      if (!current.imagePaths.contains(source) &&
          !current.imagePaths.contains(output)) {
        throw StateError('照片已更改，结果未覆盖新照片');
      }
      if (!current.imagePaths.contains(output)) {
        final originals = {...current.details.originals}..remove(source);
        originals[output] = current.details.originals[source] ?? source;
        final next = current.copyWith(
          imagePaths: current.imagePaths
              .map((p) => p == source ? output : p)
              .toList(),
          details: current.details.copyWith(originals: originals),
        );
        await ref
            .read(batchImportProvider.notifier)
            .replacePhotos(current, next);
      }
    } else {
      throw StateError('请回到对应的单品录入页面确认');
    }
    if (!active) return;
    _rows.remove(row);
    await persist(); // Accepted output now belongs to the item draft.
  }
}
