import 'package:diexu/core/theme/app_theme.dart';
import 'package:diexu/core/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                AppNotice(
                  message: '识别完成',
                  action: SnackBarAction(label: '查看', onPressed: () {}),
                ),
              ),
              child: const Text('提示'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('提示'));
    await tester.pumpAndSettle();
  }

  testWidgets('notice with action expires after five seconds', (tester) async {
    await show(tester);
    expect(find.text('识别完成'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('识别完成'), findsNothing);
  });

  testWidgets('notice can be closed without taking its action', (tester) async {
    await show(tester);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('识别完成'), findsNothing);
  });
}
