import '../widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// Shared source chooser for clothing photos, outfit covers and avatars.
Future<List<XFile>> pickPhotos(
  BuildContext context, {
  bool multiple = true,
  int imageQuality = 75,
  double maxWidth = 1280,
}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              title: const Center(child: Text('取消')),
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null || !context.mounted) return [];
  try {
    final picker = ImagePicker();
    if (source == ImageSource.gallery && multiple) {
      return await picker.pickMultiImage(
        imageQuality: imageQuality,
        maxWidth: maxWidth,
        requestFullMetadata: false,
      );
    }
    final photo = await picker.pickImage(
      source: source,
      imageQuality: imageQuality,
      maxWidth: maxWidth,
      requestFullMetadata: false,
    );
    return photo == null ? [] : [photo];
  } on PlatformException catch (error) {
    if (!context.mounted) return [];
    final message = switch (error.code) {
      'camera_access_denied' ||
      'camera_access_restricted' => '无法使用相机，请在系统设置中允许翻翻访问相机。',
      'photo_access_denied' ||
      'photo_access_restricted' => '无法读取相册，请在系统设置中允许翻翻访问照片。',
      _ => '无法打开相机或相册，请确认设备支持后重试。',
    };
    ScaffoldMessenger.of(context).showSnackBar(AppNotice(message: message));
    return [];
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(AppNotice(message: '照片读取失败，请重试。'));
    }
    return [];
  }
}
