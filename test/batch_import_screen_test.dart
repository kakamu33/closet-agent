import 'package:diexu/features/wardrobe/batch/draft_categories.dart';
import 'dart:convert';
import 'package:diexu/core/widgets/item_image.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/widgets/selection_mark.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:diexu/features/wardrobe/batch/batch_draft.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_screen.dart';
import 'package:diexu/features/wardrobe/batch/batch_import_controller.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'core/batch_import_test.dart'
    show DraftDatabase, DraftImages, DraftTags, ImportedItems;

class BatchAccount extends AuthSessionController {
  @override
  Future<AuthUser?> build() async => null;
}

class EditableTags extends DraftTags {
  @override
  Future<void> save(WardrobeTag tag) async {
    final current = await future;
    validateTagName(tag, current);
    state = AsyncData([...current, tag]);
  }
}

void main() {
  testWidgets(
    'batch preview accepts unbounded image size without layout errors',
    (tester) async {
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            imageBytesProvider.overrideWith((ref, path) async => bytes),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: InteractiveViewer(
                    child: ItemImage(
                      path: 'photo',
                      size: double.infinity,
                      original: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget);
    },
  );

  testWidgets(
    'reopening batch import does not count retained submission receipts',
    (tester) async {
      final db = DraftDatabase('a');
      final now = DateTime(2026);
      db.states[BatchImportController.journalKey] = {
        'drafts': [
          BatchDraft(
            item: WardrobeItem(
              id: 'deleted',
              name: '已删除衣物',
              createdAt: now,
              updatedAt: now,
            ),
            mutationId: 'old',
          ).markSubmitted().toMap(),
        ],
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeTagsProvider.overrideWith(DraftTags.new),
            wardrobeItemsProvider.overrideWith(ImportedItems.new),
            authSessionProvider.overrideWith(BatchAccount.new),
          ],
          child: const MaterialApp(home: BatchImportScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('一次整理，多件入橱'), findsOneWidget);
      expect(find.textContaining('本次已录入'), findsNothing);
      expect(find.textContaining('自动同步中'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'new categories stay in local draft until submission; custom colors are remembered',
    (tester) async {
      final db = DraftDatabase('a');
      final now = DateTime(2026);
      db.states[BatchImportController.journalKey] = {
        'drafts': [
          BatchDraft(
            item: WardrobeItem(
              id: 'item',
              name: '外套',
              createdAt: now,
              updatedAt: now,
            ),
            mutationId: 'op',
          ).toMap(),
        ],
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeTagsProvider.overrideWith(EditableTags.new),
            wardrobeItemsProvider.overrideWith(ImportedItems.new),
            authSessionProvider.overrideWith(BatchAccount.new),
          ],
          child: const MaterialApp(home: BatchImportScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('一级分类'));
      await tester.pumpAndSettle();
      final label = find.byKey(const ValueKey('category-name-label'));
      final input = find.byKey(const ValueKey('category-name-input'));
      expect(
        tester.getBottomLeft(label).dy,
        lessThan(tester.getTopLeft(input).dy),
      );
      expect(tester.widget<TextField>(input).decoration!.labelText, isNull);
      // A focused field must retain separation when the keyboard reduces space.
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(label).dy,
        lessThan(tester.getTopLeft(input).dy),
      );
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '外套');
      await tester.pump();
      await tester.tap(find.text('创建并选中'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('在「外套」下新增二级分类'));
      await tester.pumpAndSettle();
      expect(find.text('所属分类：外套'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '风衣');
      await tester.pump();
      await tester.tap(find.text('创建并选中'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .byWidgetPredicate(
              (widget) => widget is SelectionToggle && widget.label == '选择外套',
            )
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '风衣'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectionToggle>(
              find
                  .byWidgetPredicate(
                    (widget) =>
                        widget is SelectionToggle && widget.label == '选择外套',
                  )
                  .hitTestable(),
            )
            .selected,
        true,
      );
      await tester.tap(find.text('确定').last);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BatchImportScreen)),
      );
      expect(
        (await container.read(
          wardrobeTagsProvider.future,
        )).any((t) => t.name == '外套'),
        false,
      );
      final tags = await container.read(
        draftCategoriesProvider('batch').future,
      );
      final parent = tags.singleWhere((tag) => tag.name == '外套');
      final child = tags.singleWhere((tag) => tag.name == '风衣');
      expect(parent.parentId, isNull);
      expect(child.parentId, parent.id);
      expect(
        (await container.read(batchImportProvider.future)).single.item.tagIds,
        containsAll([parent.id, child.id]),
      );
      await tester.tap(find.text('颜色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新增颜色'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '雾霾蓝');
      await tester.tap(find.text('确定').last);
      await tester.pumpAndSettle();
      expect(db.states['batch_colors']!['colors'], ['雾霾蓝']);
      expect(
        (await container.read(batchImportProvider.future)).single.item.color,
        '雾霾蓝',
      );
      await tester.tap(find.text('雾霾蓝'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ActionChip, '雾霾蓝'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'batch selection edits fields only, naming and submission preserve drafts and sync identity',
    (tester) async {
      final db = DraftDatabase('a');
      final items = ImportedItems();
      final now = DateTime(2026);
      db.states[BatchImportController.journalKey] = {
        'drafts': [
          for (var i = 0; i < 2; i++)
            BatchDraft(
              item: WardrobeItem(
                id: 'item$i',
                name: '',
                createdAt: now,
                updatedAt: now,
              ),
              mutationId: 'op$i',
            ).toMap(),
        ],
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeTagsProvider.overrideWith(DraftTags.new),
            wardrobeItemsProvider.overrideWith(() => items),
            authSessionProvider.overrideWith(BatchAccount.new),
          ],
          child: const MaterialApp(home: BatchImportScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('待录入 2 件'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '录入 2 件'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField).first, '蓝衬衫');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, '白衬衫');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SelectionToggle).first);
      await tester.pumpAndSettle();
      expect(find.text('移除背景'), findsNothing);
      await tester.tap(find.text('图片处理'));
      await tester.pumpAndSettle();
      expect(find.text('移除背景'), findsOneWidget);
      expect(find.text('图片编辑'), findsOneWidget);
      await tester.tap(find.text('批量编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '颜色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('蓝色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用到 2 件'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BatchImportScreen)),
      );
      final rows = await container.read(batchImportProvider.future);
      expect(rows.map((row) => row.item.name), ['蓝衬衫', '白衬衫']);
      expect(rows.map((row) => row.item.color), everyElement('蓝色'));
      expect(find.byTooltip('关闭提示'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭提示'), findsNothing);
      await tester.tap(find.text('批量编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('名称'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '通勤衬衫');
      await tester.tap(find.text('确定').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用到 2 件'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        '通勤衬衫',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).last)
            .controller!
            .text,
        '通勤衬衫',
      );
      await tester.pump(const Duration(seconds: 4));
      expect(find.byTooltip('关闭提示'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('关闭提示'), findsNothing);

      await tester.tap(find.text('录入 2 件'));
      await tester.pumpAndSettle();
      expect(items.mutations, {'op0': 'item0', 'op1': 'item1'});
      expect(find.text('本次录入完成'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'batch list and fixed actions fit narrow screens and larger type',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = DraftDatabase('a');
      final now = DateTime(2026);
      db.states[BatchImportController.journalKey] = {
        'drafts': [
          BatchDraft(
            item: WardrobeItem(
              id: 'item',
              name: '一件非常长名称的蓝色长袖通勤衬衫',
              color: '浅雾霾蓝色',
              createdAt: now,
              updatedAt: now,
            ),
            mutationId: 'op',
          ).toMap(),
        ],
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            imageStoreProvider.overrideWithValue(DraftImages()),
            wardrobeTagsProvider.overrideWith(DraftTags.new),
            wardrobeItemsProvider.overrideWith(ImportedItems.new),
            authSessionProvider.overrideWith(BatchAccount.new),
          ],
          child: const MaterialApp(home: BatchImportScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('录入 1 件'), findsOneWidget);
      await tester.tap(find.byType(SelectionToggle).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量编辑'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(ListTile, '颜色'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('蓝色'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('应用到 1 件'));
      await tester.tap(find.text('应用到 1 件'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
