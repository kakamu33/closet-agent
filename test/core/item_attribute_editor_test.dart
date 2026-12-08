import '../ui_repair_layout_test.dart' show capture;
import 'package:diexu/core/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/presentation/item_attribute_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final item = WardrobeItem.fromMap({
    'id': 'test',
    'name': '衬衫',
    'created_at': 1,
    'updated_at': 1,
    'currency': 'CNY',
    'price': 10.0,
  });
  testWidgets('attribute sheets fit keyboard and narrow screens', (
    tester,
  ) async {
    for (final name in ['SourceHanSansCN', 'PingFang SC']) {
      await (FontLoader(name)..addFont(
            rootBundle.load('assets/fonts/SourceHanSansCN-Normal.otf'),
          ))
          .load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    for (final width in [390.0, 320.0]) {
      tester.view.physicalSize = Size(width, 844);
      tester.platformDispatcher.textScaleFactorTestValue = width == 320
          ? 1.4
          : 1;
      for (final field in itemAttributeLabels.keys) {
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => editItemAttribute(context, item, field),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        if (width == 390) await capture(tester, key, 'attribute-$field');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('保存'));
        expect(tester.takeException(), isNull, reason: '$width $field');
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
      }
    }
  });
  for (final pair in [('size', 'M'), ('material', '棉')]) {
    testWidgets('${pair.$1} presets support the field selection mode', (
      tester,
    ) async {
      Object? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await editItemAttribute(context, item, pair.$1);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      if (pair.$1 == 'size') {
        expect(find.text('服装尺码'), findsOneWidget);
        expect(find.text('鞋码（欧码）'), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), '自定义');
      await tester.tap(find.widgetWithText(ChoiceChip, pair.$2));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        pair.$1 == 'material' ? '自定义、棉' : pair.$2,
      );
      if (pair.$1 == 'material') {
        await tester.tap(find.widgetWithText(ChoiceChip, '羊毛'));
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '自定义、棉、羊毛',
        );
        await tester.tap(find.widgetWithText(ChoiceChip, '羊毛'));
        await tester.pump();
      }
      expect(find.widgetWithText(OutlinedButton, '清空'), findsOneWidget);
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved, pair.$1 == 'material' ? '自定义、棉' : pair.$2);
    });
  }
  testWidgets('price editor returns selected currency and amount together', (
    tester,
  ) async {
    Object? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await editItemAttribute(context, item, 'price');
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('美元 USD').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '39.5');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved, {'amount': '39.5', 'currency': 'USD'});
  });
}
