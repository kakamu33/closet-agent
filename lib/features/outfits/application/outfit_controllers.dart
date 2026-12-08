import '../../../features/wardrobe/domain/category_selection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/sync/synced_controller.dart';
import '../../../core/sync/tag_controller.dart';
import '../../../core/sync/sync_providers.dart';
import '../../wardrobe/domain/wardrobe_tag.dart';
import '../domain/outfit.dart';
import '../domain/outfit_tag.dart';

final outfitsProvider = AsyncNotifierProvider<OutfitController, List<Outfit>>(
  OutfitController.new,
);
final outfitTagsProvider =
    AsyncNotifierProvider<OutfitTagsController, List<WardrobeTag>>(
      OutfitTagsController.new,
    );
final itemOutfitsProvider = FutureProvider.family<List<Outfit>, String>(
  (ref, id) async => (await ref.watch(outfitsProvider.future))
      .where((outfit) => outfit.entries.any((entry) => entry.itemId == id))
      .toList(),
);

class OutfitController extends SyncedController<Outfit> {
  @override
  get collectionProvider => outfitSyncProvider;
  Future<void> save(Outfit outfit) async {
    await saveCommand((_) => {'op': 'save', 'value': outfit.toMap()});
  }

  Future<void> removeMany(Set<String> ids) async {
    final source = collection;
    for (final id in ids) {
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      final current = await future;
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      if (current.any((record) => record.id == id)) await remove(id);
    }
  }

  Future<void> moveMany(Set<String> ids, List<String> targetIds) async {
    final source = collection;
    final tags = await ref.read(outfitTagsProvider.future);
    final normalized = includeParentCategories(targetIds, tags).toList();
    if (targetIds.any((id) => !tags.any((tag) => tag.id == id))) {
      throw StateError('目标分类已删除，请重新选择');
    }
    for (final id in ids) {
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      await saveCommand((records) {
        final current = records.where((record) => record.id == id).firstOrNull;
        if (current == null) throw StateError('部分记录已删除，请刷新后重试');
        return {
          'op': 'save',
          'value': {
            ...current.toMap(),
            'tags': normalized,
            'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
          },
        };
      });
    }
  }

  Future<void> remove(String id) async {
    await saveCommand(
      (items) => {
        'op': 'delete',
        'id': id,
        '_base': {
          id:
              items.where((item) => item.id == id).firstOrNull?.syncVersion ??
              0,
        },
      },
    );
  }
}

class OutfitTagsController extends TagController {
  @override
  get collectionProvider => outfitTagSyncProvider;
  @override
  List<WardrobeTag> get defaults => defaultOutfitTags;
}
