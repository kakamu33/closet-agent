import 'dart:convert';
import '../../../core/widgets/category_picker.dart';
import '../../../core/widgets/app_notice.dart';
import '../../../core/widgets/app_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/providers.dart';
import '../../../core/media/image_draft.dart';
import '../../../core/media/photo_picker.dart';
import '../../../core/widgets/item_image.dart';
import '../../../core/widgets/zoomable_photo.dart';
import '../../wardrobe/domain/wardrobe_item.dart';
import '../../wardrobe/presentation/item_detail_screen.dart';
import '../domain/outfit.dart';

class OutfitFormScreen extends ConsumerStatefulWidget {
  const OutfitFormScreen({
    super.key,
    this.outfit,
    this.copyFrom,
    this.initialItems = const [],
    this.initialTagId,
  }) : assert(outfit == null || copyFrom == null);
  final List<WardrobeItem> initialItems;
  final String? initialTagId;
  final Outfit? outfit;
  final Outfit? copyFrom;

  @override
  ConsumerState<OutfitFormScreen> createState() => _OutfitFormScreenState();
}

class _OutfitFormScreenState extends ConsumerState<OutfitFormScreen> {
  final _key = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _notes = TextEditingController();
  final Set<String> _tagIds = {};
  final List<OutfitEntry> _entries = [];
  final List<String> _coverPaths = [];
  late final String _outfitId = widget.outfit?.id ?? const Uuid().v4();
  var _saving = false, _allowPop = false, _confirmingLeave = false;
  late final String _baseline;
  String get _fingerprint => jsonEncode([
    _name.text,
    _notes.text,
    (_tagIds.toList()..sort()),
    _coverPaths,
    [
      for (final e in _entries) [e.itemId, e.name, e.imagePath],
    ],
  ]);
  bool get _dirty => _fingerprint != _baseline;
  void _edited() {
    if (mounted) setState(() {});
  }

  Future<void> _leave() async {
    if (_saving || _confirmingLeave) return;
    if (_dirty) {
      _confirmingLeave = true;
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('放弃未保存的搭配？'),
          content: const Text('本次修改尚未保存，返回后不会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('放弃修改'),
            ),
          ],
        ),
      );
      _confirmingLeave = false;
      if (yes != true || !mounted) return;
    }
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  void initState() {
    super.initState();
    _imageDraft = ImageDraft(delete: ref.read(imageStoreProvider).delete);
    final outfit = widget.outfit ?? widget.copyFrom;
    _name.text = outfit?.name ?? '';
    if (outfit != null) {
      _tagIds.addAll(outfit.tags);
    } else if (widget.initialTagId case final tagId?) {
      _tagIds.add(tagId);
    }
    _notes.text = outfit?.notes ?? '';
    _entries.addAll(outfit?.entries ?? []);
    _coverPaths.addAll(widget.outfit?.photos ?? const []);
    if (outfit == null) {
      for (final item in widget.initialItems) {
        _entries.add(
          OutfitEntry(
            itemId: item.id,
            name: item.name,
            imagePath: item.imagePath,
          ),
        );
      }
    }
    _baseline = _fingerprint;
    _name.addListener(_edited);
    _notes.addListener(_edited);
  }

  late final ImageDraft _imageDraft;

  @override
  void dispose() {
    _imageDraft.close();
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    final images = await pickPhotos(context);
    if (images.isEmpty || !mounted) return;
    final store = ref.read(imageStoreProvider);
    try {
      for (final image in images) {
        final path = await store.persist(image);
        _imageDraft.track(path);
        if (mounted) setState(() => _coverPaths.add(path));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(AppNotice(message: '照片保存失败，请重试。'));
      }
    }
  }

  Future<void> _addEntry(List<WardrobeItem> items) async {
    final entry = await showModalBottomSheet<OutfitEntry>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _EntryPicker(items: items),
    );
    if (entry != null && mounted) setState(() => _entries.add(entry));
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    if (_entries.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(AppNotice(message: '请至少添加一件单品'));
      return;
    }
    setState(() => _saving = true);
    try {
      final outfit = Outfit(
        syncVersion: widget.outfit?.syncVersion ?? 0,
        id: _outfitId,
        name: _name.text.trim(),
        // 保留旧字段以兼容已存在的数据；新的搭配仅使用标签分类。
        occasion: '',
        season: '',
        tags: _tagIds.toList(),
        entries: List.of(_entries),
        coverPath: _coverPaths.isEmpty ? null : _coverPaths.first,
        coverPaths: List.of(_coverPaths),
        notes: _notes.text.trim(),
        createdAt: widget.outfit?.createdAt ?? DateTime.now(),
        updatedAt: DateTime.now(),
      );
      _imageDraft.preserve(outfit.photos);
      await ref.read(outfitsProvider.notifier).save(outfit);
      _imageDraft.commit(outfit.photos);
      if (mounted) {
        setState(() => _allowPop = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context, outfit);
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(AppNotice(message: '本机保存失败，请重试'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(wardrobeItemsProvider).value ?? [];
    return PopScope(
      canPop: _allowPop || (!_saving && !_dirty),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _leave),
          title: Text(
            widget.copyFrom != null
                ? '复制后调整'
                : widget.outfit == null
                ? '创建搭配'
                : '编辑搭配',
          ),
        ),
        body: Form(
          key: _key,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('搭配照片', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              SizedBox(
                height: 170,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    ..._coverPaths.asMap().entries.map(
                      (entry) => Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Stack(
                          children: [
                            ZoomablePhoto(
                              label: '搭配照片',
                              path: entry.value,
                              child: ItemImage(
                                path: entry.value,
                                size: 170,
                                radius: 20,
                              ),
                            ),
                            Positioned(
                              top: 6,
                              right: 6,
                              child: IconButton.filledTonal(
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(
                                  () => _coverPaths.removeAt(entry.key),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _pickCover,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('添加搭配照片'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              AppField(
                label: '搭配名称 *',
                child: TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(hintText: '为这套搭配取个名字'),
                  validator: (value) =>
                      value == null || value.trim().isEmpty ? '请输入名称' : null,
                ),
              ),
              const SizedBox(height: 18),
              AppField(
                label: '搭配分类',
                child: ref
                    .watch(outfitTagsProvider)
                    .when(
                      data: (tags) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_tagIds.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final tag in tags.where(
                                    (t) => _tagIds.contains(t.id),
                                  ))
                                    Chip(
                                      label: Text(
                                        tag.parentId == null
                                            ? tag.name
                                            : '${tags.where((p) => p.id == tag.parentId).firstOrNull?.name ?? ""} / ${tag.name}',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          OutlinedButton.icon(
                            onPressed: _saving
                                ? null
                                : () async {
                                    final ids = await showCategoryPicker(
                                      context,
                                      _tagIds.toList(),
                                      outfits: true,
                                    );
                                    if (ids != null && mounted) {
                                      setState(() {
                                        _tagIds
                                          ..clear()
                                          ..addAll(ids);
                                      });
                                    }
                                  },
                            icon: const Icon(Icons.category_outlined, size: 17),
                            label: Text(_tagIds.isEmpty ? '选择分类' : '修改分类'),
                          ),
                        ],
                      ),
                      loading: () => const LinearProgressIndicator(),
                      error: (_, _) => const Text('分类读取失败，请重新打开页面'),
                    ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('搭配单品', style: Theme.of(context).textTheme.titleLarge),
                  TextButton.icon(
                    onPressed: () => _addEntry(items),
                    icon: const Icon(Icons.add),
                    label: const Text('添加'),
                  ),
                ],
              ),
              if (_entries.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Text('可添加衣橱中的单品，也可添加暂未录入的临时单品。'),
                ),
              ..._entries.asMap().entries.map((pair) {
                final entry = pair.value;
                final item = entry.itemId == null
                    ? null
                    : items
                          .where((candidate) => candidate.id == entry.itemId)
                          .firstOrNull;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ListTile(
                    hoverColor: Colors.transparent,
                    splashColor: Colors.transparent,
                    contentPadding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: entry.imagePath == null
                            ? ColoredBox(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                child: Icon(
                                  entry.isLinked
                                      ? Icons.checkroom
                                      : Icons.link_off_outlined,
                                  size: 21,
                                ),
                              )
                            : ItemImage(
                                path: entry.imagePath,
                                width: 46,
                                height: 46,
                                radius: 0,
                              ),
                      ),
                    ),
                    title: Text(entry.name),
                    subtitle: Text(entry.isLinked ? '衣橱单品 · 点击查看详情' : '临时单品'),
                    onTap: item == null
                        ? null
                        : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ItemDetailScreen(item: item),
                            ),
                          ),
                    trailing: IconButton(
                      tooltip: '移除单品',
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          setState(() => _entries.removeAt(pair.key)),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 14),
              AppField(
                label: '搭配灵感（可选）',
                child: TextFormField(
                  controller: _notes,
                  maxLines: 3,
                  decoration: const InputDecoration(hintText: '记录搭配想法'),
                ),
              ),
              const SizedBox(height: 28),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    _saving
                        ? '保存中…'
                        : widget.outfit == null
                        ? '保存搭配'
                        : '保存修改',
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

class _EntryPicker extends StatefulWidget {
  const _EntryPicker({required this.items});
  final List<WardrobeItem> items;

  @override
  State<_EntryPicker> createState() => _EntryPickerState();
}

class _EntryPickerState extends State<_EntryPicker> {
  final _custom = TextEditingController();

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SizedBox(
        height: 470,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('添加单品', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _custom,
                    decoration: const InputDecoration(hintText: '输入未录入单品名称'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: () {
                    if (_custom.text.trim().isNotEmpty) {
                      Navigator.pop(
                        context,
                        OutfitEntry(name: _custom.text.trim()),
                      );
                    }
                  },
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('或从衣橱选择'),
            ),
            Expanded(
              child: widget.items.isEmpty
                  ? const Center(child: Text('衣橱暂无单品'))
                  : ListView.builder(
                      itemCount: widget.items.length,
                      itemBuilder: (_, index) {
                        final item = widget.items[index];
                        return ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ItemImage(
                              path: item.imagePath,
                              width: 44,
                              height: 44,
                              radius: 0,
                            ),
                          ),
                          title: Text(item.name),
                          onTap: () => Navigator.pop(
                            context,
                            OutfitEntry(
                              itemId: item.id,
                              name: item.name,
                              imagePath: item.imagePath,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}
