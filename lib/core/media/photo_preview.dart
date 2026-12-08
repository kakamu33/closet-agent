import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/item_image.dart';
import 'photo_export.dart';

Future<void> showPhotoPreview(
  BuildContext context, {
  required String path,
  required String title,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _PhotoPreview(path: path, title: title),
  ),
);

class _PhotoPreview extends ConsumerStatefulWidget {
  const _PhotoPreview({required this.path, required this.title});
  final String path, title;
  @override
  ConsumerState<_PhotoPreview> createState() => _PhotoPreviewState();
}

class _PhotoPreviewState extends ConsumerState<_PhotoPreview> {
  bool saving = false;
  Future<void> save() async {
    setState(() => saving = true);
    try {
      final bytes = await ref.read(imageBytesProvider(widget.path).future);
      await exportPhoto(bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('图片已保存到本地'),
            duration: Duration(seconds: 3),
            showCloseIcon: true,
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('保存失败：$error'),
            duration: const Duration(seconds: 5),
            showCloseIcon: true,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF171717),
    appBar: AppBar(
      backgroundColor: const Color(0xFF171717),
      foregroundColor: Colors.white,
      title: Text(widget.title),
      actions: [
        TextButton.icon(
          onPressed: saving ? null : save,
          icon: const Icon(Icons.download_outlined),
          label: Text(saving ? '保存中' : '保存到本地'),
          style: TextButton.styleFrom(foregroundColor: Colors.white),
        ),
      ],
    ),
    body: Center(
      child: InteractiveViewer(
        minScale: .5,
        maxScale: 5,
        child: ItemImage(
          path: widget.path,
          original: true,
          width: double.infinity,
          height: double.infinity,
          radius: 0,
          fit: BoxFit.contain,
          backgroundColor: Colors.transparent,
        ),
      ),
    ),
  );
}
