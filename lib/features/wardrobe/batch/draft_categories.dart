import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/sync/sync_collection.dart';
import '../domain/wardrobe_tag.dart';

/// Local-only categories. They never enter the category sync outbox until submit.
final draftCategoriesProvider =
    AsyncNotifierProvider.family<
      DraftCategoriesController,
      List<WardrobeTag>,
      String
    >(DraftCategoriesController.new);

class DraftCategoriesController extends AsyncNotifier<List<WardrobeTag>> {
  DraftCategoriesController(this.scope);
  final String scope;
  final _operations = SerialExecutor();
  String get _key => 'draft_categories/$scope';

  @override
  Future<List<WardrobeTag>> build() async {
    final db = ref.watch(databaseProvider);
    final data = await db.readSyncState(_key);
    return (data?['tags'] as List? ?? [])
        .map(
          (row) => WardrobeTag.fromMap(Map<String, Object?>.from(row as Map)),
        )
        .toList();
  }

  Future<void> save(WardrobeTag tag) {
    final db = ref.read(databaseProvider);
    return _operations.run(() async {
      final drafts = await future;
      final existing = await ref.read(wardrobeTagsProvider.future);
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
        throw StateError('账号已切换');
      }
      validateTagName(tag, [...existing, ...drafts]);
      final next = [...drafts.where((t) => t.id != tag.id), tag];
      await db.runLocal(
        () => db.writeSyncState(_key, {
          'tags': next.map((t) => t.toMap()).toList(),
        }),
      );
      if (ref.mounted && identical(db, ref.read(databaseProvider))) {
        state = AsyncData(next);
      }
    });
  }

  Future<void> clear() {
    final db = ref.read(databaseProvider);
    return _operations.run(() async {
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
        throw StateError('账号已切换');
      }
      await db.runLocal(() => db.writeSyncState(_key, {'tags': []}));
      if (ref.mounted && identical(db, ref.read(databaseProvider))) {
        state = const AsyncData([]);
      }
    });
  }

  /// Publish only referenced categories and their ancestors. Stable draft IDs
  /// make retries safe; a same-name category created elsewhere is reused.
  Future<List<String>> publish(List<String> selected) async {
    final db = ref.read(databaseProvider);
    final drafts = await future;
    final resolved = <String, String>{};
    final visiting = <String>{};
    Future<String> resolve(String id) async {
      if (resolved.containsKey(id)) return resolved[id]!;
      if (!ref.mounted || !identical(db, ref.read(databaseProvider))) {
        throw StateError('账号已切换');
      }
      final existing = await ref.read(wardrobeTagsProvider.future);
      if (existing.any((t) => t.id == id)) return resolved[id] = id;
      final draft = drafts.where((t) => t.id == id).firstOrNull;
      if (draft == null || !visiting.add(id)) {
        throw StateError('部分分类已删除，请重新选择');
      }
      final parent = draft.parentId == null
          ? null
          : await resolve(draft.parentId!);
      final current = await ref.read(wardrobeTagsProvider.future);
      final same = current
          .where(
            (t) => t.parentId == parent && t.name.trim() == draft.name.trim(),
          )
          .firstOrNull;
      final target =
          same ??
          WardrobeTag(
            id: draft.id,
            name: draft.name,
            parentId: parent,
            sortOrder: nextTagSortOrder(current, parentId: parent),
          );
      if (same == null) {
        await ref.read(wardrobeTagsProvider.notifier).save(target);
      }
      visiting.remove(id);
      return resolved[id] = target.id;
    }

    final result = <String>{};
    for (final id in selected) {
      final target = await resolve(id);
      result.add(target);
      final tags = await ref.read(wardrobeTagsProvider.future);
      final parent = tags.where((t) => t.id == target).firstOrNull?.parentId;
      if (parent != null) result.add(parent);
    }
    return result.toList();
  }
}

List<WardrobeTag> mergeDraftCategories(
  List<WardrobeTag> existing,
  List<WardrobeTag> drafts,
) => [
  ...existing,
  ...drafts.where((draft) => !existing.any((tag) => tag.id == draft.id)),
];
