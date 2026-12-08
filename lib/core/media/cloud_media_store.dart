import 'image_thumbnail.dart';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:mime/mime.dart';
import '../../features/wardrobe/data/image_store.dart';
import '../cloudbase/cloudbase_client.dart';
import '../cloudbase/cloudbase_config.dart';

/// Persistent references contain only bucket + object key, never expiring URLs.
class CloudMediaStore {
  CloudMediaStore({
    required this.client,
    required this.local,
    this.ownerId,
    this.thumbnailMaker = createImageThumbnail,
  });
  final CloudBaseClient client;
  final ImageStore local;
  final String? ownerId;
  final Future<Uint8List> Function(Uint8List) thumbnailMaker;

  Future<String> upload(
    String path,
    String userId,
    String accessToken, {
    Uint8List? preparedBytes,
  }) async {
    if (path.startsWith('storage://')) {
      if (Uri.parse(path).pathSegments.firstOrNull != userId) {
        throw const CloudBaseException('图片不属于当前账号');
      }
      if (preparedBytes == null) return path;
    }
    final bytes = preparedBytes ?? await local.readBytes(path);
    if (bytes.length > 20 * 1024 * 1024) {
      throw const CloudBaseException('图片不能超过 20MB');
    }
    final mime =
        lookupMimeType(path, headerBytes: bytes) ?? 'application/octet-stream';
    if (!mime.startsWith('image/')) throw const CloudBaseException('不支持的图片格式');
    final bucket = CloudBaseConfig.mediaBucket;
    if (bucket.isEmpty) throw const CloudBaseException('尚未配置图片云存储，照片已保留在本机');
    // Content-addressed paths make retry after a lost acknowledgement idempotent.
    final key = '$userId/${sha256.convert(bytes)}';
    final objectPath =
        '${Uri.encodeComponent(bucket)}/${key.split('/').map(Uri.encodeComponent).join('/')}';
    await client.uploadBytes(
      '/v1/storages/object/$objectPath',
      bytes,
      accessToken: accessToken,
      contentType: mime,
    );
    final reference = 'storage://$bucket/$key';
    try {
      await local.cache(reference, bytes);
    } catch (_) {
      /* Cache is optional. */
    }
    if (preparedBytes == null) {
      try {
        final thumb = await thumbnailMaker(bytes);
        final thumbRef = thumbnailReference(reference);
        final uri = Uri.parse(thumbRef);
        await client.uploadBytes(
          '/v1/storages/object/${Uri.encodeComponent(uri.host)}/${uri.pathSegments.map(Uri.encodeComponent).join('/')}',
          thumb,
          accessToken: accessToken,
          contentType: 'image/png',
        );
        await local.cache(thumbRef, thumb);
      } catch (_) {
        /* Thumbnail failure never blocks an original's synchronization. */
      }
    }
    return reference;
  }

  static String thumbnailReference(String path) {
    final uri = Uri.parse(path);
    final segments = uri.pathSegments;
    return 'storage://${uri.host}/${segments.first}/thumbnails/${segments.skip(1).join('/')}';
  }

  Future<Uint8List> readThumbnail(String path, String token) async {
    if (!path.startsWith('storage://')) return read(path, token);
    if (Uri.parse(path).pathSegments.firstOrNull != ownerId) {
      throw const CloudBaseException('图片不属于当前账号');
    }
    final thumb = thumbnailReference(path);
    final cached = await local.readCached(thumb);
    if (cached != null) return cached;
    final original = await local.readCached(path);
    if (original != null) {
      try {
        final bytes = await thumbnailMaker(original);
        await local.cache(thumb, bytes);
        return bytes;
      } catch (_) {
        return original;
      }
    }
    if (token.isEmpty) throw const CloudBaseException('缩略图尚未缓存');
    try {
      return await read(thumb, token);
    } on CloudBaseException {
      return read(path, token);
    }
  }

  Future<Uint8List> read(String path, String accessToken) async {
    if (!path.startsWith('storage://')) return local.readBytes(path);
    if (Uri.parse(path).pathSegments.firstOrNull != ownerId) {
      throw const CloudBaseException('图片不属于当前账号');
    }
    final cached = await local.readCached(path);
    if (cached != null) return cached;
    if (accessToken.isEmpty) throw const CloudBaseException('当前图片尚未缓存，请联网后重试');
    final uri = Uri.parse(path);
    final objectPath =
        '${Uri.encodeComponent(uri.host)}/${uri.pathSegments.map(Uri.encodeComponent).join('/')}';
    final response = await client.requestObject(
      'POST',
      '/v1/storages/object/sign/$objectPath',
      accessToken: accessToken,
      body: {'expiresIn': 300},
    );
    final signed = response['signedURL'];
    if (signed is! String || signed.isEmpty) {
      throw const CloudBaseException('无法获取图片链接');
    }
    final url = signed.startsWith('https://')
        ? Uri.parse(signed)
        : Uri.parse(CloudBaseConfig.baseUrl).resolve(
            signed.startsWith('/object/') ? '/v1/storages$signed' : signed,
          );
    final bytes = await client.downloadBytes(url);
    try {
      await local.cache(path, bytes);
    } catch (_) {
      /* Cache is optional. */
    }
    return bytes;
  }
}
