import 'package:flutter/material.dart';

/// A left swipe reveals a deliberate delete action, never deletes on swipe.
class SwipeDeleteRow extends StatefulWidget {
  const SwipeDeleteRow({
    super.key,
    required this.child,
    required this.enabled,
    required this.onDelete,
  });
  final Widget child;
  final bool enabled;
  final VoidCallback onDelete;
  @override
  State<SwipeDeleteRow> createState() => _SwipeDeleteRowState();
}

class _SwipeDeleteRowState extends State<SwipeDeleteRow> {
  double offset = 0;
  bool dragging = false;
  static const width = 76.0;
  @override
  void didUpdateWidget(covariant SwipeDeleteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) offset = 0;
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate: !widget.enabled
              ? null
              : (details) => setState(() {
                  dragging = true;
                  offset = (offset - details.delta.dx).clamp(0, width);
                }),
          onHorizontalDragEnd: !widget.enabled
              ? null
              : (_) => setState(() {
                  dragging = false;
                  offset = offset > width / 3 ? width : 0;
                }),
          onHorizontalDragCancel: () => setState(() {
            dragging = false;
            offset = 0;
          }),
          onTap: offset > 0 ? () => setState(() => offset = 0) : null,
          child: AnimatedContainer(
            duration: dragging
                ? Duration.zero
                : const Duration(milliseconds: 160),
            transform: Matrix4.translationValues(-offset, 0, 0),
            color: const Color(0xFFF7F5F1),
            child: IgnorePointer(ignoring: offset > 0, child: widget.child),
          ),
        ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: offset,
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: width,
              child: Material(
                color: const Color(0xFFCB514B),
                child: Semantics(
                  button: true,
                  label: '删除这件草稿',
                  child: InkWell(
                    onTap: widget.enabled && offset > 0
                        ? () {
                            setState(() => offset = 0);
                            widget.onDelete();
                          }
                        : null,
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 28,
                            color: Colors.white,
                          ),
                          SizedBox(height: 6),
                          Text(
                            '删除',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
