import '../../features/wardrobe/domain/wardrobe_item.dart';

enum BatchPhotoOperation { removeBackground, transform }

class PhotoTransform {
  const PhotoTransform({
    this.turns = 0,
    this.flipX = false,
    this.flipY = false,
  });
  final int turns;
  final bool flipX, flipY;
  bool get isIdentity => turns % 4 == 0 && !flipX && !flipY;
}

class PhotoBatchResult {
  const PhotoBatchResult(
    this.id,
    this.name, {
    this.error,
    this.skipped = false,
  });
  final String id, name;
  final String? error;
  final bool skipped;
  bool get succeeded => error == null && !skipped;
}

/// One item is a local commit boundary. All its requested photos are prepared
/// before attaching them; a failed photo cannot leave a half-transformed item.
/// Only files not yet passed to the write-ahead save may be cleaned eagerly.
class BatchPhotoProcessor {
  BatchPhotoProcessor({
    required this.read,
    required this.process,
    required this.save,
    required this.delete,
    required this.active,
  });
  final Future<WardrobeItem?> Function(String id) read;
  final Future<String> Function(String path) process;
  final Future<void> Function(WardrobeItem before, WardrobeItem after) save;
  final Future<void> Function(String path) delete;
  final bool Function() active;

  final _prepared = <String, ({WardrobeItem before, WardrobeItem after})>{};

  Future<List<PhotoBatchResult>> run(
    List<String> ids, {
    required bool allPhotos,
    required bool Function() stopped,
    required void Function(PhotoBatchResult result) onResult,
  }) async {
    final results = <PhotoBatchResult>[];
    for (final id in ids) {
      if (stopped() || !active()) break;
      final created = <String>[];
      var saving = false;
      String name = '单品';
      PhotoBatchResult result;
      try {
        final before = await read(id);
        if (!active()) break;
        if (before == null) throw StateError('单品已删除或草稿已提交');
        name = before.name.isEmpty ? '未命名单品' : before.name;
        final prepared = _prepared[id];
        if (prepared != null) {
          saving = true;
          await save(prepared.before, prepared.after);
          _prepared.remove(id);
          result = PhotoBatchResult(id, name);
        } else if (before.imagePaths.isEmpty) {
          result = PhotoBatchResult(id, name, skipped: true);
        } else {
          final paths = [...before.imagePaths];
          final originals = {...before.details.originals};
          final count = allPhotos ? paths.length : 1;
          for (var i = 0; i < count; i++) {
            if (!active()) throw StateError('账号已切换，任务已停止');
            final old = paths[i];
            final next = await process(old);
            created.add(next);
            if (!active()) throw StateError('账号已切换，任务已停止');
            paths[i] = next;
            originals.remove(old);
            originals[next] = before.details.originals[old] ?? old;
          }
          final after = before.copyWith(
            imagePaths: paths,
            details: before.details.copyWith(originals: originals),
            updatedAt: DateTime.now(),
          );
          _prepared[id] = (before: before, after: after);
          saving = true;
          await save(before, after);
          _prepared.remove(id);
          result = PhotoBatchResult(id, name);
        }
      } catch (error) {
        result = PhotoBatchResult(id, name, error: error.toString());
      } finally {
        if (!saving) {
          for (final path in created) {
            try {
              await delete(path);
            } catch (_) {
              /* Optional orphan cleanup. */
            }
          }
        }
      }
      results.add(result);
      onResult(result);
      if (!active()) break;
    }
    return results;
  }
}
