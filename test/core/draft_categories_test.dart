import 'package:diexu/core/providers.dart';
import 'package:diexu/features/wardrobe/batch/draft_categories.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'batch_import_test.dart';

class SavedTags extends DraftTags {
  @override
  Future<void> save(WardrobeTag tag) async {
    final current = await future;
    validateTagName(tag, current);
    state = AsyncData([...current, tag]);
  }
}

void main() {
  test(
    'drafts survive reopen, stay account-local, publish ancestors and reuse same names',
    () async {
      final db = DraftDatabase('a');
      ProviderContainer open(DraftDatabase database) => ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(database),
          wardrobeTagsProvider.overrideWith(SavedTags.new),
        ],
      );
      var container = open(db);
      const parent = WardrobeTag(id: 'parent', name: '项链', sortOrder: 0);
      const child = WardrobeTag(
        id: 'child',
        name: '银项链',
        parentId: 'parent',
        sortOrder: 0,
      );
      final drafts = container.read(draftCategoriesProvider('batch').notifier);
      await drafts.save(parent);
      await drafts.save(child);
      expect((await container.read(wardrobeTagsProvider.future)).length, 1);
      container.dispose();
      container = open(db);
      expect(
        (await container.read(draftCategoriesProvider('batch').future)).length,
        2,
      );
      await container
          .read(wardrobeTagsProvider.notifier)
          .save(const WardrobeTag(id: 'existing', name: '项链', sortOrder: 1));
      final ids = await container
          .read(draftCategoriesProvider('batch').notifier)
          .publish(['child']);
      expect(ids, containsAll(['existing', 'child']));
      final saved = await container.read(wardrobeTagsProvider.future);
      expect(saved.where((t) => t.name == '项链').length, 1);
      expect(saved.singleWhere((t) => t.id == 'child').parentId, 'existing');
      expect(
        await container.read(draftCategoriesProvider('batch').notifier).publish(
          ['child'],
        ),
        contains('child'),
      );
      container.dispose();
      final other = open(DraftDatabase('b'));
      expect(
        await other.read(draftCategoriesProvider('batch').future),
        isEmpty,
      );
      other.dispose();
    },
  );

  test(
    'partial batch submission publishes only referenced draft categories',
    () async {
      final db = DraftDatabase('a');
      final imported = ImportedItems();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(SavedTags.new),
          wardrobeItemsProvider.overrideWith(() => imported),
        ],
      );
      final sub = container.listen(batchImportProvider, (_, _) {});
      final controller = container.read(batchImportProvider.notifier);
      await controller.addPhotos([XFile('one'), XFile('two')]);
      final rows = await container.read(batchImportProvider.future);
      final drafts = container.read(draftCategoriesProvider('batch').notifier);
      await drafts.save(
        const WardrobeTag(id: 'necklace', name: '项链', sortOrder: 0),
      );
      await drafts.save(const WardrobeTag(id: 'hat', name: '帽子', sortOrder: 1));
      await controller.updateFields(
        {rows.first.item.id},
        name: '银项链',
        tagIds: ['necklace'],
      );
      await controller.updateFields({rows.last.item.id}, tagIds: ['hat']);
      await controller.submit(ids: {rows.first.item.id});
      expect(imported.importedValues.single.tagIds, ['necklace']);
      final tags = await container.read(wardrobeTagsProvider.future);
      expect(tags.any((t) => t.id == 'necklace'), true);
      expect(tags.any((t) => t.id == 'hat'), false);
      expect(
        (await container.read(batchImportProvider.future)).last.submitted,
        false,
      );
      sub.close();
      container.dispose();
    },
  );
}
