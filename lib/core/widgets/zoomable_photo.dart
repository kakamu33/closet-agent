import 'package:flutter/material.dart';

import 'detail_photo_gallery.dart';

/// Opens a full-size, pinch-to-zoom preview without changing selection.
class ZoomablePhoto extends StatelessWidget {
  const ZoomablePhoto({
    super.key,
    required this.label,
    required this.child,
    this.path,
    this.preview,
    this.showIcon = true,
  }) : assert(path != null || preview != null);

  final String label;
  final Widget child;
  final String? path;
  final Widget? preview;
  final bool showIcon;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      if (showIcon)
        const Positioned(
          right: 6,
          bottom: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black87,
              shape: BoxShape.circle,
            ),
            child: Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.zoom_in, color: Colors.white, size: 18),
            ),
          ),
        ),
      Positioned.fill(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              if (path case final photoPath?) {
                showClothingPhotoViewer(context, paths: [photoPath]);
                return;
              }
              showZoomablePreview(context, label: label, preview: preview!);
            },
            child: Semantics(label: '放大$label'),
          ),
        ),
      ),
    ],
  );
}

Future<void> showZoomablePreview(
  BuildContext context, {
  required String label,
  required Widget preview,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => Scaffold(
      appBar: AppBar(title: Text(label)),
      body: SafeArea(
        child: InteractiveViewer(
          maxScale: 4,
          child: SizedBox.expand(child: preview),
        ),
      ),
    ),
  ),
);
