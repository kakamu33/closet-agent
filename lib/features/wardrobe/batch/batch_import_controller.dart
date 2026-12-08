import '../domain/item_details.dart';
import '../recognition/recognition_controller.dart';
import '../recognition/recognition_merge.dart';
import 'draft_categories.dart';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../../core/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/sync/sync_collection.dart';
import '../domain/wardrobe_item.dart';
import 'batch_draft.dart';

final batchImportProvider =
    AsyncNotifierProvider.autoDispose<BatchImportController, List<BatchDraft>>(
      BatchImportController.new,
    );

class BatchImportController extends AsyncNotifier<List<BatchDraft>> {
  static const journalKey = 'batch_import';
  final _operations = SerialExecutor();

  @override
  Future<List<BatchDraft>> build() async {
    final db = ref.watch(databaseProvider);
    final data = await db.readSyncState(journalKey);
    return (data?['drafts'] as List? ?? []).map((row) {
      final draft = BatchDraft.fromMap(Map<String, Object?>.from(row as Map));
      return draft.committing && !draft.writing ? draft.editable() : draft;
    }).toList();
  }

  Future<void> _write(List<BatchDraft> rows, AppDatabase db) async {
    if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
      throw StateError('账号已切换');
    }
    await db.runLocal(
      () => db.writeSyncState(journalKey, {
        'drafts': rows.map((row) => row.toMap()).toList(),
      }),
    );
    if (ref.mounted && identical(db, ref.read(databaseProvider))) {
      state = AsyncData(rows);
    }
  }

  Future<void> _run(Future<void> Function() operation) {
    final db = ref.read(databaseProvider);
    return _operations.run(() async {
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
        throw StateError('账号已切换');
      }
      await operation();
    });
  }

  Future<void> flush() => _run(() async {});

  Future<void> addPhotos(List<XFile> images) => _run(() async {
    final db = ref.read(databaseProvider);
    final store = ref.read(imageStoreProvider);
    final rows = [...await future];
    if (rows.where((row) => !row.submitted).length + images.length > 100) {
      throw Exception('每批最多整理 100 件，请先录入当前草稿。');
    }
    final recognition = ref.read(recognitionProvider.notifier);
    await recognition.registeringBatchNotice(true);
    try {
      for (final image in images) {
        if (!ref.mounted || !identical(db, ref.read(databaseProvider))) return;
        final path = await store.persist(image);
        if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
          await store.delete(path);
          return;
        }
        final now = DateTime.now();
        final row = BatchDraft(
          mutationId: const Uuid().v4(),
          item: WardrobeItem(
            id: const Uuid().v4(),
            name: '',
            imagePaths: [path],
            createdAt: now,
            updatedAt: now,
          ),
        );
        rows.add(row);
        try {
          await _write([...rows], db);
        } catch (_) {
          await store.delete(path);
          rethrow;
        }
        // Recognition is optional: a queue/configuration failure must never
        // delete the photograph already referenced by a durable draft.
        try {
          await ref
              .read(recognitionProvider.notifier)
              .ensure('batch', row.item, row.touchedFields);
        } catch (_) {
          /* The draft remains available for manual entry/retry. */
        }
      }
    } finally {
      if (ref.mounted && identical(db, ref.read(databaseProvider))) {
        await recognition.registeringBatchNotice(false);
      }
    }
  });

  Future<void> replacePhotos(WardrobeItem before, WardrobeItem after) => _run(
    () async {
      final db = ref.read(databaseProvider);
      final rows = await future;
      final current = rows
          .where((r) => r.item.id == before.id && !r.submitted && !r.committing)
          .firstOrNull;
      if (current == null) throw StateError('草稿已提交或删除');
      final updated = replaceItemPhotos(current.item, before, after);
      await _write([
        for (final row in rows)
          row.item.id == before.id ? row.withItem(updated) : row,
      ], db);
      await ref
          .read(recognitionProvider.notifier)
          .ensure('batch', updated, current.touchedFields);
    },
  );

  Future<void> edit(Map<String, WardrobeItem> updates) => _run(() async {
    final db = ref.read(databaseProvider);
    final rows = await future;
    await _write([
      for (final row in rows)
        if (!row.submitted &&
            !row.committing &&
            updates.containsKey(row.item.id))
          row.withItem(
            updates[row.item.id]!,
            touched: {
              ...row.touchedFields,
              for (final field in recognitionFields)
                if (recognitionValue(row.item, field) !=
                    recognitionValue(updates[row.item.id]!, field))
                  field,
            },
          )
        else
          row,
    ], db);
  });

  Future<void> remove(Set<String> ids) => _run(() async {
    final db = ref.read(databaseProvider);
    final store = ref.read(imageStoreProvider);
    final rows = await future;
    final removed = rows
        .where(
          (row) =>
              !row.submitted && !row.committing && ids.contains(row.item.id),
        )
        .toList();
    for (final row in removed) {
      await ref.read(recognitionProvider.notifier).stop('batch', row.item.id);
    }
    await _write(rows.where((row) => !removed.contains(row)).toList(), db);
    for (final row in removed) {
      for (final path in {
        ...row.item.imagePaths,
        ...row.item.details.originals.values,
      }) {
        await store.delete(path);
      }
    }
  });

  /// Each row has stable entity and mutation IDs across restarts and retries.
  /// Persisted successful rows are skipped; the shared sync outbox owns upload.
  Future<void> submit({Set<String>? ids}) => _run(() async {
    final db = ref.read(databaseProvider);
    final wardrobe = ref.read(wardrobeItemsProvider.notifier);
    final tags = mergeDraftCategories(
      await ref.read(wardrobeTagsProvider.future),
      await ref.read(draftCategoriesProvider('batch').future),
    );
    final rows = [...await future];
    if (rows.any(
      (row) =>
          !row.submitted &&
          (ids == null || ids.contains(row.item.id)) &&
          row.item.name.trim().isEmpty,
    )) {
      throw Exception('请先为每件衣物填写名称。');
    }
    final validTags = tags.map((tag) => tag.id).toSet();
    if (rows.any(
      (row) =>
          !row.submitted &&
          !row.committing &&
          (ids == null || ids.contains(row.item.id)) &&
          row.item.tagIds.any((id) => !validTags.contains(id)),
    )) {
      throw Exception('部分分类已删除，请重新选择分类。');
    }
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].submitted ||
          (ids != null && !ids.contains(rows[i].item.id))) {
        continue;
      }
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) return;
      var issued = rows[i]
          .writing; // Legacy/in-flight retries retain the same mutation ID.
      try {
        await ref
            .read(recognitionProvider.notifier)
            .stop('batch', rows[i].item.id);
        if (!rows[i].writing) {
          rows[i] = rows[i].markCommitting();
          await _write([...rows], db);
          final tagIds = await ref
              .read(draftCategoriesProvider('batch').notifier)
              .publish(rows[i].item.tagIds);
          rows[i] = rows[i].withItem(
            WardrobeItem.fromMap({
              ...rows[i].item.toMap(),
              'tag_ids_json': jsonEncode(tagIds),
            }),
          );
          rows[i] = rows[i].markWriting();
          await _write([...rows], db);
        }
        if (!ref.mounted || !identical(db, ref.read(databaseProvider))) return;
        issued = true;
        await wardrobe.importItem(rows[i].item, rows[i].mutationId);
        if (!ref.mounted || !identical(db, ref.read(databaseProvider))) return;
        rows[i] = rows[i].markSubmitted();
        await _write([...rows], db);
      } catch (_) {
        if (!issued &&
            ref.mounted &&
            identical(db, ref.read(databaseProvider))) {
          rows[i] = rows[i].editable();
          await _write([...rows], db);
        }
        rethrow;
      }
    }
  });

  Future<void> editFact(String id, String field, String value) => _run(
    () async {
      final db = ref.read(databaseProvider);
      await _write([
        for (final row in await future)
          if (row.item.id == id && !row.submitted && !row.committing)
            row.withItem(
              field == 'brand'
                  ? WardrobeItem.fromMap({...row.item.toMap(), 'brand': value})
                  : row.item.copyWith(
                      details: ItemDetails({
                        ...row.item.details.values,
                        field: value,
                        'attribute_sources': {
                          ...Map<String, Object?>.from(
                            row.item.details.values['attribute_sources']
                                    as Map? ??
                                {},
                          ),
                          field: 'user',
                        },
                      }),
                    ),
              touched: {...row.touchedFields, field},
            )
          else
            row,
      ], db);
    },
  );

  Future<void> applyRecognition(Map<String, Object?> job) => _run(() async {
    final db = ref.read(databaseProvider);
    final rows = await future;
    final categories = mergeDraftCategories(
      await ref.read(wardrobeTagsProvider.future),
      await ref.read(draftCategoriesProvider('batch').future),
    );
    await _write([
      for (final row in rows)
        if (row.item.id == job['item_id'] &&
            !row.submitted &&
            !row.committing &&
            recognitionRevision(row.item.imagePaths) == job['revision'])
          row.withItem(
            mergeRecognition(
              row.item,
              Map<String, Object?>.from(job['result'] as Map? ?? {}),
              row.touchedFields,
              categories: categories,
            ),
          )
        else
          row,
    ], db);
  });

  Future<void> clearSubmitted() => _run(() async {
    final db = ref.read(databaseProvider);
    await _write((await future).where((row) => !row.submitted).toList(), db);
  });

  Future<void> updateFields(
    Set<String> ids, {
    String? name,
    String? color,
    String? brand,
    List<String>? tagIds,
  }) => _run(() async {
    final db = ref.read(databaseProvider);
    final rows = await future;
    await _write([
      for (final row in rows)
        if (row.submitted || row.committing || !ids.contains(row.item.id))
          row
        else
          row.withItem(
            WardrobeItem.fromMap({
              ...row.item.toMap(),
              'name': ?name,
              'color': ?color,
              'brand': ?brand,
              if (tagIds != null) 'tag_ids_json': jsonEncode(tagIds),
              'details_json': markRecognitionFieldsManual(row.item, [
                if (name != null) 'name',
                if (color != null) 'color',
                if (tagIds != null) 'category_ids',
              ]).details.encode(),
            }),
            touched: {
              ...row.touchedFields,
              if (name != null) 'name',
              if (color != null) 'color',
              if (tagIds != null) 'category_ids',
            },
          ),
    ], db);
  });
}
