import 'package:flutter/material.dart';
import '../../features/wardrobe/domain/wardrobe_tag.dart';

class CategoryBar extends StatelessWidget {
  const CategoryBar({
    super.key,
    required this.tags,
    required this.selectedId,
    this.allLabel = '全部',
    required this.onSelect,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.editing,
    required this.onStartEditing,
    required this.onFinishEditing,
    required this.onStartEditingTag,
    required this.onReorder,
  });
  final List<WardrobeTag> tags;
  final String? selectedId;
  final String allLabel;
  final ValueChanged<String?> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<WardrobeTag> onEdit;
  final ValueChanged<WardrobeTag> onDelete;
  final bool editing;
  final VoidCallback onStartEditing;
  final VoidCallback onFinishEditing;
  final ValueChanged<WardrobeTag> onStartEditingTag;
  final ReorderCallback onReorder;

  @override
  Widget build(BuildContext context) {
    if (editing || tags.isNotEmpty) {
      return SizedBox(
        height: 56,
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: _ManagedChip(
                label: allLabel,
                selected: selectedId == null,
                editing: editing,
                onTap: () => onSelect(null),
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: tags.length,
                onReorderItem: onReorder,
                // The drag proxy keeps the child captured at drag start.
                // Enter edit mode after the drag setup has finished.
                onReorderStart: (_) =>
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted) onStartEditing();
                    }),
                buildDefaultDragHandles: false,
                proxyDecorator: (child, index, animation) => Material(
                  color: Colors.transparent,
                  elevation: 0,
                  child: IgnorePointer(
                    child: _CategoryDragPreview(child: child),
                  ),
                ),
                itemBuilder: (context, index) {
                  final tag = tags[index];
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey(tag.id),
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      child: _ManagedChip(
                        label: tag.name,
                        selected: selectedId == tag.id,
                        editing: editing,
                        onTap: () => editing ? onEdit(tag) : onSelect(tag.id),
                        onDelete: () => onDelete(tag),
                      ),
                    ),
                  );
                },
              ),
            ),
            CategoryAddButton(
              onPressed: editing ? onFinishEditing : onAdd,
              finishing: editing,
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _ManagedChip(
            label: allLabel,
            selected: selectedId == null,
            onTap: () => onSelect(null),
          ),
          ...tags.map(
            (tag) => _ManagedChip(
              label: tag.name,
              selected: selectedId == tag.id,
              onTap: () => onSelect(tag.id),
              onLongPress: () => onStartEditingTag(tag),
              onDelete: () => onDelete(tag),
            ),
          ),
          CategoryAddButton(onPressed: onAdd),
        ],
      ),
    );
  }
}

class SecondaryCategoryBar extends StatelessWidget {
  const SecondaryCategoryBar({
    super.key,
    required this.tags,
    required this.selectedId,
    required this.onSelect,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.editing,
    required this.onStartEditing,
    required this.onStartEditingTag,
    required this.onReorder,
  });
  final List<WardrobeTag> tags;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<WardrobeTag> onEdit;
  final ValueChanged<WardrobeTag> onDelete;
  final bool editing;
  final VoidCallback onStartEditing;
  final ValueChanged<WardrobeTag> onStartEditingTag;
  final ReorderCallback onReorder;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 104,
    height: 360,
    child: Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 0, 0),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 8, 7, 0),
            child: _ManagedChip(
              label: '全部',
              selected: selectedId == null,
              vertical: true,
              editing: editing,
              onTap: () => onSelect(null),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              footer: IgnorePointer(
                ignoring: editing,
                child: Opacity(
                  opacity: editing ? 0 : 1,
                  child: IconButton(
                    onPressed: onAdd,
                    icon: const Icon(Icons.add, size: 20),
                    tooltip: '添加细分标签',
                  ),
                ),
              ),
              itemCount: tags.length,
              primary: false,
              onReorderItem: onReorder,
              // The drag proxy keeps the child captured at drag start.
              // Enter edit mode after the drag setup has finished.
              onReorderStart: (_) =>
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (context.mounted) onStartEditing();
                  }),
              buildDefaultDragHandles: false,
              proxyDecorator: (child, index, animation) => Material(
                color: Colors.transparent,
                elevation: 0,
                child: IgnorePointer(child: _CategoryDragPreview(child: child)),
              ),
              itemBuilder: (context, index) {
                final tag = tags[index];
                return ReorderableDelayedDragStartListener(
                  key: ValueKey(tag.id),
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    child: _ManagedChip(
                      label: tag.name,
                      selected: selectedId == tag.id,
                      vertical: true,
                      editing: editing,
                      onTap: () => editing ? onEdit(tag) : onSelect(tag.id),
                      onDelete: () => onDelete(tag),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

// The floating proxy can still hold a chip built before edit mode began.
class _CategoryDragPreview extends InheritedWidget {
  const _CategoryDragPreview({required super.child});

  @override
  bool updateShouldNotify(_CategoryDragPreview oldWidget) => false;
}

class _CategoryLabel extends StatelessWidget {
  const _CategoryLabel({
    required this.label,
    required this.color,
    required this.fontWeight,
  });
  final String label;
  final Color color;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      maxLines: 2,
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontSize: 12,
        fontWeight: fontWeight,
        height: 1.15,
        letterSpacing: 0,
      ),
    );
  }
}

class _ManagedChip extends StatelessWidget {
  const _ManagedChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.onDelete,
    this.vertical = false,
    this.editing = false,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDelete;
  final bool vertical;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final showEditActions =
        editing ||
        context.dependOnInheritedWidgetOfExactType<_CategoryDragPreview>() !=
            null;
    final colors = Theme.of(context).colorScheme;
    const selectedBackground = Color(0xFF382F29);
    const unselectedBackground = Colors.transparent;
    const selectedText = Colors.white;
    const unselectedText = Color(0xFF8B8278);
    final chip = Material(
      color: selected ? selectedBackground : unselectedBackground,
      shape: StadiumBorder(
        side: showEditActions
            ? const BorderSide(color: Color(0xFFDCD2C6))
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: vertical ? 6 : 14,
            vertical: 6,
          ),
          child: SizedBox(
            width: vertical ? double.infinity : null,
            child: vertical
                ? _CategoryLabel(
                    label: label,
                    color: selected ? selectedText : unselectedText,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  )
                : Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? selectedText : unselectedText,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
          ),
        ),
      ),
    );
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: vertical ? 7 : 4,
              vertical: 4,
            ),
            child: chip,
          ),
          if (showEditActions && onDelete != null)
            Positioned(
              top: 0,
              right: 0,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                builder: (_, opacity, child) =>
                    Opacity(opacity: opacity, child: child),
                child: Tooltip(
                  message: '删除分类 $label',
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: onDelete,
                      customBorder: const CircleBorder(),
                      child: SizedBox.square(
                        dimension: 22,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Color(0xFFFFF4F1),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.close_rounded,
                                size: 10,
                                color: colors.error,
                              ),
                            ),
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
}

class CategoryAddButton extends StatelessWidget {
  const CategoryAddButton({
    super.key,
    required this.onPressed,
    this.finishing = false,
  });
  final VoidCallback onPressed;
  final bool finishing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: Center(
      child: IconButton(
        tooltip: finishing ? '完成分类编辑' : '添加分类',
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: const Color(0xFFECE7DE),
          foregroundColor: const Color(0xFF776652),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          minimumSize: const Size(44, 44),
          padding: EdgeInsets.zero,
        ),
        icon: Icon(
          finishing ? Icons.check_rounded : Icons.add_rounded,
          size: 21,
        ),
      ),
    ),
  );
}
