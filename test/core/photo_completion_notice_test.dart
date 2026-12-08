import 'package:diexu/core/media/batch_photo_sheet.dart';
import 'package:diexu/core/media/photo_task_controller.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/widgets/swipe_delete_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'batch_import_test.dart' show DraftDatabase;

void main() {
  for (final manual in [false, true]) {
    testWidgets(
      'completion notice dismisses ${manual ? 'manually' : 'after five seconds'} without deleting task',
      (tester) async {
        final db = DraftDatabase('a');
        db.states[PhotoTasks.journalKey] = {
          'status': 'done',
          'entries': <Map<String, Object?>>[
            {'id': 'a', 'status': 'done'},
          ],
        };
        final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: PhotoTaskBanner())),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('图片处理'), findsOneWidget);
        if (manual) {
          await tester.tap(find.byTooltip('关闭处理完成提示'));
        } else {
          await tester.pump(const Duration(seconds: 5));
        }
        await tester.pumpAndSettle();
        expect(find.textContaining('图片处理'), findsNothing);
        final task = await container.read(photoTasksProvider(db).future);
        expect(task['notice_dismissed'], true);
        expect((task['entries'] as List).length, 1);
      },
    );
  }
  testWidgets('swipe reveals delete but requires an explicit tap', (
    tester,
  ) async {
    var removed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeDeleteRow(
            enabled: true,
            onDelete: () => removed++,
            child: const SizedBox(
              height: 120,
              width: double.infinity,
              child: Text('草稿'),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.text('草稿'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(removed, 0);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    expect(removed, 1);
  });
}
