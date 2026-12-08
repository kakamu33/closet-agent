import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/core/media/cloud_media_store.dart';
import 'package:diexu/features/wardrobe/data/image_store.dart';

class MemoryImages extends ImageStore {
  final cacheEntries = <String, Uint8List>{};
  @override
  Future<Uint8List> readBytes(String path) async =>
      Uint8List.fromList([255, 216, 255, 224, 0, 0]);
  @override
  Future<void> cache(String reference, Uint8List bytes) async {
    cacheEntries[reference] = bytes;
  }

  @override
  Future<Uint8List?> readCached(String reference) async =>
      cacheEntries[reference];
}

void main() {
  test(
    'thumbnail upload preserves original and checks owner before cache',
    () async {
      dotenv.testLoad(
        fileInput:
            'CLOUDBASE_ENV_ID=test\nCLOUDBASE_MEDIA_BUCKET=closet-private',
      );
      final requests = <http.Request>[];
      final images = MemoryImages();
      final thumb = Uint8List.fromList([1, 2, 3]);
      final media = CloudMediaStore(
        client: CloudBaseClient(
          httpClient: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
        local: images,
        ownerId: 'alice',
        thumbnailMaker: (_) async => thumb,
      );
      final original = await media.upload('/local/photo.jpg', 'alice', 'token');
      expect(requests, hasLength(2));
      expect(
        images.cacheEntries[original],
        await images.readBytes('/local/photo.jpg'),
      );
      expect(await media.readThumbnail(original, ''), thumb);
      expect(requests, hasLength(2));
      final private = 'storage://closet-private/bob/file';
      images.cacheEntries[CloudMediaStore.thumbnailReference(private)] = thumb;
      await expectLater(
        media.readThumbnail(private, ''),
        throwsA(isA<CloudBaseException>()),
      );
    },
  );
  setUp(
    () => dotenv.testLoad(
      fileInput: 'CLOUDBASE_ENV_ID=test\nCLOUDBASE_MEDIA_BUCKET=closet-private',
    ),
  );
  test(
    'repeated uploads keep one stable reference and an offline cache',
    () async {
      final requests = <http.Request>[];
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      );
      final media = CloudMediaStore(
        client: client,
        local: MemoryImages(),
        ownerId: 'alice',
      );
      final first = await media.upload('/local/photo.jpg', 'alice', 'token');
      final second = await media.upload('/local/photo.jpg', 'alice', 'token');
      expect(first, second);
      expect(first, startsWith('storage://closet-private/alice/'));
      expect(requests.map((request) => request.url).toSet(), hasLength(1));
      expect(await media.read(first, ''), isNotEmpty);
      expect(requests, hasLength(2));
    },
  );
  test(
    'another account cannot read cached private media by guessing its reference',
    () async {
      final images = MemoryImages();
      images.cacheEntries['storage://closet-private/bob/file'] = Uint8List(2);
      final media = CloudMediaStore(
        client: CloudBaseClient(
          httpClient: MockClient(
            (_) async => throw StateError('must not request'),
          ),
        ),
        local: images,
        ownerId: 'alice',
      );
      await expectLater(
        media.read('storage://closet-private/bob/file', ''),
        throwsA(isA<CloudBaseException>()),
      );
    },
  );
}
