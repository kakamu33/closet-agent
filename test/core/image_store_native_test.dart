import 'dart:io';
import 'package:diexu/features/wardrobe/data/image_store_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    root = await Directory.systemTemp.createTemp('closet-image-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => root.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  test(
    'new photos use relative paths and survive a moved Documents root',
    () async {
      const store = ImageStore();
      final bytes = Uint8List.fromList([1, 2, 3]);
      final reference = await store.persistBytes(bytes);
      expect(p.isAbsolute(reference), false);
      expect(await store.readBytes(reference), bytes);
      final oldRoot = root;
      root = await Directory.systemTemp.createTemp('closet-image-moved-');
      await Directory(p.join(root.path, 'wardrobe_images')).create();
      await File(
        p.join(oldRoot.path, reference),
      ).copy(p.join(root.path, reference));
      await oldRoot.delete(recursive: true);
      expect(await store.readBytes(reference), bytes);
      expect(await store.readBytes(p.join(oldRoot.path, reference)), bytes);
      await store.delete(p.join(oldRoot.path, reference));
      expect(await File(p.join(root.path, reference)).exists(), false);
    },
  );
  test(
    'missing original produces actionable error and keeps other files',
    () async {
      const store = ImageStore();
      final kept = await store.persistBytes(Uint8List.fromList([4]));
      await expectLater(
        store.readBytes('/old/Documents/wardrobe_images/missing.jpg'),
        throwsA(isA<MissingLocalImageException>()),
      );
      expect(await store.readBytes(kept), [4]);
      await store.delete('storage://private/user/key');
      expect(await store.readBytes(kept), [4]);
    },
  );
}
