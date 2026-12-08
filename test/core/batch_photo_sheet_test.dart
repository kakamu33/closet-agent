import 'dart:async';
import 'package:diexu/core/media/batch_photo_processor.dart';
import 'package:diexu/core/media/batch_photo_sheet.dart';
import 'package:diexu/core/media/photo_task_controller.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'batch_import_test.dart' show DraftDatabase, DraftImages;
import '../widget_test.dart' show SignedOut;

class ControlledTasks extends PhotoTasks {
  ControlledTasks(super.database);
  final records = {
    for (final id in ['a', 'b'])
      id: WardrobeItem(
        id: id,
        name: id,
        imagePaths: ['$id.jpg'],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
  };
  final requests = <Completer<String>>[];
  int commits = 0;
  @override
  Future<WardrobeItem?> readItem(String id) async => records[id];
  @override
  Future<String> processPhoto(String path) {
    final result = Completer<String>();
    requests.add(result);
    return result.future;
  }

  @override
  Future<void> commitPrepared(Map<String, Object?> row) async {
    commits++;
    records[row['id'] as String] = WardrobeItem.fromMap(
      Map<String, Object?>.from(row['after'] as Map),
    );
  }
}

void main() {
  testWidgets(
    'new multi-selection never reuses a completed one-item transform task',
    (tester) async {
      final db = DraftDatabase('a');
      db.states[PhotoTasks.journalKey] = {
        'status': 'done',
        'removing': false,
        'scope': 'wardrobe',
        'entries': [
          {'id': 'a', 'status': 'done'},
        ],
      };
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Column(
                  children: [
                    const PhotoTaskBanner(),
                    TextButton(
                      onPressed: () => showBatchPhotoSheet(
                        context,
                        ref,
                        ids: ['a', 'b'],
                        operation: BatchPhotoOperation.removeBackground,
                      ),
                      child: const Text('new'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('new'));
      await tester.pumpAndSettle();
      expect(find.text('批量移除背景'), findsOneWidget);
      expect(find.text('2 件衣物'), findsOneWidget);
      expect(find.text('开始处理'), findsOneWidget);
      expect(find.text('处理完成'), findsNothing);
      await tester.tap(find.text('开始处理'));
      await tester.pump();
      await tester.pump();
      tasks.requests.first.complete('a-cutout.png');
      for (var i = 0; i < 10; i++) {
        await tester.pump();
      }
      expect(tasks.requests, hasLength(2));
      tasks.requests.last.complete('b-cutout.png');
      await tester.pumpAndSettle();
      expect(tasks.commits, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('成功 2 件 · 失败 0 件 · 无照片跳过 0 件'), findsOneWidget);
      expect(find.text('批量图片编辑'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'unfinished previous task requires explicit inspection rather than replacing new selection',
    (tester) async {
      final db = DraftDatabase('a');
      db.states[PhotoTasks.journalKey] = {
        'status': 'paused',
        'removing': false,
        'entries': [
          {'id': 'a', 'status': 'pending'},
        ],
      };
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Column(
                  children: [
                    const PhotoTaskBanner(),
                    TextButton(
                      onPressed: () =>
                          showBatchPhotoSheet(context, ref, ids: ['a', 'b']),
                      child: const Text('new'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('new'));
      await tester.pumpAndSettle();
      expect(find.text('有一个未完成的图片任务'), findsOneWidget);
      expect(find.textContaining('本次选择 2 件'), findsOneWidget);
      expect(tasks.requests, isEmpty);
      await tester.tap(find.text('查看已有任务'));
      await tester.pumpAndSettle();
      expect(find.text('批量图片编辑'), findsOneWidget);
      expect(find.text('1 件衣物'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'closing a running sheet leaves a reachable task; pausing discards late output',
    (tester) async {
      final db = DraftDatabase('a');
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          authSessionProvider.overrideWith(SignedOut.new),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Column(
                  children: [
                    const PhotoTaskBanner(),
                    TextButton(
                      onPressed: () => showBatchPhotoSheet(
                        context,
                        ref,
                        ids: ['a', 'b'],
                        operation: BatchPhotoOperation.removeBackground,
                      ),
                      child: const Text('open'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始处理'));
      await tester.pump();
      await tester.pump();
      expect(tasks.requests, hasLength(1));
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.textContaining('图片处理 0/2'), findsOneWidget);
      await tester.tap(find.textContaining('图片处理 0/2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('暂停任务'));
      await tester.pump();
      tasks.requests.first.complete('late.png');
      await tester.pumpAndSettle();
      expect(tasks.commits, 0);
      expect(tasks.requests, hasLength(1));
      expect(find.text('继续未完成'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'pause can resume immediately; old request cannot overwrite the resumed task',
    () async {
      final db = DraftDatabase('a');
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      final sub = container.listen(photoTasksProvider(db), (_, _) {});
      await container.read(photoTasksProvider(db).future);
      await tasks.start(
        scope: 'wardrobe',
        ids: ['a'],
        removing: true,
        allPhotos: false,
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(tasks.requests, hasLength(1));
      await tasks.pause();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final resumed = tasks.resume();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(tasks.requests, hasLength(2));
      tasks.requests.first.complete('old-output.png');
      tasks.requests.last.complete('new-output.png');
      await resumed;
      expect(tasks.commits, 1);
      expect(tasks.records['a']!.imagePath, 'new-output.png');
      expect(container.read(photoTasksProvider(db)).value!['status'], 'done');
      sub.close();
      container.dispose();
    },
  );

  test(
    'completed entries are not processed again when retrying another item',
    () async {
      final db = DraftDatabase('a');
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      final sub = container.listen(photoTasksProvider(db), (_, _) {});
      await container.read(photoTasksProvider(db).future);
      await tasks.start(
        scope: 'wardrobe',
        ids: ['a', 'b'],
        removing: true,
        allPhotos: false,
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      tasks.requests.first.complete('a-output.png');
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(tasks.requests, hasLength(2));
      await tasks.pause();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      tasks.requests[1].complete('ignored.png');
      final resumed = tasks.resume();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(tasks.requests, hasLength(3));
      tasks.requests.last.complete('b-output.png');
      await resumed;
      expect(tasks.commits, 2);

      expect(tasks.records['a']!.imagePath, 'a-output.png');
      sub.close();
      container.dispose();
    },
  );

  test(
    'switching account discards late output and never writes the new account',
    () async {
      final first = DraftDatabase('a');
      final second = DraftDatabase('b');
      var active = first;
      final tasks = ControlledTasks(first);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWith((ref) => active),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(first).overrideWith(() => tasks),
        ],
      );
      final sub = container.listen(photoTasksProvider(first), (_, _) {});
      await container.read(photoTasksProvider(first).future);
      await tasks.start(
        scope: 'wardrobe',
        ids: ['a', 'b'],
        removing: true,
        allPhotos: false,
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      active = second;
      container.invalidate(databaseProvider);
      container.read(databaseProvider);
      tasks.requests.first.complete('late-other-account.png');
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(tasks.commits, 0);
      expect(tasks.requests, hasLength(1));
      expect(second.states, isEmpty);
      sub.close();
      container.dispose();
    },
  );

  test(
    'prepared output survives restart and is committed without another image request',
    () async {
      final db = DraftDatabase('a');
      final tasks = ControlledTasks(db);
      final before = tasks.records['a']!;
      db.states[PhotoTasks.journalKey] = {
        'status': 'running',
        'scope': 'wardrobe',
        'entries': [
          {
            'id': 'a',
            'status': 'prepared',
            'before': before.toMap(),
            'after': before.copyWith(imagePaths: ['prepared.png']).toMap(),
          },
        ],
      };
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          photoTasksProvider(db).overrideWith(() => tasks),
        ],
      );
      final sub = container.listen(photoTasksProvider(db), (_, _) {});
      await container.read(photoTasksProvider(db).future);
      await tasks.resume();
      expect(tasks.requests, isEmpty);
      expect(tasks.commits, 1);
      expect(tasks.records['a']!.imagePath, 'prepared.png');
      sub.close();
      container.dispose();
    },
  );

  test(
    'interrupted task reloads paused and never starts network automatically',
    () async {
      final db = DraftDatabase('a');
      db.states[PhotoTasks.journalKey] = {
        'status': 'running',
        'entries': [
          {'id': 'a', 'status': 'done'},
          {'id': 'b', 'status': 'processing'},
        ],
      };
      final tasks = ControlledTasks(db);
      final container = ProviderContainer(
        overrides: [photoTasksProvider(db).overrideWith(() => tasks)],
      );
      final sub = container.listen(photoTasksProvider(db), (_, _) {});
      final value = await container.read(photoTasksProvider(db).future);
      expect(value['status'], 'paused');
      expect((value['entries'] as List)[1]['status'], 'pending');
      expect((value['entries'] as List)[0]['status'], 'done');
      expect(tasks.requests, isEmpty);
      sub.close();
      container.dispose();
    },
  );
}
