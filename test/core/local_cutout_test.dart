import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:diexu/core/media/apple_subject_cutout.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/wardrobe/data/background_removal_service.dart';
import 'package:diexu/features/wardrobe/data/image_store.dart';

class CutoutFiles extends ImageStore {
  final data = Uint8List.fromList([255, 216, 255, 224, 0, 0]);
  final saved = <Uint8List>[];
  @override
  Future<Uint8List> readBytes(String path) async => data;
  @override
  Future<String> persistBytes(Uint8List bytes) async {
    saved.add(bytes);
    return 'result.png';
  }
}

class FakeAppleCutout extends AppleSubjectCutout {
  FakeAppleCutout({this.fail = false});
  final bool fail;
  var calls = 0;
  @override
  Future<Uint8List> remove(Uint8List bytes) async {
    calls++;
    if (fail) throw PlatformException(code: 'local_failed', message: '主体不清晰');
    return Uint8List.fromList([1, 2, 3]);
  }
}

void main() {
  setUp(() => dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test'));
  test(
    'default cutout stays local; failed local never silently calls cloud',
    () async {
      final local = FakeAppleCutout();
      final files = CutoutFiles();
      var network = 0;
      final client = CloudBaseClient(
        httpClient: MockClient((_) async {
          network++;
          return http.Response('{}', 500);
        }),
      );
      final service = BackgroundRemovalService(
        client: client,
        token: () async => 'token',
        userId: () async => 'owner',
        localCutout: local,
        imageStore: files,
      );
      expect(
        await service.removeBackground(imagePath: 'photo.jpg'),
        'result.png',
      );
      expect(network, 0);
      expect(local.calls, 1);
      expect(files.saved, hasLength(1));
      final failed = BackgroundRemovalService(
        client: client,
        token: () async => 'token',
        userId: () async => 'owner',
        localCutout: FakeAppleCutout(fail: true),
        imageStore: files,
      );
      await expectLater(
        failed.removeBackground(imagePath: 'photo.jpg'),
        throwsA(isA<BackgroundRemovalException>()),
      );
      expect(network, 0);
      client.close();
    },
  );
  test('Poof is contacted only with explicit cloud selection', () async {
    final local = FakeAppleCutout();
    final files = CutoutFiles();
    var network = 0;
    final client = CloudBaseClient(
      httpClient: MockClient((request) async {
        network++;
        expect(request.url.path, endsWith('/functions/removeBackground'));
        return http.Response(
          jsonEncode({
            'image': base64Encode([1, 2, 3]),
          }),
          200,
        );
      }),
    );
    final service = BackgroundRemovalService(
      client: client,
      token: () async => 'token',
      userId: () async => 'owner',
      localCutout: local,
      imageStore: files,
    );
    expect(
      await service.removeBackground(imagePath: 'photo.jpg', cloud: true),
      'result.png',
    );
    expect(local.calls, 0);
    expect(network, 1);
    client.close();
  });
}
