import '../../features/wardrobe/batch/draft_categories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../providers.dart';
import '../sync/tag_controller.dart';
import '../../features/wardrobe/domain/wardrobe_tag.dart';
import '../../features/wardrobe/domain/category_selection.dart';
import 'selection_mark.dart';

Future<List<String>?> showCategoryPicker(
  BuildContext context,
  List<String> initial, {
  bool outfits = false,
  bool moving = false,
  String? draftScope,
}) => showModalBottomSheet<List<String>>(
  context: context,
  isScrollControlled: true,
  backgroundColor: const Color(0xFFFCFBF8),
  showDragHandle: true,
  builder: (_) => _CategoryPicker(
    initial: initial,
    outfits: outfits,
    moving: moving,
    draftScope: draftScope,
  ),
);

class _CategoryPicker extends ConsumerStatefulWidget {
  const _CategoryPicker({
    required this.initial,
    this.outfits = false,
    this.moving = false,
    this.draftScope,
  });
  final String? draftScope;
  final bool outfits, moving;
  final List<String> initial;
  @override
  ConsumerState<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends ConsumerState<_CategoryPicker> {
  late final selected = widget.initial.toSet();
  @override
  Widget build(BuildContext context) {
    final existing =
        ref
            .watch(widget.outfits ? outfitTagsProvider : wardrobeTagsProvider)
            .value ??
        <WardrobeTag>[];
    final tags = mergeDraftCategories(
      existing,
      widget.draftScope == null
          ? []
          : ref.watch(draftCategoriesProvider(widget.draftScope!)).value ?? [],
    );
    final resolved = includeParentCategories(selected, tags);
    final primaryCount = tags
        .where((t) => t.isPrimary && resolved.contains(t.id))
        .length;
    final secondaryCount = tags
        .where((t) => !t.isPrimary && resolved.contains(t.id))
        .length;
    void toggle(String id) => setState(() {
      final next = toggleCategory(selected, id, tags);
      selected
        ..clear()
        ..addAll(next);
    });
    Future<void> create([String? parentId]) async {
      final id = await showDialog<String>(
        context: context,
        builder: (_) => _CreateCategoryDialog(
          parentId: parentId,
          outfits: widget.outfits,
          draftScope: widget.draftScope,
        ),
      );
      if (id != null && mounted) {
        setState(() {
          selected.add(id);
          if (parentId != null) selected.add(parentId);
        });
      }
    }

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .72,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.moving ? '移动到分类' : '选择分类',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => create(),
                    icon: const Icon(Icons.add, size: 17),
                    label: const Text('一级分类'),
                  ),
                ],
              ),
              Text(
                widget.moving ? '替换所选记录的原分类；不改变其他资料。' : '选择二级分类时，会同时选中所属一级。',
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: Color(0xFF706A62),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: tags.isEmpty
                    ? const Center(child: Text('暂无分类，可从右上角添加'))
                    : ListView(
                        children: [
                          for (final primary in tags.where(
                            (tag) => tag.isPrimary,
                          ))
                            Container(
                              padding: const EdgeInsets.only(
                                bottom: 14,
                                top: 4,
                              ),
                              decoration: const BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: Color(0xFFEAE5DE)),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SelectionToggle(
                                        selected: resolved.contains(primary.id),
                                        label: '选择${primary.name}',
                                        onChanged: () => toggle(primary.id),
                                      ),
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => toggle(primary.id),
                                          child: Text(
                                            primary.name,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: '在「${primary.name}」下新增二级分类',
                                        onPressed: () => create(primary.id),
                                        icon: const Icon(Icons.add, size: 18),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 40),
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        for (final child in tags.where(
                                          (tag) => tag.parentId == primary.id,
                                        ))
                                          FilterChip(
                                            label: Text(
                                              child.name,
                                              style: const TextStyle(
                                                fontSize: 13,
                                              ),
                                            ),
                                            selected: resolved.contains(
                                              child.id,
                                            ),
                                            showCheckmark: false,
                                            selectedColor: const Color(
                                              0xFFE8DFD2,
                                            ),
                                            backgroundColor: const Color(
                                              0xFFF4F1EC,
                                            ),
                                            side: BorderSide(
                                              color: resolved.contains(child.id)
                                                  ? const Color(0xFFBCA58A)
                                                  : Colors.transparent,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            onSelected: (_) => toggle(child.id),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              if (primaryCount > WardrobeTag.maxPrimaryTagCount ||
                  secondaryCount > WardrobeTag.maxSecondaryTagCount)
                const Text(
                  '所选分类超出数量限制，请减少选择',
                  style: TextStyle(fontSize: 12, color: Colors.red),
                ),
              Row(
                children: [
                  TextButton(
                    onPressed: () => setState(selected.clear),
                    child: const Text('清空分类'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed:
                        primaryCount > WardrobeTag.maxPrimaryTagCount ||
                            secondaryCount > WardrobeTag.maxSecondaryTagCount
                        ? null
                        : () => Navigator.pop(
                            context,
                            resolved
                                .where((id) => tags.any((tag) => tag.id == id))
                                .toList(),
                          ),
                    child: Text(
                      widget.moving
                          ? (resolved.isEmpty ? '移至未分类' : '移动')
                          : '确定',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> showCategoryEditor(
  BuildContext context, {
  bool outfits = false,
  String? parentId,
  WardrobeTag? tag,
  bool selectAfterCreate = false,
  String? draftScope,
}) => showDialog<String>(
  context: context,
  builder: (_) => _CreateCategoryDialog(
    outfits: outfits,
    parentId: tag?.parentId ?? parentId,
    tag: tag,
    selectAfterCreate: selectAfterCreate,
    draftScope: draftScope,
  ),
);

class _CreateCategoryDialog extends ConsumerStatefulWidget {
  const _CreateCategoryDialog({
    this.parentId,
    this.outfits = false,
    this.tag,
    this.selectAfterCreate = true,
    this.draftScope,
  });
  final WardrobeTag? tag;
  final bool selectAfterCreate;
  final String? draftScope;
  final bool outfits;
  final String? parentId;
  @override
  ConsumerState<_CreateCategoryDialog> createState() =>
      _CreateCategoryDialogState();
}

class _CreateCategoryDialogState extends ConsumerState<_CreateCategoryDialog> {
  late final _name = TextEditingController(text: widget.tag?.name ?? '');
  bool _saving = false;
  String? _error;
  String? _owner;
  late final TagController _controller;
  @override
  void initState() {
    super.initState();
    _owner = ref.read(authSessionProvider).value?.id;
    _controller = ref.read(
      widget.outfits
          ? outfitTagsProvider.notifier
          : wardrobeTagsProvider.notifier,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (ref.read(authSessionProvider).value?.id != _owner) {
        throw StateError('账号已切换，请重新打开');
      }
      final existing = await ref.read(
        widget.outfits
            ? outfitTagsProvider.future
            : wardrobeTagsProvider.future,
      );
      final tags = mergeDraftCategories(
        existing,
        widget.draftScope == null
            ? []
            : await ref.read(
                draftCategoriesProvider(widget.draftScope!).future,
              ),
      );
      if (!mounted || ref.read(authSessionProvider).value?.id != _owner) return;
      if (widget.parentId != null &&
          !tags.any((t) => t.id == widget.parentId && t.isPrimary)) {
        throw StateError('所属一级分类已删除');
      }
      final tag = WardrobeTag(
        id: widget.tag?.id ?? const Uuid().v4(),
        syncVersion: widget.tag?.syncVersion ?? 0,
        name: _name.text.trim(),
        parentId: widget.parentId,
        sortOrder:
            widget.tag?.sortOrder ??
            nextTagSortOrder(tags, parentId: widget.parentId),
      );
      validateTagName(tag, tags);
      if (widget.draftScope == null) {
        await _controller.save(tag);
      } else {
        await ref
            .read(draftCategoriesProvider(widget.draftScope!).notifier)
            .save(tag);
      }
      if (mounted && ref.read(authSessionProvider).value?.id == _owner) {
        Navigator.pop(context, tag.id);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing =
        ref
            .watch(widget.outfits ? outfitTagsProvider : wardrobeTagsProvider)
            .value ??
        <WardrobeTag>[];
    final tags = mergeDraftCategories(
      existing,
      widget.draftScope == null
          ? []
          : ref.watch(draftCategoriesProvider(widget.draftScope!)).value ?? [],
    );
    final parent = tags.where((t) => t.id == widget.parentId).firstOrNull;
    const ink = Color(0xFF302D28);
    const muted = Color(0xFF706A62);
    const accent = Color(0xFF705841);
    final secondary = widget.parentId != null;
    return Dialog(
      backgroundColor: const Color(0xFFFCFBF8),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.tag != null
                          ? '编辑分类'
                          : (secondary ? '新增二级分类' : '新增一级分类'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '取消',
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    style: IconButton.styleFrom(foregroundColor: muted),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                secondary
                    ? '所属分类：${parent?.name ?? "已删除"}'
                    : (widget.draftScope == null
                          ? '创建后显示在${widget.outfits ? "搭配" : "衣橱"}顶部分类栏'
                          : '随草稿暂存，确认录入衣物后生效'),
                style: const TextStyle(fontSize: 13, height: 1.6, color: muted),
              ),
              const SizedBox(height: 24),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Expanded(
                    child: Text(
                      '分类名称',
                      key: ValueKey('category-name-label'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.5,
                        color: ink,
                      ),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _name,
                    builder: (_, value, _) => Text(
                      '${value.text.characters.length}/${WardrobeTag.maxNameLength}',
                      style: const TextStyle(fontSize: 11, color: muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('category-name-input'),
                controller: _name,
                autofocus: true,
                enabled: !_saving,
                maxLength: WardrobeTag.maxNameLength,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (_name.text.trim().isNotEmpty) _save();
                },
                style: const TextStyle(fontSize: 16, height: 1.5, color: ink),
                cursorColor: accent,
                decoration: InputDecoration(
                  labelText: null,
                  floatingLabelBehavior: FloatingLabelBehavior.never,
                  hintText: secondary ? '例如：吊带、衬衫' : '例如：上装、鞋子',
                  hintStyle: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFFA49D94),
                  ),
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF3F0EA),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE3DED6)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE3DED6)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: accent, width: 1.2),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Color(0xFFAF493C),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _name,
                  builder: (_, value, _) => FilledButton(
                    onPressed: _saving || value.text.trim().isEmpty
                        ? null
                        : _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFE8E3DB),
                      disabledForegroundColor: const Color(0xFFA49D94),
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                    child: Text(
                      _saving
                          ? '保存中…'
                          : widget.tag != null
                          ? '保存'
                          : widget.selectAfterCreate
                          ? '创建并选中'
                          : '创建分类',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
