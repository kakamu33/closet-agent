import 'dart:async';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/batch/draft_categories.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'batch_import_test.dart';
import '../batch_import_screen_test.dart' show BatchAccount;

class UncertainImport extends ImportedItems {
  bool first = true;
  @override
  Future<void> importItem(WardrobeItem item, String mutationId) async {
    mutations[mutationId] = item.id;
    if (first) {
      first = false;
      throw TimeoutException('ack lost');
    }
  }
}

void main() {
  test(
    'category failure before item write unlocks draft for correction and removal',
    () async {
      final db = DraftDatabase('a');
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(DraftTags.new),
          wardrobeItemsProvider.overrideWith(ImportedItems.new),
          authSessionProvider.overrideWith(BatchAccount.new),
        ],
      );
      final sub = c.listen(batchImportProvider, (_, _) {});
      final controller = c.read(batchImportProvider.notifier);
      await controller.addPhotos([XFile('photo')]);
      final id = (await c.read(batchImportProvider.future)).single.item.id;
      await c
          .read(draftCategoriesProvider('batch').notifier)
          .save(
            const WardrobeTag(
              id: 'child',
              name: '子分类',
              parentId: 'deleted-parent',
              sortOrder: 0,
            ),
          );
      await controller.updateFields({id}, name: '草稿', tagIds: ['child']);
      await expectLater(controller.submit(), throwsStateError);
      expect(
        (await c.read(batchImportProvider.future)).single.committing,
        false,
      );
      await controller.updateFields({id}, name: '修正', tagIds: []);
      expect((await c.read(batchImportProvider.future)).single.item.name, '修正');
      await controller.remove({id});
      expect(await c.read(batchImportProvider.future), isEmpty);
      sub.close();
      c.dispose();
    },
  );
  test(
    'unknown item acknowledgement stays frozen and retry reuses mutation identity',
    () async {
      final db = DraftDatabase('a'), items = UncertainImport();
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(DraftTags.new),
          wardrobeItemsProvider.overrideWith(() => items),
          authSessionProvider.overrideWith(BatchAccount.new),
        ],
      );
      final sub = c.listen(batchImportProvider, (_, _) {});
      final controller = c.read(batchImportProvider.notifier);
      await controller.addPhotos([XFile('photo')]);
      final id = (await c.read(batchImportProvider.future)).single.item.id;
      await controller.updateFields({id}, name: '衣物');
      await expectLater(controller.submit(), throwsA(isA<TimeoutException>()));
      expect((await c.read(batchImportProvider.future)).single.writing, true);
      await controller.updateFields({id}, name: '不能覆盖');
      await controller.submit();
      expect(items.mutations.length, 1);
      expect((await c.read(batchImportProvider.future)).single.submitted, true);
      sub.close();
      c.dispose();
    },
  );
}
