import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/theme/app_theme.dart';
import 'package:diexu/core/widgets/item_image.dart';
import 'package:diexu/features/wardrobe/batch/batch_draft.dart';
import 'package:diexu/features/wardrobe/batch/batch_draft_row.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/assistant/domain/assistant_turn.dart';
import 'package:diexu/features/assistant/presentation/proposal_actions.dart';

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['CAPTURE_UI_REPAIR'] != '1') return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final directory = Directory('.dart_tool/ui_repair')
      ..createSync(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    final font = FontLoader('PingFang SC')
      ..addFont(rootBundle.load('assets/fonts/SourceHanSansCN-Normal.otf'));
    await font.load();
    await (FontLoader('SourceHanSansCN')
          ..addFont(rootBundle.load('assets/fonts/SourceHanSansCN-Normal.otf')))
        .load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  testWidgets(
    'batch row uses a separate aligned footer and supports long names',
    (tester) async {
      tester.view.physicalSize = const Size(390, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      final now = DateTime(2026);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            imageBytesProvider.overrideWith(
              (ref, path) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: RepaintBoundary(
              key: key,
              child: Scaffold(
                appBar: AppBar(
                  title: const Text(
                    '批量录入',
                    style: TextStyle(fontFamily: 'PingFang SC'),
                  ),
                ),
                body: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final name in ['白色毛衣毛领厚外套', '天蓝色网球短裙'])
                      BatchDraftRow(
                        draft: BatchDraft(
                          item: WardrobeItem(
                            id: name,
                            name: name,
                            color: name.startsWith('白') ? '白色' : '蓝色',
                            imagePaths: ['photo'],
                            createdAt: now,
                            updatedAt: now,
                          ),
                          mutationId: name,
                        ),
                        selected: false,
                        enabled: true,
                        category: name.startsWith('白') ? '上装 / 外套' : '下装 / 短裙',
                        recognition: const {'status': 'applied'},
                        onFact: (_, _) {},
                        onSelect: (_) {},
                        onName: (_) {},
                        onCategory: () {},
                        onColor: () {},
                        onRemove: () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final status = tester.getRect(find.text('AI 已补充').first);
      final attributes = tester.getRect(find.text('更多属性').first);
      expect((status.center.dy - attributes.center.dy).abs(), lessThan(2));
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'batch-rows');
    },
  );
  testWidgets(
    'proposal actions keep state separate; rejected reasons are not feedback buttons',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      var feedback = 0;
      Widget card(OutfitProposal p) => MaterialApp(
        theme: AppTheme.light,
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          '舒适通勤',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '白色上衣和深蓝色牛仔裤，配一件轻便外套。',
                          style: TextStyle(fontSize: 13, height: 1.6),
                        ),
                        ProposalActions(
                          proposal: p,
                          enabled: true,
                          saving: false,
                          saved: false,
                          onSave: () {},
                          onReject: () {},
                          onFeedback: (_) {
                            feedback++;
                          },
                          onAdjust: () {},
                          onReconsider: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      const p = OutfitProposal(
        id: 'a',
        title: '舒适通勤',
        reason: '',
        itemIds: ['a'],
      );
      await tester.pumpWidget(card(p));
      await tester.pumpAndSettle();
      final primary = tester.getRect(find.widgetWithText(FilledButton, '保存搭配'));
      expect(
        primary.center.dy,
        closeTo(tester.getRect(find.text('不采用')).center.dy, 1),
      );
      expect(
        tester.getRect(find.text('不采用')).center.dy,
        closeTo(tester.getRect(find.text('调整这套')).center.dy, 1),
      );
      await capture(tester, key, 'proposal-draft');
      await tester.pumpWidget(
        card(p.withStatus('rejected', feedback: '不适合这次场景')),
      );
      await tester.pumpAndSettle();
      expect(find.text('评价这套'), findsNothing);
      expect(find.text('修改评价'), findsNothing);
      expect(find.text('保存搭配'), findsNothing);
      expect(find.text('不适合这次场景'), findsNothing);
      expect(find.text('先不采用'), findsNothing);
      expect(
        tester.getRect(find.text('已不采用')).center.dy,
        closeTo(tester.getRect(find.text('调整这套')).center.dy, 1),
      );
      await tester.pump();
      expect(feedback, 0);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'proposal-rejected');
    },
  );
}
