import 'dart:async';
import 'dart:convert';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/database/app_database.dart';
import 'package:diexu/features/wardrobe/batch/batch_draft.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/data/image_store.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class DraftDatabase extends AppDatabase {
  DraftDatabase(String owner) : super(userId: owner);
  final states = <String, Map<String, Object?>>{};
  bool failWrite = false;
  @override
  Future<T> runLocal<T>(Future<T> Function() action) => action();
  @override
  Future<Map<String, Object?>?> readSyncState(String key) async =>
      states[key] == null
      ? null
      : Map<String, Object?>.from(jsonDecode(jsonEncode(states[key])) as Map);
  @override
  Future<void> writeSyncState(String key, Map<String, Object?> data) async {
    if (failWrite) {
      failWrite = false;
      throw StateError('disk full');
    }
    states[key] = Map<String, Object?>.from(
      jsonDecode(jsonEncode(data)) as Map,
    );
  }
}

class DraftImages extends ImageStore {
  final deleted = <String>[];
  Completer<String>? pending;
  var serial = 0;
  @override
  Future<String> persist(XFile image) async =>
      pending == null ? 'wardrobe_images/${serial++}.jpg' : pending!.future;
  @override
  Future<void> delete(String path) async => deleted.add(path);
}

class DraftTags extends WardrobeTagsController {
  @override
  Future<List<WardrobeTag>> build() async => const [
    WardrobeTag(id: 'tag', name: '上装', sortOrder: 0),
  ];
}

class ImportedItems extends WardrobeController {
  final mutations = <String, String>{};
  final importedValues = <WardrobeItem>[];
  int attempts = 0;
  void Function()? afterImport;
  @override
  Future<List<WardrobeItem>> build() async => [];
  @override
  Future<void> importItem(WardrobeItem item, String mutationId) async {
    attempts++;
    importedValues.add(item);
    mutations[mutationId] = item.id;
    afterImport?.call();
  }
}

void main() {
  late DraftDatabase db;
  late DraftImages images;
  late ImportedItems items;
  late ProviderContainer container;
  late ProviderSubscription<AsyncValue<List<BatchDraft>>> subscription;
  setUp(() async {
    db = DraftDatabase('a');
    images = DraftImages();
    items = ImportedItems();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWithValue(images),
        wardrobeTagsProvider.overrideWith(DraftTags.new),
        wardrobeItemsProvider.overrideWith(() => items),
      ],
    );
    subscription = container.listen(batchImportProvider, (_, _) {});
    await container.read(batchImportProvider.future);
  });
  tearDown(() {
    subscription.close();
    container.dispose();
  });
  test(
    'more attributes brand updates canonical field and survives draft reload',
    () async {
      final controller = container.read(batchImportProvider.notifier);
      await controller.addPhotos([XFile('photo.jpg')]);
      final id = (await container.read(
        batchImportProvider.future,
      )).first.item.id;
      await controller.editFact(id, 'brand', '测试品牌');
      final item = (await container.read(
        batchImportProvider.future,
      )).first.item;
      expect(item.brand, '测试品牌');
      expect(item.details.values.containsKey('brand'), false);
      container.invalidate(batchImportProvider);
      final restored = (await container.read(
        batchImportProvider.future,
      )).first.item;
      expect(restored.brand, '测试品牌');
    },
  );
  test(
    'batch photo replacement preserves queued name edits, persists drafts and follows normal submission',
    () async {
      final controller = container.read(batchImportProvider.notifier);
      await controller.addPhotos([XFile('photo.jpg')]);
      final before = (await container.read(
        batchImportProvider.future,
      )).single.item;
      await controller.updateFields({before.id}, name: '批量衣物', color: '蓝色');
      final after = before.copyWith(
        imagePaths: ['wardrobe_images/edited.png'],
        details: before.details.copyWith(
          originals: {'wardrobe_images/edited.png': before.imagePath!},
        ),
      );
      await controller.replacePhotos(before, after);
      container.invalidate(batchImportProvider);
      final saved = (await container.read(
        batchImportProvider.future,
      )).single.item;
      expect(saved.name, '批量衣物');
      expect(saved.color, '蓝色');
      expect(saved.imagePath, 'wardrobe_images/edited.png');
      expect(saved.details.originals[saved.imagePath], before.imagePath);
      final recovered = container.read(batchImportProvider.notifier);
      await recovered.submit();
      expect(
        items.importedValues.single.details.originals[saved.imagePath],
        before.imagePath,
      );
      await expectLater(
        recovered.replacePhotos(saved, before),
        throwsStateError,
      );
    },
  );
  test(
    'one photo per draft; queued edits preserve names, colors and classifications across reopen',
    () async {
      final c = container.read(batchImportProvider.notifier);
      await c.addPhotos([XFile('a'), XFile('b')]);
      var rows = await container.read(batchImportProvider.future);
      final ids = rows.map((row) => row.item.id).toSet();
      await Future.wait([
        c.updateFields({rows[0].item.id}, name: '衬衫'),
        c.updateFields(ids, color: '蓝色', tagIds: ['tag']),
      ]);
      container.invalidate(batchImportProvider);
      rows = await container.read(batchImportProvider.future);
      expect(rows.first.item.name, '衬衫');
      expect(rows.map((row) => row.item.color), everyElement('蓝色'));
      expect(rows.first.item.tagIds, ['tag']);
      expect(items.mutations, isEmpty);
    },
  );
  test(
    'interrupted completion resumes with stable mutation IDs; submitted rows and their photos are preserved',
    () async {
      final c = container.read(batchImportProvider.notifier);
      await c.addPhotos([XFile('a'), XFile('b')]);
      final ids = (await container.read(
        batchImportProvider.future,
      )).map((row) => row.item.id).toSet();
      await c.updateFields(ids, name: '衬衫');
      items.afterImport = () {
        db.failWrite = true;
        items.afterImport = null;
      };
      await expectLater(c.submit(), throwsStateError);
      var rows = await container.read(batchImportProvider.future);
      expect(rows.first.committing, true);
      await c.remove({rows.first.item.id});
      expect(images.deleted, isEmpty);
      container.invalidate(batchImportProvider);
      await container.read(batchImportProvider.future);
      final recovered = container.read(batchImportProvider.notifier);
      await recovered.submit();
      rows = await container.read(batchImportProvider.future);
      expect(rows.every((row) => row.submitted), true);
      expect(items.attempts, 3);
      expect(items.mutations.length, 2);
      await recovered.submit();
      expect(items.attempts, 3);
      await recovered.clearSubmitted();
      expect(await container.read(batchImportProvider.future), isEmpty);
      expect(images.deleted, isEmpty);
    },
  );
  test(
    'account changes during photo copy cannot write drafts into the next account',
    () async {
      images.pending = Completer<String>();
      final operation = container.read(batchImportProvider.notifier).addPhotos([
        XFile('a'),
      ]);
      await Future<void>.delayed(Duration.zero);
      final other = DraftDatabase('b');
      container.updateOverrides([
        databaseProvider.overrideWithValue(other),
        imageStoreProvider.overrideWithValue(images),
        wardrobeTagsProvider.overrideWith(DraftTags.new),
        wardrobeItemsProvider.overrideWith(() => items),
      ]);
      await container.read(batchImportProvider.future);
      images.pending!.complete('wardrobe_images/a.jpg');
      await operation;
      expect(other.states, isEmpty);
      expect(images.deleted, ['wardrobe_images/a.jpg']);
    },
  );
  test(
    'unnamed drafts cannot be submitted; discarding cleans only unsubmitted photos',
    () async {
      final c = container.read(batchImportProvider.notifier);
      await c.addPhotos([XFile('a')]);
      await expectLater(c.submit(), throwsException);
      expect(items.mutations, isEmpty);
      final id = (await container.read(
        batchImportProvider.future,
      )).single.item.id;
      await c.remove({id});
      expect(images.deleted.length, 1);
    },
  );
}
