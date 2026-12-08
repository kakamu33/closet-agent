import 'package:diexu/core/widgets/detail_photo_gallery.dart';
import 'package:diexu/core/widgets/item_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/media/photo_editor.dart';

Future<ui.Image> sample() async {
  final r = ui.PictureRecorder();
  final c = Canvas(r);
  c.drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint()..color = Colors.red);
  c.drawRect(const Rect.fromLTWH(1, 0, 1, 1), Paint()..color = Colors.green);
  final pic = r.endRecording();
  final image = await pic.toImage(2, 2);
  pic.dispose();
  return image;
}

Future<List<int>> pixels(ui.Image image) async => (await image.toByteData(
  format: ui.ImageByteFormat.rawRgba,
))!.buffer.asUint8List().toList();
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('gallery overlay opens tools without blocking photo viewer', (
    tester,
  ) async {
    final bytes = await tester.runAsync(() async {
      final image = await sample();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          imageBytesProvider.overrideWith((ref, path) async => bytes!),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                DetailPhotoGallery(
                  paths: const ['photo'],
                  onEdit: (_) {},
                  onRemoveBackground: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('点击放大'), findsNothing);
    expect(find.text('编辑图片'), findsNothing);
    final imageBottom = tester.getBottomLeft(find.byType(ItemImage)).dy;
    expect(
      tester.getBottomLeft(find.byTooltip('图片处理')).dy,
      lessThanOrEqualTo(imageBottom),
    );
    await tester.tap(find.byTooltip('图片处理'));
    await tester.pumpAndSettle();
    expect(find.text('旋转与裁剪'), findsOneWidget);
    expect(find.text('移除背景'), findsOneWidget);
    await tester.tap(find.text('旋转与裁剪'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ItemImage));
    await tester.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('photo editor tools fit a narrow screen with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final bytes = await tester.runAsync(() async {
      final image = await sample();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    await tester.pumpWidget(MaterialApp(home: PhotoEditor(bytes: bytes!)));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.text('水平翻转'), findsOneWidget);
    expect(find.text('垂直翻转'), findsOneWidget);
    expect(find.text('3:4'), findsOneWidget);
    await tester.tap(find.text('1:1'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'rotation, flips and normalized crop modify real pixels and retain alpha',
    () async {
      final original = await sample();
      final originalPixels = await pixels(original);
      final flipped = await transformPhoto(original, flipX: true);
      expect(
        (await pixels(flipped)).sublist(0, 4),
        originalPixels.sublist(4, 8),
      );
      final vertical = await transformPhoto(original, flipY: true);
      expect((await pixels(vertical)).sublist(0, 4), [0, 0, 0, 0]);
      final rotated = await transformPhoto(original, turns: 1);
      expect(
        (await pixels(rotated)).sublist(4, 8),
        originalPixels.sublist(0, 4),
      );
      final crop = await transformPhoto(
        original,
        crop: const Rect.fromLTWH(.5, 0, .5, 1),
      );
      expect(crop.width, 1);
      expect(crop.height, 2);
      expect((await pixels(crop)).sublist(0, 4), originalPixels.sublist(4, 8));
      expect((await pixels(crop)).last, 0);
      for (final image in [original, flipped, vertical, rotated, crop]) {
        image.dispose();
      }
    },
  );
}
