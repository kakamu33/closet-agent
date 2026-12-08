import '../../../core/media/apple_subject_cutout.dart';
import 'package:flutter/services.dart';
import '../../../core/media/image_thumbnail.dart';
import 'dart:convert';
import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/media/cloud_media_store.dart';
import 'image_store.dart';

class BackgroundRemovalException implements Exception {
  const BackgroundRemovalException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The Poof credential exists only in the cloud function environment.
class BackgroundRemovalService {
  BackgroundRemovalService({
    required this.client,
    required this.token,
    required this.userId,
    this.localCutout = const AppleSubjectCutout(),
    this.imageStore = const ImageStore(),
  });
  final ImageStore imageStore;
  final AppleSubjectCutout localCutout;
  final CloudBaseClient client;
  final Future<String?> Function() token;
  final Future<String?> Function() userId;

  Future<String> removeBackground({
    required String imagePath,
    bool cloud = false,
  }) async {
    if (cloud) return _removeCloud(imagePath);
    final owner = await userId();
    try {
      final store = imageStore;
      final bytes = imagePath.startsWith('storage://')
          ? await CloudMediaStore(
              client: client,
              local: store,
              ownerId: owner,
            ).read(imagePath, await token() ?? '')
          : await store.readBytes(imagePath);
      final output = await localCutout.remove(bytes);
      if (await userId() != owner) {
        throw const BackgroundRemovalException('账号已切换，本次抠图已停止');
      }
      return store.persistBytes(output);
    } on PlatformException catch (error) {
      throw BackgroundRemovalException(error.message ?? '本地抠图失败，可选择云端处理');
    } on MissingPluginException {
      throw const BackgroundRemovalException('本地抠图需要重新安装新版 iOS App，也可选择云端处理');
    }
  }

  Future<String> _removeCloud(String imagePath) async {
    try {
      final owner = await userId();
      final accessToken = await token();
      if (owner == null || accessToken == null || accessToken.isEmpty) {
        throw const BackgroundRemovalException('请重新登录后抠图');
      }
      if (await userId() != owner) {
        throw const BackgroundRemovalException('账号已切换，本次抠图已停止');
      }
      final local = imageStore;
      final media = CloudMediaStore(
        client: client,
        local: local,
        ownerId: owner,
      );
      var bytes = await media.read(imagePath, accessToken);
      if (bytes.length > 4 * 1024 * 1024) {
        for (final edge in [2048, 1536, 1024]) {
          bytes = await resizeImageBytes(bytes, edge);
          if (bytes.length <= 4 * 1024 * 1024) break;
        }
      }
      if (bytes.length > 4 * 1024 * 1024) {
        throw const BackgroundRemovalException('抠图图片不能超过 4MB，请先压缩图片');
      }
      if (await userId() != owner) {
        throw const BackgroundRemovalException('账号已切换，本次抠图已停止');
      }
      final result = await client.requestObject(
        'POST',
        '/v1/functions/removeBackground',
        accessToken: accessToken,
        body: {'accessToken': accessToken, 'image': base64Encode(bytes)},
      );
      final output = result['image'];
      if (output is! String || output.isEmpty) {
        throw const BackgroundRemovalException('抠图服务返回了无效图片');
      }
      if (await userId() != owner) {
        throw const BackgroundRemovalException('账号已切换，本次抠图已停止');
      }
      return local.persistBytes(base64Decode(output));
    } on CloudBaseException catch (error) {
      if (error.message.contains('FUNCTIONS_NOT_FOUND') ||
          error.message.contains('FunctionName parameter could not be found')) {
        throw const BackgroundRemovalException(
          '未找到抠图云函数：请在 App 对应的云环境部署普通云函数 removeBackground（注意大小写）',
        );
      }
      throw BackgroundRemovalException(error.message);
    }
  }
}
