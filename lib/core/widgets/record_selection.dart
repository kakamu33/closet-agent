import 'package:flutter/material.dart';
import 'selection_mark.dart';

class SelectableRecord extends StatelessWidget {
  const SelectableRecord({
    super.key,
    required this.selecting,
    required this.selected,
    required this.onEnter,
    required this.onToggle,
    required this.child,
  });
  final bool selecting, selected;
  final VoidCallback onEnter, onToggle;
  final Widget child;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPress: onEnter,
    onTap: selecting ? onToggle : null,
    child: Stack(
      children: [
        AbsorbPointer(absorbing: selecting, child: child),
        if (selecting)
          Positioned(
            top: 8,
            right: 8,
            child: IgnorePointer(
              child: _SelectionEntrance(
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .94),
                    shape: BoxShape.circle,
                  ),
                  child: SelectionMark(selected: selected),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _SelectionEntrance extends StatelessWidget {
  const _SelectionEntrance({required this.child, this.slide = false});

  final Widget child;
  final bool slide;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150),
    curve: Curves.easeOut,
    builder: (_, progress, child) => Opacity(
      opacity: progress,
      child: slide
          ? Transform.translate(
              offset: Offset(0, 8 * (1 - progress)),
              child: child,
            )
          : child,
    ),
    child: child,
  );
}

class RecordSelectionBar extends StatelessWidget {
  const RecordSelectionBar({
    super.key,
    required this.count,
    this.message,
    required this.busy,
    required this.onAll,
    required this.onCancel,
    required this.onDelete,
    required this.onMove,
    this.onRemoveBackground,
    this.onEditImages,
    this.onAiEdit,
  });
  final VoidCallback? onRemoveBackground, onEditImages, onAiEdit;
  final int count;
  final String? message;
  final bool busy;
  final VoidCallback onAll, onCancel, onDelete, onMove;
  @override
  Widget build(BuildContext context) => _SelectionEntrance(
    slide: true,
    child: Material(
      color: const Color(0xFFFCFBF8),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message != null)
                Text(
                  message!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8B5142),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      busy ? '正在处理…' : '已选 $count 项',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : onAll,
                    child: const Text('全选当前分类'),
                  ),
                  TextButton(
                    onPressed: busy ? null : onCancel,
                    child: const Text('取消'),
                  ),
                ],
              ),
              if (onRemoveBackground != null ||
                  onEditImages != null ||
                  onAiEdit != null)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: const Text('图片处理', style: TextStyle(fontSize: 13)),
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        if (onAiEdit != null)
                          TextButton.icon(
                            onPressed: busy || count == 0 ? null : onAiEdit,
                            icon: const Icon(
                              Icons.auto_fix_high_outlined,
                              size: 17,
                            ),
                            label: const Text('AI 修图'),
                          ),
                        if (onEditImages != null)
                          TextButton.icon(
                            onPressed: busy || count == 0 ? null : onEditImages,
                            icon: const Icon(Icons.crop_rotate, size: 17),
                            label: const Text('旋转 / 翻转'),
                          ),
                        if (onRemoveBackground != null)
                          TextButton.icon(
                            onPressed: busy || count == 0
                                ? null
                                : onRemoveBackground,
                            icon: const Icon(
                              Icons.layers_clear_outlined,
                              size: 17,
                            ),
                            label: const Text('移除背景'),
                          ),
                      ],
                    ),
                  ],
                ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy || count == 0 ? null : onMove,
                      icon: const Icon(Icons.drive_file_move_outline, size: 18),
                      label: const Text('移动分类'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy || count == 0 ? null : onDelete,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF8B5142),
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<bool> confirmRecordDeletion(
  BuildContext context,
  int count, {
  required bool outfits,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 $count ${outfits ? "套搭配" : "件衣物"}？'),
        content: Text(
          outfits
              ? '只删除所选搭配，不删除其中的衣物。此操作将同步到其他设备。'
              : '所选衣物将从衣橱移除，相关搭配中的单品关联会被解除。此操作将同步到其他设备。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    ) ??
    false;
