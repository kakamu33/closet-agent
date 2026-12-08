import '../batch/draft_categories.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/providers.dart';
import '../../../core/sync/sync_collection.dart';
import '../domain/wardrobe_item.dart';
import 'recognition_repository.dart';
import 'recognition_merge.dart';
import 'recognition_image.dart';

typedef RecognitionJobs = Map<String, Map<String, Object?>>;
final recognitionProvider =
    AsyncNotifierProvider<RecognitionController, RecognitionJobs>(
      RecognitionController.new,
    );
String recognitionRevision(List<String> paths) =>
    sha256.convert(utf8.encode(jsonEncode(paths))).toString();
String recognitionLabel(Map<String, Object?>? job) => switch (job?['status']) {
  'pending' || 'uploading' => '准备识别',
  'queued' => '等待识别',
  'running' => '正在识别',
  'succeeded' || 'applied' => '已补充，可修改',
  'failed' => job?['error'] as String? ?? '识别失败，可重试',
  _ => '',
};

/// Only completed waves produce a notice; successful results must be in drafts.
List<String> completedRecognitionScopes(RecognitionJobs jobs) {
  final result = <String>[];
  for (final scope in ['batch', 'single']) {
    if (scope == 'batch' && jobs['@batch_notice']?['status'] == 'registering') {
      continue;
    }
    final rows = jobs.entries
        .where((e) => !e.key.startsWith('cancel/') && e.value['scope'] == scope)
        .map((e) => e.value)
        .toList();
    if (rows.any(
      (j) =>
          !(scope == 'single'
                  ? ['succeeded', 'applied', 'failed', 'cancelled']
                  : ['applied', 'failed', 'cancelled'])
              .contains(j['status']),
    )) {
      continue;
    }
    if (rows.any(
      (j) =>
          j['notice_shown'] != true &&
          (scope == 'single'
                  ? ['succeeded', 'applied', 'failed']
                  : ['applied', 'failed'])
              .contains(j['status']),
    )) {
      result.add(scope);
    }
  }
  return result;
}

class RecognitionController extends AsyncNotifier<RecognitionJobs> {
  final _writes = SerialExecutor();
  bool _busy = false;
  bool _runningRemote = false;
  int _generation = 0;
  static const key = 'recognition_jobs';

  @override
  Future<RecognitionJobs> build() async {
    final db = ref.watch(databaseProvider);
    final owner = ref.watch(authSessionProvider).value?.id;
    final generation = ++_generation;
    _busy = false;
    _runningRemote = false;
    if (owner == null) return {};
    final value = await db.readSyncState(key);
    final jobs = <String, Map<String, Object?>>{
      for (final entry in (value?['jobs'] as Map? ?? {}).entries)
        entry.key as String: Map<String, Object?>.from(entry.value as Map),
    };
    // Do not replay old completed work when upgrading or reopening the app.
    for (final job in jobs.values) {
      job['notice_shown'] ??= [
        'succeeded',
        'applied',
        'failed',
        'cancelled',
      ].contains(job['status']);
    }
    if (jobs['@batch_notice'] != null) {
      jobs['@batch_notice']!['status'] = 'idle';
    }
    // Upload interruption is safe to retry: request IDs and cloud paths are stable.
    for (final job in jobs.values) {
      if (job['status'] == 'uploading') job['status'] = 'pending';
    }
    final timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (ref.mounted && generation == _generation) unawaited(_tick());
    });
    ref.onDispose(timer.cancel);
    Timer.run(() {
      if (ref.mounted && generation == _generation) unawaited(_tick());
    });
    return jobs;
  }

  Future<void> _change(void Function(RecognitionJobs) edit) {
    final db = ref.read(databaseProvider);
    return _writes.run(() async {
      final current = await future;
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) return;
      final next = <String, Map<String, Object?>>{
        for (final e in current.entries) e.key: {...e.value},
      };
      final now = DateTime.now().millisecondsSinceEpoch;
      edit(next);
      for (final entry in next.entries) {
        if (current[entry.key]?['status'] != entry.value['status']) {
          entry.value['updated_at'] = now;
        }
      }
      next.removeWhere(
        (key, job) =>
            job['status'] == 'cancelled' &&
            job['cancel_sent'] == true &&
            now - (job['updated_at'] as num? ?? now) >
                const Duration(days: 7).inMilliseconds,
      );
      await db.runLocal(() => db.writeSyncState(key, {'jobs': next}));
      if (ref.mounted && identical(db, ref.read(databaseProvider))) {
        state = AsyncData(next);
      }
    });
  }

  Future<void> registeringBatchNotice(bool registering) async {
    if (ref.read(authSessionProvider).value?.id == null) return;
    await _change((jobs) {
      jobs['@batch_notice'] = {
        'scope': '_notice',
        'status': registering ? 'registering' : 'idle',
      };
    });
  }

  Future<List<Map<String, Object?>>> takeCompletionNotices() async {
    final notices = <Map<String, Object?>>[];
    await _change((jobs) {
      for (final scope in completedRecognitionScopes(jobs)) {
        final rows = jobs.entries
            .where(
              (e) =>
                  !e.key.startsWith('cancel/') &&
                  e.value['scope'] == scope &&
                  e.value['notice_shown'] != true,
            )
            .map((e) => e.value)
            .toList();
        final failed = rows.where((j) => j['status'] == 'failed').length;
        final success = rows
            .where((j) => ['succeeded', 'applied'].contains(j['status']))
            .length;
        for (final job in rows) {
          job['notice_shown'] = true;
        }
        notices.add({'scope': scope, 'failed': failed, 'success': success});
      }
    });
    return notices;
  }

  Future<void> ensure(
    String scope,
    WardrobeItem item,
    Set<String> touched,
  ) async {
    if (ref.read(authSessionProvider).value?.id == null) return;
    if (item.imagePaths.isEmpty) {
      final old = (await future)['$scope/${item.id}'];
      if (old != null && old['status'] != 'cancelled') {
        await stop(scope, item.id);
      }
      return;
    }
    final sourceDb = ref.read(databaseProvider);
    final sourceOwner = ref.read(authSessionProvider).value?.id;
    final revision = recognitionRevision(item.imagePaths);
    final draft = '$scope/${item.id}';
    final existing = await future;
    if (existing[draft]?['revision'] == revision) return;
    final catalog = mergeDraftCategories(
      await ref.read(wardrobeTagsProvider.future),
      await ref.read(draftCategoriesProvider(scope).future),
    );
    if (!ref.mounted ||
        !identical(sourceDb, ref.read(databaseProvider)) ||
        sourceOwner != ref.read(authSessionProvider).value?.id) {
      return;
    }
    await _change((jobs) {
      final old = jobs[draft];
      if (old?['revision'] == revision) return;
      if (old != null) {
        jobs['cancel/${old['id']}'] = {...old, 'status': 'cancelled'};
      }
      final requested = recognitionFields
          .where(
            (f) =>
                !userOwnsRecognitionField(item, f, touched) &&
                recognitionValue(item, f).trim().isEmpty,
          )
          .toList();
      if (requested.isEmpty) return;
      jobs[draft] = {
        'id': const Uuid().v4(),
        'draft_id': draft,
        'scope': scope,
        'item_id': item.id,
        'revision': revision,
        'paths': item.imagePaths.take(3).toList(),
        'status': 'pending',
        'notice_shown': false,
        'requested_fields': requested,
        'category_catalog': catalog
            .map((t) => {'id': t.id, 'name': t.name, 'parent_id': t.parentId})
            .toList(),
        'known_attributes': {
          for (final f in recognitionFields)
            if (recognitionValue(item, f).isNotEmpty)
              f: recognitionValue(item, f),
        },
      };
    });
    unawaited(_tick());
  }

  Future<void> stop(String scope, String itemId) async {
    final db = ref.read(databaseProvider);
    final owner = ref.read(authSessionProvider).value?.id;
    final draft = '$scope/$itemId';
    await _change((jobs) {
      final job = jobs[draft];
      if (job != null) {
        jobs[draft] = {...job, 'status': 'cancelled', 'result': null};
      }
    });
    if (!ref.mounted ||
        owner == null ||
        !identical(db, ref.read(databaseProvider))) {
      return;
    }
    final job = (await future)[draft];
    if (job == null) return;
    unawaited(
      ref
          .read(recognitionRepositoryProvider)
          .call(owner, 'cancel', {
            'ids': [job['id']],
          })
          .then((_) async {
            if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
              return;
            }
            await _change((jobs) {
              if (jobs[draft]?['id'] == job['id']) {
                jobs[draft]!['cancel_sent'] = true;
              }
            });
          })
          .catchError((Object _) {}),
    );
  }

  Future<void> retry(String scope, String itemId) async {
    await _change((jobs) {
      final draft = '$scope/$itemId';
      final old = jobs[draft];
      if (old == null || old['status'] != 'failed') return;
      final uncertain = old['create_uncertain'] == true;
      if (!uncertain) {
        jobs['cancel/${old['id']}'] = {...old, 'status': 'cancelled'};
      }
      jobs[draft] = {
        ...old,
        'id': uncertain ? old['id'] : const Uuid().v4(),
        'status': 'pending',
        'notice_shown': false,
        'error': null,
        'result': null,
      };
    });
    unawaited(_tick());
  }

  Future<void> applied(String scope, String itemId, String id) =>
      _change((jobs) {
        final job = jobs['$scope/$itemId'];
        if (job?['id'] == id && job?['status'] == 'succeeded') {
          job!['status'] = 'applied';
        }
      });

  Future<void> refresh() => _tick();

  Future<void> _tick() async {
    if (_busy || !ref.mounted) return;
    final owner = ref.read(authSessionProvider).value?.id;
    if (owner == null) return;
    _busy = true;
    final generation = _generation;
    final db = ref.read(databaseProvider);
    final repository = ref.read(recognitionRepositoryProvider);
    bool active() =>
        ref.mounted &&
        generation == _generation &&
        identical(db, ref.read(databaseProvider));
    try {
      final initial = await future;
      if (!active()) return;
      final cancelled = initial.entries
          .where(
            (e) =>
                e.value['status'] == 'cancelled' &&
                e.value['cancel_sent'] != true,
          )
          .take(100)
          .toList();
      if (cancelled.isNotEmpty) {
        try {
          await repository.call(owner, 'cancel', {
            'ids': cancelled.map((e) => e.value['id']).toList(),
          });
          if (!active()) return;
          await _change((jobs) {
            for (final e in cancelled) {
              if (jobs[e.key]?['id'] == e.value['id']) {
                jobs[e.key]!['cancel_sent'] = true;
              }
            }
          });
        } catch (_) {
          /* Keep durable cancellation for reconnect. */
        }
      }
      final pending = (await future).entries
          .where((e) => e.value['status'] == 'pending')
          .take(2)
          .toList();
      for (final entry in pending) {
        if (!active()) return;
        final job = entry.value;
        final id = job['id'];
        try {
          await _change((jobs) {
            if (jobs[entry.key]?['id'] == id &&
                jobs[entry.key]?['status'] == 'pending') {
              jobs[entry.key]!['status'] = 'uploading';
            }
          });
          final token = await ref
              .read(authRepositoryProvider)
              .currentAccessToken();
          if (token == null) throw StateError('请登录后识别');
          final media = ref.read(cloudMediaStoreProvider);
          final refs = <String>[];
          for (final path in (job['paths'] as List).cast<String>()) {
            if (!active()) return;
            final bytes = await media.read(path, token);
            final prepared = await ref.read(recognitionImagePreparerProvider)(
              bytes,
            );
            refs.add(
              await media.upload(path, owner, token, preparedBytes: prepared),
            );
          }
          if (!active()) return;
          final latest = (await future)[entry.key];
          if (latest?['id'] != id || latest?['status'] != 'uploading') continue;
          await _change((jobs) {
            if (jobs[entry.key]?['id'] == id &&
                jobs[entry.key]?['status'] == 'uploading') {
              jobs[entry.key]!['create_uncertain'] = true;
            }
          });
          if (!active() ||
              (await future)[entry.key]?['status'] != 'uploading') {
            continue;
          }
          await repository.call(owner, 'create', {
            'id': id,
            'draft_id': job['draft_id'],
            'revision': job['revision'],
            'image_refs': refs,
            'requested_fields': job['requested_fields'],
            'known_attributes': job['known_attributes'],
            'category_catalog': job['category_catalog'],
          });
          if (!active()) return;
          await _change((jobs) {
            final current = jobs[entry.key];
            if (current?['id'] == id) {
              if (current?['status'] == 'uploading') {
                current!['create_uncertain'] = false;
                current['status'] = 'queued';
              } else if (current?['status'] == 'cancelled') {
                current!['cancel_sent'] = false;
              }
            } else {
              jobs['cancel/$id'] = {
                ...job,
                'status': 'cancelled',
                'cancel_sent': false,
              };
            }
          });
        } catch (error) {
          if (!active()) return;
          await _change((jobs) {
            final current = jobs[entry.key];
            if (current?['id'] == id && current?['status'] == 'uploading') {
              current!['status'] = 'failed';
              current['error'] = error.toString();
            }
          });
        }
      }
      final current = await future;
      final waiting = current.values
          .where((j) => ['queued', 'running'].contains(j['status']))
          .take(100)
          .toList();
      if (waiting.isNotEmpty && active()) {
        final response = await repository.call(owner, 'status', {
          'ids': waiting.map((j) => j['id']).toList(),
        });
        if (!active()) return;
        final tasks = (response['tasks'] as List? ?? []).cast<Map>();
        await _change((jobs) {
          for (final old in waiting) {
            final job = jobs[old['draft_id']];
            if (job?['id'] != old['id'] ||
                !['queued', 'running'].contains(job?['status'])) {
              continue;
            }
            final task = tasks.where((t) => t['id'] == old['id']).firstOrNull;
            if (task == null) {
              job!['status'] = 'failed';
              job['error'] = '任务已过期，请重试';
              continue;
            }
            if (task['revision'] != job!['revision']) continue;
            job['status'] = task['status'];
            job['result'] = task['result'];
            job['error'] = task['error'];
          }
        });
        if (!_runningRemote &&
            active() &&
            (await future).values.any((j) => j['status'] == 'queued')) {
          _runningRemote = true;
          unawaited(
            repository
                .call(owner, 'run')
                .catchError((Object _) => <String, Object?>{})
                .whenComplete(() {
                  if (active()) {
                    _runningRemote = false;
                  }
                }),
          );
        }
      }
    } catch (_) {
      /* Offline polling does not lose persisted jobs or draft data. */
    } finally {
      if (generation == _generation) _busy = false;
    }
  }
}
