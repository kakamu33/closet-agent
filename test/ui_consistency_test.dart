import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:diexu/core/widgets/item_image.dart';
import 'package:diexu/features/wardrobe/presentation/item_form_screen.dart';
import 'widget_test.dart' show SignedOut;
import 'core/batch_import_test.dart' show DraftTags;
import 'ui_repair_layout_test.dart' show capture;
import 'package:diexu/core/media/ai_photo_sheet.dart';
import 'package:diexu/core/media/ai_photo_tasks.dart';
import 'package:diexu/core/media/image_tasks_banner.dart';
import 'package:diexu/core/media/photo_task_controller.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/theme/app_theme.dart';
import 'package:diexu/features/outfits/presentation/outfit_form_screen.dart';
import 'package:diexu/features/wardrobe/domain/item_details.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_facts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'core/batch_import_test.dart' show DraftDatabase, DraftImages;
import 'assistant_screen_test.dart' as fixtures show Items;

class EmptyOutfitTags extends OutfitTagsController {
  @override
  Future<List<WardrobeTag>> build() async => [];
}

class PromptTasks extends AiPhotoTasks {
  PromptTasks(super.database);
  String? received;
  int count = 0;
  @override
  Future<List<Map<String, Object?>>> build() async => [];
  @override
  Future<void> enqueue({
    required String scope,
    required List<Map<String, String>> photos,
    required String prompt,
  }) async {
    received = prompt;
    count = photos.length;
  }
}

void main() {
  setUpAll(() async {
    await (FontLoader('SourceHanSansCN')
          ..addFont(rootBundle.load('assets/fonts/SourceHanSansCN-Normal.otf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets(
    'single item photo actions stay below selected thumbnails and share full screen viewer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = DraftDatabase('a');
      final key = GlobalKey();
      final item = WardrobeItem(
        id: 'item',
        name: '天蓝色短袖衬衫',
        imagePaths: ['a', 'b'],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeTagsProvider.overrideWith(DraftTags.new),
            wardrobeItemsProvider.overrideWith(fixtures.Items.new),
            authSessionProvider.overrideWith(SignedOut.new),
            imageBytesProvider.overrideWith(
              (ref, path) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) =>
                RepaintBoundary(key: key, child: child!),
            home: ItemFormScreen(item: item),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('图片处理'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('编辑图片')).dy,
        greaterThan(tester.getBottomLeft(find.byType(ItemImage).first).dy),
      );
      await tester.tap(find.bySemanticsLabel('选择第 2 张照片'));
      await tester.pumpAndSettle();
      await capture(tester, key, 'item-form-tools');
      await tester.tap(find.text('查看'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭图片'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('outfit form keeps edited content until explicit discard', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeItemsProvider.overrideWith(fixtures.Items.new),
          outfitTagsProvider.overrideWith(EmptyOutfitTags.new),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const OutfitFormScreen()),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '周末搭配');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的搭配？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('周末搭配'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.byType(OutfitFormScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'AI instructions are multiline, state photo count and start only on confirmation',
    (tester) async {
      final db = DraftDatabase('a');
      final tasks = PromptTasks(db);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiPhotoTasksProvider(db).overrideWith(() => tasks),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(
              body: AiPhotoEntry(
                scope: 'batch',
                photos: [
                  {'id': 'a', 'name': '裙子', 'path': 'a'},
                  {'id': 'b', 'name': '裤子', 'path': 'b'},
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('AI 修图'));
      await tester.pumpAndSettle();
      expect(find.text('你想怎样修正照片？'), findsOneWidget);
      expect(find.textContaining('所选 2 张'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.minLines, 3);
      expect(field.maxLines, 6);
      await tester.enterText(find.byType(TextField), '校正偏色\n保留纹理');
      expect(tasks.received, isNull);
      await tester.tap(find.text('开始修图'));
      await tester.pumpAndSettle();
      expect(tasks.count, 2);
      expect(tasks.received, '校正偏色\n保留纹理');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('mixed image work uses one entry with accurate AI state', (
    tester,
  ) async {
    final db = DraftDatabase('a');
    db.states[PhotoTasks.journalKey] = {
      'scope': 'batch',
      'status': 'paused',
      'entries': [
        {'id': 'p', 'status': 'pending'},
      ],
    };
    db.states[AiPhotoTasks.journalKey] = {
      'rows': [
        {'id': 'a', 'scope': 'batch', 'status': 'failed'},
      ],
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: ImageTasksBanner(scope: 'batch')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('图片任务 · 1 张暂停或失败'), findsOneWidget);
    expect(find.byType(InkWell), findsOneWidget);
    await tester.tap(find.textContaining('图片任务'));
    await tester.pumpAndSettle();
    expect(find.text('图片编辑与抠图'), findsOneWidget);
    expect(find.text('AI 修图'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test('irrelevant fields are hidden and category wins over stale AI role', () {
    final item = WardrobeItem(
      id: 'a',
      name: '连帽卫衣',
      details: const ItemDetails({
        'garment_role': 'shoes',
        'sleeve_length': '长袖',
      }),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(
      recognitionFieldsForItem(item, ['下装', '短裤']).keys,
      isNot(contains('sleeve_length')),
    );
    expect(recognitionFieldsForItem(item, ['下装', '短裤'])['length'], '裤长');
    expect(
      recognitionFieldsForItem(item, ['上装', '卫衣']).keys,
      contains('sleeve_length'),
    );
    expect(recognitionFieldsForItem(item, ['鞋子']).keys, isNot(contains('fit')));
    expect(item.details.values['sleeve_length'], '长袖');
  });
}
