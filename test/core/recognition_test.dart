import 'package:diexu/features/wardrobe/recognition/recognition_coordinator.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_image.dart';
import 'dart:ui' as ui;
import 'photo_editor_test.dart' show sample;
import 'dart:async';
import 'dart:typed_data';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/core/media/cloud_media_store.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_controller.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_merge.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'batch_import_test.dart';
import 'assistant_repository_test.dart' show TestAuth;

class RecognitionAccount extends AuthSessionController {
  @override
  Future<AuthUser?> build() async => TestAuth().currentUser();
}

class RecognitionMedia extends CloudMediaStore {
  RecognitionMedia()
    : super(client: CloudBaseClient(), local: DraftImages(), ownerId: 'a');
  @override
  Future<Uint8List> read(String path, String token) async =>
      Uint8List.fromList([1, 2, 3]);
  @override
  Future<String> upload(
    String path,
    String owner,
    String token, {
    Uint8List? preparedBytes,
  }) async => 'storage://private/a/${'b' * 64}';
}

class RecognitionApi extends RecognitionRepository {
  RecognitionApi() : super(client: CloudBaseClient(), auth: TestAuth());
  final remote = <String, Map<String, Object?>>{};
  Completer<void>? creating;
  @override
  Future<Map<String, Object?>> call(
    String owner,
    String action, [
    Map<String, Object?> payload = const {},
  ]) async {
    if (action == 'create') {
      if (creating != null) await creating!.future;
      remote[payload['id'] as String] = {...payload, 'status': 'queued'};
      return {'id': payload['id'], 'status': 'queued'};
    }
    if (action == 'cancel') {
      for (final id in payload['ids'] as List) {
        remote[id]?['status'] = 'cancelled';
      }
      return {'tasks': []};
    }
    if (action == 'status') {
      return {
        'tasks': [
          for (final id in payload['ids'] as List)
            if (remote[id] != null) {...remote[id]!},
        ],
      };
    }
    return {'ok': true};
  }
}

void main() {
  test(
    'merge protects manual values and explicit clearing, omits uncertainty, normalizes parent categories',
    () {
      final item = WardrobeItem(
        id: 'i',
        name: '用户名称',
        color: '',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final result = {
        'suggestions': {
          'name': {'value': 'AI名称', 'confidence': 'high'},
          'color': {'value': '红色', 'confidence': 'high'},
          'fit': {'value': '宽松', 'confidence': 'medium'},
          'pattern': {'value': '纯色', 'confidence': 'high'},
          'category_ids': {
            'value': ['child', 'foreign'],
            'confidence': 'high',
          },
        },
      };
      final merged = mergeRecognition(
        item,
        result,
        {'color'},
        categories: const [
          WardrobeTag(id: 'parent', name: '上装', sortOrder: 0),
          WardrobeTag(
            id: 'child',
            name: 'T恤',
            parentId: 'parent',
            sortOrder: 0,
          ),
        ],
      );
      final userCleared = markRecognitionFieldsManual(item, ['color']);
      expect(mergeRecognition(userCleared, result, {}).color, '');
      expect(merged.name, '用户名称');
      expect(merged.color, '');
      expect(merged.details.values['fit'], isNull);
      expect(merged.details.values['pattern'], '纯色');
      expect(merged.tagIds, containsAll(['child', 'parent']));
      expect(merged.tagIds, isNot(contains('foreign')));
    },
  );
  test('lost enqueue acknowledgement retries original request ID', () async {
    final db = DraftDatabase('a');
    db.states[RecognitionController.key] = {
      'jobs': {
        'batch/item': {
          'id': 'original-request',
          'draft_id': 'batch/item',
          'scope': 'batch',
          'item_id': 'item',
          'status': 'failed',
          'create_uncertain': true,
          'revision': 'revision',
          'paths': <String>[],
        },
      },
    };
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        authSessionProvider.overrideWith(RecognitionAccount.new),
        authRepositoryProvider.overrideWithValue(TestAuth()),
        recognitionRepositoryProvider.overrideWithValue(RecognitionApi()),
      ],
    );
    await container.read(authSessionProvider.future);
    await container.read(recognitionProvider.future);
    await container.read(recognitionProvider.notifier).retry('batch', 'item');
    final jobs = await container.read(recognitionProvider.future);
    expect(jobs['batch/item']!['id'], 'original-request');
    expect(jobs.keys.any((key) => key.startsWith('cancel/')), false);
    container.dispose();
  });

  testWidgets(
    'recognition derivative decodes as PNG and leaves original unchanged',
    (tester) async {
      await tester.runAsync(() async {
        final image = await sample();
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
        image.dispose();
        final before = List<int>.of(bytes);
        final output = await recognitionImage(bytes);
        final codec = await ui.instantiateImageCodec(output);
        final decoded = (await codec.getNextFrame()).image;
        expect(decoded.width, 2);
        expect(decoded.height, 2);
        expect(bytes, before);
        decoded.dispose();
        codec.dispose();
      });
    },
  );

  testWidgets(
    'late completion cannot alter a manually submitted batch item; result and untouched draft survive',
    (tester) async {
      final db = DraftDatabase('a');
      final api = RecognitionApi();
      final items = ImportedItems();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recognitionImagePreparerProvider.overrideWithValue(
            (bytes) async => bytes,
          ),
          authSessionProvider.overrideWith(RecognitionAccount.new),
          authRepositoryProvider.overrideWithValue(TestAuth()),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(DraftTags.new),
          wardrobeItemsProvider.overrideWith(() => items),
          cloudMediaStoreProvider.overrideWithValue(RecognitionMedia()),
          recognitionRepositoryProvider.overrideWithValue(api),
        ],
      );
      final sub = container.listen(batchImportProvider, (_, _) {});
      final jobs = container.listen(recognitionProvider, (_, _) {});
      await container.read(authSessionProvider.future);
      final coordination=container.listen(recognitionCoordinatorProvider,(_,_){});
      final batch = container.read(batchImportProvider.notifier);
      await batch.addPhotos([XFile('photo'), XFile('second')]);
      await tester.pump(const Duration(seconds: 3));
      await container.read(recognitionProvider.notifier).refresh();
      await tester.pump();
      final rows = await container.read(batchImportProvider.future);
      final row = rows.first;
      final sibling = rows.last;
      await container.read(recognitionProvider.notifier).refresh();
      final task = (await container.read(
        recognitionProvider.future,
      ))['batch/${row.item.id}']!;
      expect(task['status'], 'queued', reason: task.toString());
      expect(task['error'], isNull);
      expect(api.remote, isNotEmpty);
      await batch.updateFields({row.item.id}, name: '手动录入', color: '');
      await batch.updateFields({sibling.item.id}, color: '');
      final siblingTask = (await container.read(
        recognitionProvider.future,
      ))['batch/${sibling.item.id}']!;
      api.remote[siblingTask['id']]!['status'] = 'succeeded';
      api.remote[siblingTask['id']]!['result'] = {
        'suggestions': {
          'name': {'value': '识别衬衫', 'confidence': 'high'},
          'color': {'value': '蓝色', 'confidence': 'high'},
        },
      };
      await container.read(recognitionProvider.notifier).refresh();
      await tester.pump();
      final updatedSibling = (await container.read(
        batchImportProvider.future,
      )).last;
      expect(updatedSibling.item.name, '识别衬衫');
      expect(updatedSibling.item.color, '');
      expect(updatedSibling.submitted, false);
      await batch.submit(ids: {row.item.id});
      api.remote[task['id']]!['status'] = 'succeeded';
      api.remote[task['id']]!['result'] = {
        'suggestions': {
          'name': {'value': '迟到名称', 'confidence': 'high'},
          'color': {'value': '黄色', 'confidence': 'high'},
        },
      };
      await container.read(recognitionProvider.notifier).refresh();
      expect(items.importedValues.single.name, '手动录入');
      expect(
        (await container.read(batchImportProvider.future)).first.item.color,
        '',
      );
      expect(
        (await container.read(
          recognitionProvider.future,
        ))['batch/${row.item.id}']!['status'],
        'cancelled',
      );
      coordination.close();
      sub.close();
      jobs.close();
      container.dispose();
    },
  );
}
