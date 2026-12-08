import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS grants continued execution on supported systems; expiration pauses safely.
class PhotoTaskRuntime {
  static const channel = MethodChannel('diexu/photo_tasks');
  Future<String> begin(void Function() pause, int total) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return 'foreground';
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'expired') pause();
    });
    try {
      return await channel.invokeMethod<String>('begin', {'total': total}) ??
          'limited';
    } on PlatformException {
      return 'limited';
    } on MissingPluginException {
      return 'limited';
    }
  }

  Future<void> progress(int done, int total) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await channel.invokeMethod<void>('progress', {
        'done': done,
        'total': total,
      });
    } catch (_) {}
  }

  Future<void> end() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await channel.invokeMethod<void>('end');
    } catch (_) {}
  }
}
