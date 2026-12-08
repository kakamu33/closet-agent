import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AppleSubjectCutout {
  const AppleSubjectCutout();
  Future<Uint8List> remove(Uint8List bytes) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      throw PlatformException(
        code: 'local_unavailable',
        message: '此设备不支持苹果本地抠图，可选择云端处理',
      );
    }
    final result = await const MethodChannel(
      'diexu/photo_tasks',
    ).invokeMethod<Uint8List>('cutout', bytes);
    if (result == null || result.isEmpty) {
      throw PlatformException(
        code: 'local_failed',
        message: '未找到清晰的衣物主体，可裁剪后重试或选择云端处理',
      );
    }
    return result;
  }
}
