import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

Future<void> exportPhoto(Uint8List bytes) async {
  if (Platform.isIOS) {
    await const MethodChannel(
      'diexu/photo_tasks',
    ).invokeMethod<void>('savePhoto', bytes);
    return;
  }
  final directory = await getDownloadsDirectory();
  if (directory == null) throw StateError('当前设备暂不支持保存到下载目录');
  await File(
    '${directory.path}/fanfan-photo-${DateTime.now().millisecondsSinceEpoch}.png',
  ).writeAsBytes(bytes);
}
