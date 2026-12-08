import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/settings/domain/user_profile.dart';
import 'package:diexu/features/settings/presentation/styling_preferences_screen.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_facts.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';

class PreferencesProfile extends UserProfileController {
  @override
  Future<UserProfile> build() async => UserProfile.defaults;
  @override
  Future<void> save(UserProfile value) async {
    state = AsyncData(value);
  }
}

void main() {
  testWidgets(
    'preferences save from a narrow screen; unsaved changes require confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final profile = PreferencesProfile();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userProfileProvider.overrideWith(() => profile)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const StylingPreferencesScreen(),
                    ),
                  ),
                  child: const Text('偏好'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('偏好'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('简约'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect((await profile.future).stylingPreferences['styles'], ['简约']);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'visual fields live behind one editable entry rather than chip clutter',
    (tester) async {
      final now = DateTime(2026);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecognitionFacts(
              item: WardrobeItem(
                id: 'a',
                name: '裙子',
                createdAt: now,
                updatedAt: now,
              ),
              onChange: (_, _) {},
            ),
          ),
        ),
      );
      expect(find.text('更多属性'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);
      await tester.tap(find.text('更多属性'));
      await tester.pumpAndSettle();
      expect(find.text('衣物属性'), findsOneWidget);
      expect(find.text('未填写'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
