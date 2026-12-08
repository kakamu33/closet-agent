import 'package:uuid/uuid.dart';
import '../../features/wardrobe/domain/wardrobe_tag.dart';
import 'synced_controller.dart';

abstract class TagController extends SyncedController<WardrobeTag> {
  List<WardrobeTag> get defaults;
  Future<void> save(WardrobeTag tag) async {
    await saveCommand((tags) {
      validateTagName(tag, tags);
      return {
        'op': 'save',
        'values': [tag.toMap()],
      };
    });
  }

  Future<void> seedDefaults(String userId) async {
    await saveCommand((_) {
      final ids = {
        for (final tag in defaults)
          tag.id: const Uuid().v5(
            Namespace.url.value,
            '$userId/${collection.name}/${tag.id}',
          ),
      };
      return {
        'op': 'save',
        'values': [
          for (final tag in defaults)
            WardrobeTag(
              id: ids[tag.id]!,
              name: tag.name,
              parentId: tag.parentId == null ? null : ids[tag.parentId],
              sortOrder: tag.sortOrder,
            ).toMap(),
        ],
      };
    });
  }

  Future<void> reorder(List<WardrobeTag> tags) async {
    await saveCommand(
      (_) => {
        'op': 'reorder',
        'values': [
          for (var i = 0; i < tags.length; i++)
            WardrobeTag(
              id: tags[i].id,
              syncVersion: tags[i].syncVersion,
              name: tags[i].name,
              parentId: tags[i].parentId,
              sortOrder: i,
            ).toMap(),
        ],
      },
    );
  }

  Future<void> remove(String id) async {
    await saveCommand(
      (tags) => {
        'op': 'delete',
        '_base': {
          for (final tag in tags.where(
            (tag) => tag.id == id || tag.parentId == id,
          ))
            tag.id: tag.syncVersion,
        },
        'ids': [
          ...tags.where((tag) => tag.parentId == id).map((tag) => tag.id),
          id,
        ],
      },
    );
  }
}
