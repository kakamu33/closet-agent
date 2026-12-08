import 'package:flutter/material.dart';
import 'item_image.dart';

Future<void> showClothingPhotoViewer(
  BuildContext context, {
  required List<String> paths,
  int initialPage = 0,
  VoidCallback? onRestore,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _PhotoViewer(
      paths: paths,
      initialPage: initialPage,
      onRestore: onRestore,
    ),
  ),
);

class DetailPhotoGallery extends StatefulWidget {
  const DetailPhotoGallery({
    super.key,
    required this.paths,
    this.processingPath,
    this.height,
    this.showCounter = false,
    this.onRemoveBackground,
    this.onEdit,
    this.onAiEdit,
    this.onRestore,
    this.restorablePaths = const {},
  });
  final double? height;
  final bool showCounter;
  final Set<String> restorablePaths;
  final ValueChanged<String>? onEdit;
  final ValueChanged<String>? onAiEdit;
  final ValueChanged<String>? onRestore;
  final List<String> paths;
  final String? processingPath;
  final ValueChanged<String>? onRemoveBackground;
  @override
  State<DetailPhotoGallery> createState() => _DetailPhotoGalleryState();
}

class _DetailPhotoGalleryState extends State<DetailPhotoGallery> {
  var _page = 0;
  @override
  void didUpdateWidget(covariant DetailPhotoGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paths.join('\n') != widget.paths.join('\n')) _page = 0;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.paths.isEmpty) return const SizedBox.shrink();
    final index = _page.clamp(0, widget.paths.length - 1);
    final path = widget.paths[index];
    final busy = widget.processingPath == path;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: widget.height ?? constraints.maxWidth.clamp(240.0, 420.0),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PageView.builder(
                    key: ValueKey(widget.paths.join('\n')),
                    itemCount: widget.paths.length,
                    onPageChanged: (value) => setState(() => _page = value),
                    itemBuilder: (context, page) => Semantics(
                      button: true,
                      label: '放大查看第 ${page + 1} 张照片',
                      child: GestureDetector(
                        onTap: busy
                            ? null
                            : () => showClothingPhotoViewer(
                                context,
                                paths: widget.paths,
                                initialPage: page,
                              ),
                        child: ItemImage(
                          path: widget.paths[page],
                          radius: 0,
                          fit: BoxFit.contain,
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  if (widget.showCounter && widget.paths.length > 1)
                    Positioned(
                      bottom: 10,
                      left: 10,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x99514C43),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${index + 1} / ${widget.paths.length}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.onAiEdit != null ||
                      widget.onEdit != null ||
                      widget.onRemoveBackground != null ||
                      widget.onRestore != null)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Material(
                        color: Colors.white.withValues(alpha: .88),
                        shape: const CircleBorder(
                          side: BorderSide(color: Color(0xFFE8E1D7)),
                        ),
                        child: IconButton(
                          tooltip: '图片处理',
                          onPressed: busy ? null : () => _openTools(path),
                          icon: const Icon(Icons.tune_rounded, size: 18),
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          padding: EdgeInsets.zero,
                          color: const Color(0xFF75624F),
                        ),
                      ),
                    ),
                  if (busy)
                    const ColoredBox(
                      color: Color(0x66000000),
                      child: Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openTools(String path) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFFFCFBF8),
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 12),
              child: Text(
                '图片处理',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
            for (final entry in [
              if (widget.onAiEdit != null)
                ('ai', 'AI 修图', Icons.auto_fix_high_outlined),
              if (widget.onEdit != null) ('edit', '旋转与裁剪', Icons.crop_rotate),
              if (widget.onRemoveBackground != null)
                ('cutout', '移除背景', Icons.layers_clear_outlined),
              if (widget.onRestore != null &&
                  widget.restorablePaths.contains(path))
                ('restore', '恢复原图', Icons.restore),
            ])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Icon(
                  entry.$3,
                  size: 21,
                  color: const Color(0xFF806044),
                ),
                title: Text(entry.$2, style: const TextStyle(fontSize: 14)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => Navigator.pop(sheet, entry.$1),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (!mounted || !widget.paths.contains(path)) return;
    switch (action) {
      case 'ai':
        widget.onAiEdit?.call(path);
      case 'edit':
        widget.onEdit?.call(path);
      case 'cutout':
        widget.onRemoveBackground?.call(path);
      case 'restore':
        widget.onRestore?.call(path);
    }
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    required this.paths,
    required this.initialPage,
    this.onRestore,
  });
  final VoidCallback? onRestore;
  final List<String> paths;
  final int initialPage;
  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _controller = PageController(initialPage: widget.initialPage);
  late int _page = widget.initialPage;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    appBar: AppBar(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      leading: IconButton(
        tooltip: '关闭图片',
        onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.close),
      ),
      actions: [
        if (widget.onRestore != null)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              widget.onRestore!();
            },
            child: const Text('恢复原图'),
          ),
      ],
      title: Text(
        '${_page + 1} / ${widget.paths.length}',
        style: const TextStyle(fontSize: 14),
      ),
    ),
    body: PageView.builder(
      controller: _controller,
      itemCount: widget.paths.length,
      onPageChanged: (page) => setState(() => _page = page),
      itemBuilder: (_, index) => InteractiveViewer(
        minScale: 1,
        maxScale: 4,
        child: SizedBox.expand(
          child: ItemImage(
            path: widget.paths[index],
            radius: 0,
            original: true,
            fit: BoxFit.contain,
            backgroundColor: Colors.white,
          ),
        ),
      ),
    ),
  );
}
