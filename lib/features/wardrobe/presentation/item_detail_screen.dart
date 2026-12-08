import '../../outfits/presentation/outfit_thumbnail.dart';
import '../../../core/media/ai_photo_sheet.dart';
import '../../../core/widgets/app_notice.dart';
import '../../../core/media/cutout_choice.dart';
import 'item_attribute_editor.dart';
import '../../../core/media/photo_editor.dart';
import '../../assistant/presentation/assistant_screen.dart';
import '../../outfits/presentation/outfit_form_screen.dart';
import '../domain/item_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/widgets/detail_layout.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/detail_photo_gallery.dart';
import '../../outfits/presentation/outfit_detail_screen.dart';
import '../data/background_removal_service.dart';
import '../domain/wardrobe_item.dart';
import 'item_form_screen.dart';

class ItemDetailScreen extends ConsumerStatefulWidget {
  const ItemDetailScreen({super.key, required this.item});
  final WardrobeItem item;

  @override
  ConsumerState<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends ConsumerState<ItemDetailScreen> {
  late WardrobeItem _item = widget.item;
  String? _removingPath;
  bool _savingAttribute = false;

  Future<void> _editAttribute(String field) async {
    if (_savingAttribute) return;
    final owner = ref.read(authSessionProvider).value?.id;
    final controller = ref.read(wardrobeItemsProvider.notifier);
    final before = _item;
    final value = await editItemAttribute(context, before, field);
    if (value == null ||
        !mounted ||
        ref.read(authSessionProvider).value?.id != owner) {
      return;
    }
    setState(() => _savingAttribute = true);
    try {
      await controller.updateAttribute(before, field, value);
      if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
      final current = (await ref.read(
        wardrobeItemsProvider.future,
      )).where((i) => i.id == before.id).firstOrNull;
      if (mounted &&
          current != null &&
          ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _item = current);
      }
    } catch (error) {
      if (mounted) _showMessage('保存失败：$error');
    } finally {
      if (mounted) setState(() => _savingAttribute = false);
    }
  }

  Future<void> _moreAttributes() async {
    final owner = ref.read(authSessionProvider).value?.id;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFFFCFBF8),
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * .7,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '补充属性',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    '已填写的属性也可以点击修改',
                    style: TextStyle(fontSize: 14, color: Color(0xFF655D53)),
                  ),
                ),
                for (final entry in itemAttributeLabels.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      entry.value,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF352F29),
                      ),
                    ),
                    subtitle: _attributeSummary(entry.key) == null
                        ? null
                        : Text(
                            _attributeSummary(entry.key)!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              color: Color(0xFF655D53),
                            ),
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _attributeSummary(entry.key) == null
                                ? const Color(0xFFF0ECE6)
                                : const Color(0xFFE5EDDF),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _attributeSummary(entry.key) == null
                                ? '未填写'
                                : '已填写',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: _attributeSummary(entry.key) == null
                                  ? const Color(0xFF746B60)
                                  : const Color(0xFF45603B),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right, size: 18),
                      ],
                    ),
                    onTap: _savingAttribute
                        ? null
                        : () async {
                            if (ref.read(authSessionProvider).value?.id !=
                                owner) {
                              return;
                            }
                            await _editAttribute(entry.key);
                            if (sheetContext.mounted) refresh(() {});
                          },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String? _attributeSummary(String field) {
    final value = _item.attribute(field);
    if (value == null || value == '' || (value is List && value.isEmpty)) {
      return null;
    }
    if (field == 'status') return ItemDetails.statusLabels[value];
    if (field == 'price') return '${_item.currency} $value';
    return value is List ? value.join(' · ') : value.toString();
  }

  Future<void> _chooseOutfitMethod() async {
    final method = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFFFCFBF8),
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.dashboard_customize_outlined),
                title: const Text('手动搭配'),
                subtitle: const Text('以这件单品为起点，自己挑选衣物'),
                onTap: () => Navigator.pop(context, 'manual'),
              ),
              ListTile(
                enabled: _item.details.status == 'ready',
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('AI 帮我搭配'),
                subtitle: Text(
                  _item.details.status == 'ready'
                      ? '告诉 AI 需求，搭好后可以继续调整'
                      : '切换为可穿后可使用 AI 搭配',
                ),
                onTap: _item.details.status == 'ready'
                    ? () => Navigator.pop(context, 'ai')
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (method == 'manual') _createOutfit();
    if (method == 'ai') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AssistantScreen(requiredItem: _item)),
      );
    }
  }

  Widget _sectionTitle(String title, {String? annotation}) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Color(0xFF443C34),
            ),
          ),
        ),
        if (annotation != null)
          Text(
            annotation,
            style: const TextStyle(fontSize: 12, color: Color(0xFF8A8176)),
          ),
      ],
    ),
  );

  Widget _attributeChip(String field, String label, {Color? background}) =>
      Material(
        color: background ?? const Color(0xFFF0EDE7),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: _savingAttribute ? null : () => _editAttribute(field),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.3,
                      color: Color(0xFF514C43),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                const Icon(
                  Icons.expand_more,
                  size: 14,
                  color: Color(0xFF8B8276),
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _editPhoto(String path, {bool restore = false}) async {
    if (_removingPath != null) return;
    final owner = ref.read(authSessionProvider).value?.id;
    final controller = ref.read(wardrobeItemsProvider.notifier);
    final before = _item;
    setState(() => _removingPath = path);
    try {
      final next = restore
          ? before.details.originals[path]
          : await editClothingPhoto(context, ref, path);
      if (next == null ||
          !mounted ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
      final originals = {...before.details.originals}..remove(path);
      if (!restore) originals[next] = before.details.originals[path] ?? path;
      final updated = before.copyWith(
        imagePaths: before.imagePaths.map((p) => p == path ? next : p).toList(),
        details: before.details.copyWith(originals: originals),
        updatedAt: DateTime.now(),
      );
      await controller.replacePhotos(before, updated);
      if (mounted && ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _item = updated);
      }
    } catch (_) {
      if (mounted) _showMessage('图片保存失败，请重试；原图仍保留');
    } finally {
      if (mounted) setState(() => _removingPath = null);
    }
  }

  void _createOutfit() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => OutfitFormScreen(initialItems: [_item])),
  );

  Future<void> _confirmRemoveBackground(String path) async {
    final cloud = await chooseCutout(context);
    if (cloud != null && mounted) await _removeBackground(path, cloud: cloud);
  }

  Future<void> _removeBackground(String path, {bool cloud = false}) async {
    final owner = ref.read(authSessionProvider).value?.id;
    final controller = ref.read(wardrobeItemsProvider.notifier);
    final before = _item;
    setState(() => _removingPath = path);
    try {
      final transparentImage = await ref
          .read(backgroundRemovalServiceProvider)
          .removeBackground(
            imagePath: cloud ? before.details.originals[path] ?? path : path,
            cloud: cloud,
          );
      if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
      final paths = before.imagePaths
          .map((entry) => entry == path ? transparentImage : entry)
          .toList();
      final originals = {...before.details.originals}..remove(path);
      originals[transparentImage] = before.details.originals[path] ?? path;
      final updated = before.copyWith(
        details: before.details.copyWith(originals: originals),
        imagePaths: paths,
        updatedAt: DateTime.now(),
      );
      await controller.replacePhotos(before, updated);
      if (!mounted) return;
      setState(() => _item = updated);
      _showMessage('背景已去除，透明 PNG 已替换原图。');
    } on BackgroundRemovalException catch (error) {
      if (mounted) {
        _showMessage(error.message);
        if (!cloud) {
          final retry = await chooseCutout(context, localFailed: true);
          if (retry == true && mounted) {
            await _removeBackground(path, cloud: true);
          }
        }
      }
    } catch (_) {
      if (mounted) _showMessage('抠图失败，请稍后重试。');
    } finally {
      if (mounted) setState(() => _removingPath = null);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(AppNotice(message: message));
  }

  @override
  Widget build(BuildContext context) {
    final latest = ref
        .watch(wardrobeItemsProvider)
        .value
        ?.where((item) => item.id == _item.id)
        .firstOrNull;
    if (latest != null) _item = latest;
    final related = ref.watch(itemOutfitsProvider(_item.id));
    final allTags = ref.watch(wardrobeTagsProvider).value ?? const [];
    final selectedTags = allTags
        .where((tag) => _item.tagIds.contains(tag.id))
        .toList();
    final categoryGroups = <String>[];
    final grouped = <String>{};
    for (final tag in selectedTags) {
      final parent = tag.parentId == null
          ? tag
          : allTags.where((t) => t.id == tag.parentId).firstOrNull;
      if (parent == null) {
        categoryGroups.add(tag.name);
        continue;
      }
      if (!grouped.add(parent.id)) continue;
      final children = selectedTags
          .where((t) => t.parentId == parent.id)
          .map((t) => t.name)
          .toList();
      categoryGroups.add(
        children.isEmpty
            ? parent.name
            : '${parent.name} / ${children.join('、')}',
      );
    }
    final attributes = <(String, String)>[
      if (_item.color?.isNotEmpty == true) ('color', '${_item.color}'),
      if (_item.details.seasons.isNotEmpty)
        ('seasons', _item.details.seasons.join(' · ')),
      if (_item.details.warmth?.isNotEmpty == true)
        ('warmth', '厚薄 · ${_item.details.warmth}'),
      if (_item.details.size?.isNotEmpty == true)
        ('size', '尺码 · ${_item.details.size}'),
      if (_item.details.material?.isNotEmpty == true)
        ('material', '材质 · ${_item.details.material}'),
      if (_item.brand?.isNotEmpty == true) ('brand', '品牌 · ${_item.brand}'),
      if (_item.price != null) ('price', '${_item.currency} ${_item.price}'),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F5F1),
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: const Text(
          '单品详情',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            tooltip: '编辑单品',
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: () async {
              final updated = await Navigator.push<WardrobeItem>(
                context,
                MaterialPageRoute(builder: (_) => ItemFormScreen(item: _item)),
              );
              if (updated != null && mounted) setState(() => _item = updated);
            },
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz, size: 22),
            color: const Color(0xFFFCFBF8),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'create',
                child: Text('手动创建搭配', style: TextStyle(fontSize: 14)),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text('删除单品', style: TextStyle(fontSize: 14)),
              ),
            ],
            onSelected: (action) async {
              if (action == 'create') {
                _createOutfit();
                return;
              }
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('删除这件单品？'),
                  content: const Text('已存在的搭配会保留单品名称，但不再跳转。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                try {
                  await ref
                      .read(wardrobeItemsProvider.notifier)
                      .remove(_item.id);
                  if (context.mounted) Navigator.pop(context);
                } catch (_) {
                  if (mounted) _showMessage('删除失败，请重试');
                }
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          AiPhotoTaskBanner(scope: 'item/${_item.id}'),
          DetailPhotoGallery(
            paths: _item.imagePaths,
            height: (MediaQuery.sizeOf(context).height * .33).clamp(
              220.0,
              340.0,
            ),
            showCounter: true,
            processingPath: _removingPath,
            onRemoveBackground: _confirmRemoveBackground,
            onEdit: _editPhoto,
            onAiEdit: (path) => startAiPhotoEdit(
              context,
              ref,
              scope: 'item/${_item.id}',
              photos: [
                {'id': _item.id, 'name': _item.name, 'path': path},
              ],
            ),
            restorablePaths: _item.details.originals.keys.toSet(),
            onRestore: _item.details.originals.isEmpty
                ? null
                : (path) => _editPhoto(path, restore: true),
          ),
          const SizedBox(height: 20),
          Text(
            _item.name,
            style: const TextStyle(
              fontSize: 24,
              height: 1.35,
              fontWeight: FontWeight.w400,
              color: Color(0xFF352D26),
            ),
          ),
          if (categoryGroups.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                categoryGroups.join(' · '),
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Color(0xFF80786B),
                ),
              ),
            ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _attributeChip(
                'status',
                ItemDetails.statusLabels[_item.details.status] ?? '可穿',
                background: switch (_item.details.status) {
                  'laundry' => const Color(0xFFE1EBF1),
                  'paused' => const Color(0xFFEAE4ED),
                  _ => const Color(0xFFE7EDE2),
                },
              ),
              for (final attribute in attributes)
                _attributeChip(attribute.$1, attribute.$2),
              TextButton.icon(
                onPressed: _savingAttribute ? null : _moreAttributes,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF80786B),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  textStyle: const TextStyle(
                    fontFamily: 'SourceHanSansCN',
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: Text(_savingAttribute ? '保存中…' : '补充'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _chooseOutfitMethod,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF806044),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 50),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: const Icon(Icons.auto_awesome_outlined, size: 17),
              label: const Text(
                '用这件创建搭配',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          if (_item.details.status != 'ready')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '切换为可穿后，可用这件单品进行 AI 搭配',
                style: TextStyle(fontSize: 12, color: Color(0xFF80786B)),
              ),
            ),
          const SizedBox(height: 6),
          if (_item.notes?.trim().isNotEmpty == true) ...[
            _sectionTitle('单品笔记'),
            InkWell(
              onTap: () => _editAttribute('notes'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _item.notes!.trim(),
                  style: const TextStyle(fontSize: 14, height: 1.7),
                ),
              ),
            ),
          ],
          _sectionTitle(
            '相关搭配',
            annotation: related.asData == null
                ? null
                : '${related.asData!.value.length} 套',
          ),
          related.when(
            data: (outfits) => outfits.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18, horizontal: 12),
                    child: Column(
                      children: [
                        Icon(
                          Icons.view_quilt_outlined,
                          size: 32,
                          color: Color(0xFFB2A595),
                        ),
                        SizedBox(height: 12),
                        Text(
                          '还没有相关搭配',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF51483F),
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          '用这件单品，开启第一套穿搭',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: Color(0xFF8A8176),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: outfits
                        .map(
                          (outfit) => Material(
                            color: const Color(0xFFFCFBF8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              contentPadding: const EdgeInsets.fromLTRB(
                                12,
                                8,
                                12,
                                8,
                              ),
                              hoverColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              leading: OutfitThumbnail(
                                outfit: outfit,
                                width: 52,
                                height: 52,
                              ),
                              title: Text(
                                outfit.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                '${outfit.entries.length} 件单品',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF706A62),
                                ),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      OutfitDetailScreen(outfit: outfit),
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (error, _) => Text('加载失败：$error'),
          ),
          DetailRecordTime(created: _item.createdAt, updated: _item.updatedAt),
        ],
      ),
    );
  }
}
