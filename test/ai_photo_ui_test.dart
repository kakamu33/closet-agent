import 'package:diexu/features/assistant/application/conversation_controller.dart';
import 'dart:convert';
import 'package:diexu/core/widgets/text_entry_dialog.dart';
import 'package:diexu/core/media/ai_photo_sheet.dart';
import 'package:diexu/core/media/ai_photo_tasks.dart';
import 'package:diexu/core/widgets/item_image.dart';
import 'package:diexu/core/theme/app_theme.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/assistant/presentation/assistant_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'assistant_screen_test.dart'
    as fixtures
    show SignedIn, Items, Tags, MemoryConversations, EmptyOutfits;
import 'core/batch_import_test.dart' show DraftDatabase;
import 'ui_repair_layout_test.dart' show capture;

class RunningPhotoTasks extends AiPhotoTasks {
  RunningPhotoTasks(super.database);
  @override
  Future<List<Map<String, Object?>>> build() async => [
    {
      'id': 'run',
      'scope': 'batch',
      'target': 'a',
      'name': '浅黄色防晒衣',
      'prompt': '校正偏色并保留纹理',
      'source': 'a',
      'status': 'running',
    },
  ];
}

void main() {
  testWidgets('running task has only one aligned source thumbnail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = DraftDatabase('a');
    final key = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiPhotoTasksProvider(db).overrideWith(() => RunningPhotoTasks(db)),
          imageBytesProvider.overrideWith(
            (ref, path) async => base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => RepaintBoundary(key: key, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAiPhotoSheet(context, scope: 'batch'),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ItemImage), findsOneWidget);
    expect(find.text('正在修正照片，完成后可预览对比'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, key, 'ai-photo-running');
  });

  setUpAll(() async {
    for (final pair in [
      ('PingFang SC', 'assets/fonts/SourceHanSansCN-Normal.otf'),
      ('SourceHanSansCN', 'assets/fonts/SourceHanSansCN-Normal.otf'),
      ('LXGWWenKai', 'assets/fonts/LXGWWenKai-Regular.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(pair.$1)..addFont(rootBundle.load(pair.$2))).load();
    }
  });
  testWidgets(
    'assistant starts with compact adjacent actions and revised heading',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(
              fixtures.MemoryConversations.new,
            ),
            outfitsProvider.overrideWith(fixtures.EmptyOutfits.new),
            authSessionProvider.overrideWith(fixtures.SignedIn.new),
            wardrobeItemsProvider.overrideWith(fixtures.Items.new),
            wardrobeTagsProvider.overrideWith(fixtures.Tags.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) =>
                RepaintBoundary(key: key, child: child!),
            home: RepaintBoundary(child: const AssistantScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('今天想穿什么？'), findsOneWidget);
      expect(find.text('穿搭偏好'), findsNothing);
      expect(find.byTooltip('会话与偏好'), findsOneWidget);
      expect(find.byType(PopupMenuButton<int>), findsNothing);
      expect(find.text('自动'), findsOneWidget);
      expect(find.text('3 套'), findsOneWidget);
      final history = tester.getRect(find.byTooltip('会话与偏好'));
      final newChat = tester.getRect(find.widgetWithText(TextButton, '新对话'));
      expect(newChat.left - history.right, lessThan(8));
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'assistant-home');
    },
  );
  testWidgets('empty prompt return fills suggestion without submitting', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTextEntryDialog(
              context,
              title: '修图要求',
              suggestion: '校正蓝色并保留纹理',
              minLines: 3,
              maxLines: 6,
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '\n');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '校正蓝色并保留纹理',
    );
    expect(find.byType(AlertDialog), findsOneWidget);
  });
  for (final factor in [1.0, 1.6]) {
    testWidgets('AI preview actions fit a narrow screen at scale $factor', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = factor;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = DraftDatabase('a');
      db.states[AiPhotoTasks.journalKey] = {
        'rows': [
          {
            'id': 't',
            'scope': factor == 1 ? 'item/a' : 'batch',
            'target': 'a',
            'name': '天蓝色短裙',
            'prompt': '改回天蓝色，保留纹理',
            'source': 'a',
            'output': 'b',
            'status': 'ready',
          },
        ],
      };
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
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
            home: RepaintBoundary(
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAiPhotoSheet(
                      context,
                      scope: factor == 1 ? 'item/a' : 'batch',
                    ),
                    child: const Text('任务'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('任务'));
      await tester.pumpAndSettle();
      expect(find.text('原图'), findsOneWidget);
      expect(find.text('修图结果'), findsOneWidget);
      expect(find.text('采用结果'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'ai-photo-preview-$factor');
      expect(find.text('请回到对应单品录入页确认使用'), findsNothing);
      await tester.tap(find.byType(ItemImage).last);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('保存到本地'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
