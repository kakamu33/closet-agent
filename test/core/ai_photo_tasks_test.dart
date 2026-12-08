import 'dart:async';
import 'dart:convert';
import 'package:diexu/core/media/ai_photo_tasks.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/batch/batch_draft.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'batch_import_test.dart' show DraftDatabase, DraftImages;

class Edits extends AiPhotoTasks {
  Edits(super.database);
  final requests = <Completer<String>>[];
  final prompts = <String>[];
  @override
  Future<String> edit(String path, String prompt, {String? jobId}) {
    prompts.add(prompt);
    final c = Completer<String>();
    requests.add(c);
    return c.future;
  }
}

class Drafts extends BatchImportController {
  Drafts(this.item);
  WardrobeItem item;
  int writes = 0;
  @override
  Future<List<BatchDraft>> build() async => [
    BatchDraft(item: item, mutationId: 'm'),
  ];
  @override
  Future<void> replacePhotos(WardrobeItem before, WardrobeItem after) async {
    writes++;
    item = after;
    state = AsyncData([BatchDraft(item: item, mutationId: 'm')]);
  }
}

class SavedWardrobe extends WardrobeController {
  SavedWardrobe(this.item);
  WardrobeItem? item;
  int writes = 0;
  @override
  Future<List<WardrobeItem>> build() async => item == null ? [] : [item!];
  @override
  Future<void> replacePhotos(WardrobeItem before, WardrobeItem after) async {
    writes++;
    item = after;
    state = AsyncData([after]);
  }

  void change(WardrobeItem? next) {
    item = next;
    state = AsyncData(next == null ? [] : [next]);
  }
}

Future<void> settle() async {
  for (var i = 0; i < 15; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test(
    'bulk edits share a prompt, run serially, and each result needs acceptance',
    () async {
      final db = DraftDatabase('a');
      final tasks = Edits(db);
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiPhotoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(aiPhotoTasksProvider(db), (_, _) {});
      addTearDown(sub.close);
      await tasks.enqueue(
        scope: 'wardrobe',
        photos: [
          {'id': 'a', 'name': '白衬衫', 'path': 'a.png'},
          {'id': 'b', 'name': '白裙', 'path': 'b.png'},
        ],
        prompt: '校正白色，减轻偏黄',
      );
      await settle();
      expect(tasks.requests.length, 1);
      tasks.requests.first.complete('a-edited.png');
      await settle();
      expect(tasks.requests.length, 2);
      tasks.requests.last.complete('b-edited.png');
      await settle();
      final rows = await tasks.future;
      expect(rows.every((r) => r['status'] == 'ready'), isTrue);
      expect(tasks.prompts, ['校正白色，减轻偏黄', '校正白色，减轻偏黄']);
      final applied = <String>[];
      await tasks.accept(
        rows.first['id'] as String,
        apply: (source, output) async {
          applied.add(output);
        },
      );
      expect(applied, ['a-edited.png']);
      expect((await tasks.future).single['target'], 'b');
    },
  );

  for (final change in ['attributes', 'replaced', 'deleted']) {
    test(
      'saved-item AI edit respects latest $change and accepts only after confirmation',
      () async {
        final db = DraftDatabase('a');
        final item = WardrobeItem(
          id: 'saved',
          name: '短裙',
          color: '白色',
          imagePaths: ['source.png'],
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );
        final wardrobe = SavedWardrobe(item);
        db.states[AiPhotoTasks.journalKey] = {
          'rows': [
            {
              'id': 'saved-task',
              'scope': change == 'attributes' ? 'wardrobe' : 'item/saved',
              'target': 'saved',
              'source': 'source.png',
              'output': 'edited.png',
              'status': 'ready',
              'name': '短裙',
            },
          ],
        };
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeItemsProvider.overrideWith(() => wardrobe),
          ],
        );
        addTearDown(c.dispose);
        final sub = c.listen(aiPhotoTasksProvider(db), (_, _) {});
        addTearDown(sub.close);
        await c.read(aiPhotoTasksProvider(db).future);
        await c.read(wardrobeItemsProvider.future);
        expect(wardrobe.writes, 0);
        wardrobe.change(
          change == 'deleted'
              ? null
              : WardrobeItem.fromMap({
                  ...item.toMap(),
                  'color': '蓝色',
                  if (change == 'replaced')
                    'image_paths_json': jsonEncode(['new-photo.png']),
                }),
        );
        final task = c.read(aiPhotoTasksProvider(db).notifier);
        if (change == 'attributes') {
          await task.accept('saved-task');
          expect(wardrobe.item!.color, '蓝色');
          expect(wardrobe.item!.imagePaths, ['edited.png']);
          expect(wardrobe.item!.details.originals['edited.png'], 'source.png');
          expect(wardrobe.writes, 1);
          expect(await task.future, isEmpty);
        } else {
          await expectLater(task.accept('saved-task'), throwsStateError);
          expect(wardrobe.writes, 0);
          expect((await task.future).single['status'], 'ready');
        }
      },
    );
  }

  test(
    'AI results remain previews until accepted; manual attributes survive',
    () async {
      final db = DraftDatabase('a'), images = DraftImages();
      final tasks = Edits(db);
      final drafts = Drafts(
        WardrobeItem(
          id: 'a',
          name: '天蓝短裙',
          color: '蓝色',
          imagePaths: ['source.png'],
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(images),
          aiPhotoTasksProvider(db).overrideWith(() => tasks),
          batchImportProvider.overrideWith(() => drafts),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(aiPhotoTasksProvider(db), (_, _) {});
      addTearDown(sub.close);
      await c.read(aiPhotoTasksProvider(db).future);
      await tasks.enqueue(
        scope: 'batch',
        photos: [
          {'id': 'a', 'name': '短裙', 'path': 'source.png'},
        ],
        prompt: '校正天蓝色',
      );
      await settle();
      tasks.requests.single.complete('edited.png');
      await settle();
      expect((await tasks.future).single['status'], 'ready');
      expect(drafts.writes, 0);
      await tasks.accept((await tasks.future).single['id'] as String);
      expect(drafts.item.imagePath, 'edited.png');
      expect(drafts.item.color, '蓝色');
      expect(drafts.item.details.originals['edited.png'], 'source.png');
      expect(drafts.writes, 1);
    },
  );
  test(
    'cancel ignores and cleans a late output; queue survives reopening paused',
    () async {
      final db = DraftDatabase('a'), images = DraftImages();
      final tasks = Edits(db);
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(images),
          aiPhotoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      final sub = c.listen(aiPhotoTasksProvider(db), (_, _) {});
      await c.read(aiPhotoTasksProvider(db).future);
      await tasks.enqueue(
        scope: 'single',
        photos: [
          {'id': 'a', 'name': '衣服', 'path': 'source.png'},
        ],
        prompt: '提亮',
      );
      await settle();
      await tasks.pause();
      tasks.requests.single.complete('late.png');
      await settle();
      expect(images.deleted, contains('late.png'));
      expect((await tasks.future).single['status'], 'paused');
      sub.close();
      c.dispose();
      final d = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(d.dispose);
      expect(
        (await d.read(aiPhotoTasksProvider(db).future)).single['status'],
        'paused',
      );
    },
  );
  test(
    'a changed photo cannot be overwritten by a pending AI preview',
    () async {
      final db = DraftDatabase('a');
      db.states[AiPhotoTasks.journalKey] = {
        'rows': [
          {
            'id': 'task',
            'scope': 'batch',
            'target': 'a',
            'source': 'old.png',
            'output': 'edited.png',
            'status': 'ready',
          },
        ],
      };
      final drafts = Drafts(
        WardrobeItem(
          id: 'a',
          name: '衣服',
          imagePaths: ['new.png'],
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          batchImportProvider.overrideWith(() => drafts),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(aiPhotoTasksProvider(db), (_, _) {});
      addTearDown(sub.close);
      await c.read(aiPhotoTasksProvider(db).future);
      await expectLater(
        c.read(aiPhotoTasksProvider(db).notifier).accept('task'),
        throwsStateError,
      );
      expect(drafts.writes, 0);
    },
  );
}
