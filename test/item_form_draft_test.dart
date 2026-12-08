import 'package:diexu/core/providers.dart';
import 'package:diexu/core/widgets/app_field.dart';
import 'package:diexu/features/wardrobe/batch/draft_categories.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/presentation/item_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'core/batch_import_test.dart';
import 'core/draft_categories_test.dart' show SavedTags;
import 'batch_import_screen_test.dart' show BatchAccount;

class SavedItems extends ImportedItems {
  @override
  Future<void> saveEdited(WardrobeItem base, WardrobeItem draft) => save(draft);
  @override
  Future<void> save(WardrobeItem item) async {
    importedValues.add(item);
    state = AsyncData([item]);
  }
}

void main() {
  testWidgets('single form accepts examples and only shows focused presets', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(DraftDatabase('a')),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(SavedTags.new),
          wardrobeItemsProvider.overrideWith(SavedItems.new),
          authSessionProvider.overrideWith(BatchAccount.new),
        ],
        child: const MaterialApp(home: ItemFormScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = find.byType(Scrollable).first;
    final name = find.byKey(const ValueKey('item-name-input'));
    await tester.scrollUntilVisible(name, 140, scrollable: scrollable);
    await tester.tap(name);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('天蓝色短袖衬衫'), findsOneWidget);
    await tester.enterText(name, '我自己的名字');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('我自己的名字'), findsOneWidget);

    final label = find.text('材质（选填）');
    await tester.scrollUntilVisible(label, 160, scrollable: scrollable);
    final materialField = find.descendant(
      of: find.ancestor(of: label, matching: find.byType(AppField)),
      matching: find.byType(TextFormField),
    );
    expect(find.text('常用材质'), findsNothing);
    await tester.ensureVisible(materialField);
    await tester.pumpAndSettle();
    await tester.tap(materialField);
    await tester.pumpAndSettle();
    expect(find.text('常用材质'), findsOneWidget);
    for (final option in ['棉', '亚麻']) {
      final chip = find.widgetWithText(ChoiceChip, option);
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    expect(find.text('棉、亚麻'), findsOneWidget);

    final brandLabel = find.text('品牌（选填）');
    await tester.scrollUntilVisible(brandLabel, 130, scrollable: scrollable);
    final brandField = find.descendant(
      of: find.ancestor(of: brandLabel, matching: find.byType(AppField)),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(brandField);
    await tester.pumpAndSettle();
    await tester.tap(brandField);
    await tester.pumpAndSettle();
    expect(find.text('常用材质'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('优衣库'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'single form retains name and draft classification across leaving and publishes on save',
    (tester) async {
      final db = DraftDatabase('a');
      final items = SavedItems();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(DraftImages()),
          wardrobeTagsProvider.overrideWith(SavedTags.new),
          wardrobeItemsProvider.overrideWith(() => items),
          authSessionProvider.overrideWith(BatchAccount.new),
        ],
      );
      addTearDown(container.dispose);
      Widget app() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const ItemFormScreen(),
                  ),
                ),
                child: const Text('打开录入'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app());
      await tester.tap(find.text('打开录入'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '银项链');
      await tester.ensureVisible(find.text('选择或新增分类'));
      await tester.tap(find.text('选择或新增分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('一级分类'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('category-name-input')),
        '项链',
      );
      await tester.pump();
      await tester.tap(find.text('创建并选中'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定').last);
      await tester.pumpAndSettle();
      expect(
        (await container.read(
          wardrobeTagsProvider.future,
        )).any((t) => t.name == '项链'),
        false,
      );
      final draft = (await container.read(
        draftCategoriesProvider('single').future,
      )).single;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开录入'));
      await tester.pumpAndSettle();
      expect(find.text('银项链'), findsOneWidget);
      expect(db.states['item_form/single']!['tags'], contains(draft.id));
      await tester.scrollUntilVisible(
        find.text('保存单品'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('保存单品'));
      await tester.pumpAndSettle();
      expect(items.importedValues.single.tagIds, contains(draft.id));
      expect(
        (await container.read(
          wardrobeTagsProvider.future,
        )).any((t) => t.name == '项链'),
        true,
      );
      expect(db.states['item_form/single'], isEmpty);
      expect(
        await container.read(draftCategoriesProvider('single').future),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
