import '../../../core/widgets/app_notice.dart';
import '../../../core/widgets/category_bar.dart';
import '../../../core/widgets/collection_header.dart';
import '../../../core/media/batch_photo_processor.dart';
import '../../../core/media/batch_photo_sheet.dart';
import '../../../core/media/ai_photo_sheet.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/category_picker.dart';
import '../../../core/widgets/record_selection.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/item_image.dart';
import '../../outfits/domain/outfit.dart';
import '../../assistant/presentation/assistant_screen.dart';
import '../../search/presentation/search_results_screen.dart';
import '../../shell/app_shell.dart';
import '../../settings/presentation/settings_screen.dart';
import '../domain/wardrobe_item.dart';
import '../domain/wardrobe_tag.dart';
import 'item_detail_screen.dart';
import 'item_form_screen.dart';
import '../batch/batch_import_controller.dart';
import '../batch/batch_import_screen.dart';
import 'wardrobe_canvas_screen.dart';

class WardrobeScreen extends ConsumerStatefulWidget {
  const WardrobeScreen({super.key});
  @override
  ConsumerState<WardrobeScreen> createState() => _WardrobeScreenState();
}

enum _WardrobeSort { newest, oldest, name }

class _WardrobeScreenState extends ConsumerState<WardrobeScreen> {
  String? _primaryId;
  String? _detailId;
  bool _editingTags = false;
  bool _selecting = false;
  bool _bulkBusy = false;
  String? _bulkError;
  final _selectedRecords = <String>{};
  Set<String> _visibleRecords = {};
  _WardrobeSort _sort = _WardrobeSort.newest;

  void _cancelSelection() => setState(() {
    _selecting = false;
    _selectedRecords.clear();
    _bulkError = null;
  });
  void _toggleRecord(String id) {
    if (_bulkBusy) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar();
    setState(() {
      _bulkError = null;
      _selecting = true;
      _editingTags = false;
      _selectedRecords.contains(id)
          ? _selectedRecords.remove(id)
          : _selectedRecords.add(id);
    });
  }

  Future<void> _batchPhotos(BatchPhotoOperation operation) async {
    if (_bulkBusy || _selectedRecords.isEmpty) return;
    final owner = ref.read(authSessionProvider).value?.id;
    final ids = _selectedRecords.toList();
    setState(() => _bulkBusy = true);
    try {
      await showBatchPhotoSheet(context, ref, ids: ids, operation: operation);
    } finally {
      if (mounted && ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _bulkBusy = false);
      }
    }
  }

  Future<void> _bulkAction(bool moving) async {
    if (_bulkBusy || _selectedRecords.isEmpty) return;
    final owner = ref.read(authSessionProvider).value?.id;
    final controller = ref.read(wardrobeItemsProvider.notifier);
    final ids = Set<String>.of(_selectedRecords);
    List<String>? target;
    if (moving) {
      target = await showCategoryPicker(
        context,
        [],
        outfits: false,
        moving: true,
      );
      if (target == null) return;
    } else if (!await confirmRecordDeletion(
      context,
      ids.length,
      outfits: false,
    )) {
      return;
    }
    if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
    setState(() {
      _bulkBusy = true;
      _bulkError = null;
    });
    try {
      if (moving) {
        await controller.moveMany(ids, target!);
      } else {
        await controller.removeMany(ids);
      }
      if (mounted && ref.read(authSessionProvider).value?.id == owner) {
        _cancelSelection();
      }
    } catch (error) {
      if (mounted && ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _bulkError = '部分操作未完成，可重试：$error');
      }
    } finally {
      if (mounted && ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _bulkBusy = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    shellTabIndex.addListener(_exitTagEditingWhenInactive);
  }

  @override
  void dispose() {
    shellTabIndex.removeListener(_exitTagEditingWhenInactive);
    super.dispose();
  }

  void _exitTagEditingWhenInactive() {
    if (shellTabIndex.value != 0 && (_editingTags || _selecting) && mounted) {
      setState(() {
        _editingTags = false;
        _selecting = false;
        _selectedRecords.clear();
      });
    }
  }

  void _exitTagEditing() {
    if (_editingTags) setState(() => _editingTags = false);
  }

  /// 进入标签编辑模式。
  ///
  /// 已经处于编辑状态时直接返回，不再调用 [setState]：这个方法会被
  /// [ReorderableListView] 的 `onReorderStart` 回调同步触发——即已经在
  /// 编辑态下，用户对某个标签“继续长按”会再次启动一次拖拽，若此时仍无
  /// 条件调用 setState，会在 ReorderableListView 内部正在处理拖拽启动的
  /// 构建过程中，强制要求祖先 Widget 重新构建，触发
  /// “setState() or markNeedsBuild() called during build” 异常并导致页面红屏。
  void _enterTagEditing() {
    if (!_editingTags) setState(() => _editingTags = true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authSessionProvider.select((session) => session.value?.id), (
      old,
      current,
    ) {
      if (old != current) {
        setState(() {
          _selecting = false;
          _bulkBusy = false;
          _selectedRecords.clear();
        });
      }
    });

    _visibleRecords = {};
    final tagState = ref.watch(wardrobeTagsProvider);
    final itemState = ref.watch(wardrobeItemsProvider);
    final outfitState = ref.watch(outfitsProvider);
    // Hide the FAB only when the alternative recording CTA can be rendered.
    final showsEmptyWardrobe =
        tagState.asData != null &&
        !tagState.isLoading &&
        !tagState.hasError &&
        itemState.asData?.value.isEmpty == true &&
        !itemState.isLoading &&
        !itemState.hasError;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting && !_bulkBusy) _cancelSelection();
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 20,
          title: const CollectionTitle('衣橱', 'WARDROBE'),
          actions: [
            if (!_selecting)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: FilledButton.tonalIcon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF51483F),
                    backgroundColor: const Color(0xFFF0EDE7),
                    minimumSize: const Size(0, 42),
                    textStyle: const TextStyle(fontSize: 13),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WardrobeCanvasScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_outlined, size: 18),
                  label: const Text('线上衣柜'),
                ),
              ),
            if (!_selecting)
              IconButton.filledTonal(
                tooltip: '搜索衣物',
                onPressed: () {
                  _exitTagEditing();
                  _openSearch('');
                },
                icon: const Icon(Icons.search_rounded),
              ),
            if (!_selecting)
              Padding(
                padding: const EdgeInsets.only(left: 2, right: 12),
                child: CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFFE9E2D9),
                  child: IconButton(
                    tooltip: '个人中心',
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SettingsScreen()),
                    ),
                    icon: const Icon(
                      Icons.person_outline_rounded,
                      size: 20,
                      color: Color(0xFF51483F),
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: _selecting
            ? RecordSelectionBar(
                count: _selectedRecords.length,
                message: _bulkError,
                busy: _bulkBusy,
                onAll: () =>
                    setState(() => _selectedRecords.addAll(_visibleRecords)),
                onCancel: _cancelSelection,
                onRemoveBackground: () =>
                    _batchPhotos(BatchPhotoOperation.removeBackground),
                onAiEdit: () => startAiPhotoEdit(
                  context,
                  ref,
                  scope: 'wardrobe',
                  photos: [
                    for (final item
                        in ref.read(wardrobeItemsProvider).value ?? [])
                      if (_selectedRecords.contains(item.id) &&
                          item.imagePath != null)
                        {
                          'id': item.id,
                          'name': item.name,
                          'path': item.imagePath!,
                        },
                  ],
                ),
                onEditImages: () => _batchPhotos(BatchPhotoOperation.transform),
                onMove: () => _bulkAction(true),
                onDelete: () => _bulkAction(false),
              )
            : null,
        floatingActionButton: _selecting || showsEmptyWardrobe
            ? null
            : FloatingActionButton.extended(
                heroTag: 'wardrobe-add',
                onPressed: _openNewItem,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: const Icon(Icons.add, size: 20),
                label: const Text('录入', style: TextStyle(fontSize: 14)),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        body: tagState.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(child: Text('标签加载失败：$error')),
          data: (tags) {
            final primary = tags.where((tag) => tag.isPrimary).toList();
            final details = _primaryId == null
                ? <WardrobeTag>[]
                : tags.where((tag) => tag.parentId == _primaryId).toList();
            return itemState.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.error_outline,
                title: '衣橱加载失败',
                message: '$error',
              ),
              data: (items) {
                final visibleTagIds = _detailId != null
                    ? <String>{_detailId!}
                    : _primaryId == null
                    ? <String>{}
                    : <String>{
                        _primaryId!,
                        ...tags
                            .where((tag) => tag.parentId == _primaryId)
                            .map((tag) => tag.id),
                      };
                final filtered = items
                    .where(
                      (item) =>
                          visibleTagIds.isEmpty ||
                          item.tagIds.any(visibleTagIds.contains),
                    )
                    .toList();
                _visibleRecords = filtered.map((item) => item.id).toSet();
                filtered.sort((a, b) {
                  final result = switch (_sort) {
                    _WardrobeSort.newest => b.createdAt.compareTo(a.createdAt),
                    _WardrobeSort.oldest => a.createdAt.compareTo(b.createdAt),
                    _WardrobeSort.name => a.name.compareTo(b.name),
                  };
                  return result == 0 ? a.id.compareTo(b.id) : result;
                });
                final overview = _WardrobeOverview(
                  items: filtered,
                  outfits: outfitState,
                  countLabel: _detailId != null
                      ? '细分单品'
                      : _primaryId != null
                      ? '分类单品'
                      : '总单品',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WardrobeCanvasScreen(),
                    ),
                  ),
                );
                return Column(
                  children: [
                    if (!_selecting) overview,
                    CategoryBar(
                      tags: primary,
                      selectedId: _primaryId,
                      allLabel: '全部',
                      onSelect: (id) => setState(() {
                        _primaryId = id;
                        _detailId = null;
                      }),
                      onAdd: () => _editTag(),
                      onEdit: (tag) => _editTag(tag: tag),
                      onDelete: _deleteTag,
                      editing: _editingTags,
                      onStartEditing: _enterTagEditing,
                      onFinishEditing: () =>
                          setState(() => _editingTags = false),
                      onStartEditingTag: (_) => _enterTagEditing(),
                      onReorder: (oldIndex, newIndex) =>
                          _reorderTags(primary, oldIndex, newIndex),
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _editingTags
                            ? () => setState(() => _editingTags = false)
                            : null,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_primaryId != null)
                              SecondaryCategoryBar(
                                tags: details,
                                selectedId: _detailId,
                                onSelect: (id) =>
                                    setState(() => _detailId = id),
                                onAdd: () => _editTag(parentId: _primaryId),
                                onEdit: (tag) => _editTag(tag: tag),
                                onDelete: _deleteTag,
                                editing: _editingTags,
                                onStartEditing: _enterTagEditing,
                                onStartEditingTag: (_) => _enterTagEditing(),
                                onReorder: (oldIndex, newIndex) =>
                                    _reorderTags(details, oldIndex, newIndex),
                              ),
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final columns = constraints.maxWidth < 280
                                      ? 1
                                      : (constraints.maxWidth / 200)
                                            .floor()
                                            .clamp(2, 6);
                                  final cardWidth =
                                      (constraints.maxWidth -
                                          40 -
                                          (columns - 1) * 12) /
                                      columns;
                                  final textScale = MediaQuery.textScalerOf(
                                    context,
                                  ).scale(1);
                                  return CustomScrollView(
                                    primary: false,
                                    slivers: [
                                      SliverToBoxAdapter(
                                        child: CollectionListToolbar(
                                          title: _primaryId == null
                                              ? '全部单品'
                                              : '分类单品',
                                          count: filtered.length,
                                          sort: _sort,
                                          sortOptions: _WardrobeSort.values,
                                          sortLabel: _sortLabel,
                                          onSort: (value) =>
                                              setState(() => _sort = value),
                                        ),
                                      ),
                                      if (items.isEmpty)
                                        SliverFillRemaining(
                                          hasScrollBody: false,
                                          child: EmptyState(
                                            icon: Icons.checkroom_outlined,
                                            illustration:
                                                const _WardrobeIllustration(),
                                            title: '把第一件衣服放进衣橱',
                                            message: '拍照或从相册选择，建立你的单品记录。',
                                            action: FilledButton.icon(
                                              onPressed: _openNewItem,
                                              style: FilledButton.styleFrom(
                                                backgroundColor: const Color(
                                                  0xFF805A3B,
                                                ),
                                                foregroundColor: Colors.white,
                                                minimumSize: const Size(0, 48),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 20,
                                                      vertical: 12,
                                                    ),
                                                textStyle: const TextStyle(
                                                  fontSize: 14,
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.add,
                                                size: 18,
                                              ),
                                              label: const Text('添加第一件衣物'),
                                            ),
                                          ),
                                        )
                                      else if (filtered.isEmpty)
                                        const SliverFillRemaining(
                                          hasScrollBody: false,
                                          child: EmptyState(
                                            icon: Icons.search_off,
                                            title: '这个分类还没有衣物',
                                            message: '添加衣物时选择此分类，或切换分类查看。',
                                          ),
                                        )
                                      else
                                        SliverPadding(
                                          padding: const EdgeInsets.fromLTRB(
                                            20,
                                            0,
                                            20,
                                            96,
                                          ),
                                          sliver: SliverGrid.builder(
                                            itemCount: filtered.length,
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                                  crossAxisCount: columns,
                                                  mainAxisSpacing: 20,
                                                  crossAxisSpacing: 12,
                                                  mainAxisExtent:
                                                      cardWidth * 1.15 +
                                                      60 * textScale,
                                                ),
                                            itemBuilder: (context, index) {
                                              final item = filtered[index];
                                              final tagNames = tags
                                                  .where(
                                                    (tag) => item.tagIds
                                                        .contains(tag.id),
                                                  )
                                                  .map((tag) => tag.name)
                                                  .join(' · ');
                                              return SelectableRecord(
                                                selecting: _selecting,
                                                selected: _selectedRecords
                                                    .contains(item.id),
                                                onEnter: () =>
                                                    _toggleRecord(item.id),
                                                onToggle: () =>
                                                    _toggleRecord(item.id),
                                                child: Material(
                                                  color: Colors.white,
                                                  borderRadius:
                                                      BorderRadius.circular(24),
                                                  child: InkWell(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          24,
                                                        ),
                                                    onTap: () {
                                                      _exitTagEditing();
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute(
                                                          builder: (_) =>
                                                              ItemDetailScreen(
                                                                item: item,
                                                              ),
                                                        ),
                                                      );
                                                    },
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            10,
                                                          ),
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Expanded(
                                                            child: Stack(
                                                              children: [
                                                                Positioned.fill(
                                                                  child: ItemImage(
                                                                    path: item
                                                                        .imagePath,
                                                                    radius: 20,
                                                                    fit: BoxFit
                                                                        .cover,
                                                                    backgroundColor:
                                                                        const Color(
                                                                          0xFFF0EDE7,
                                                                        ),
                                                                  ),
                                                                ),
                                                                Positioned(
                                                                  top: 10,
                                                                  right: 10,
                                                                  child: _ItemColorDot(
                                                                    colorName:
                                                                        item.color,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            height: 11,
                                                          ),
                                                          Text(
                                                            item.name,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                                  fontSize: 15,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  color: Color(
                                                                    0xFF302B27,
                                                                  ),
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            height: 3,
                                                          ),
                                                          Text(
                                                            tagNames.isEmpty
                                                                ? '未分类'
                                                                : tagNames,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                                  fontSize: 12,
                                                                  color: Color(
                                                                    0xFF9A9188,
                                                                  ),
                                                                ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  String _sortLabel(_WardrobeSort value) => switch (value) {
    _WardrobeSort.newest => '最近添加',
    _WardrobeSort.oldest => '最早添加',
    _WardrobeSort.name => '名称排序',
  };

  Future<void> _openNewItem() async {
    _exitTagEditing();
    final database = ref.read(databaseProvider);
    final batch = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.add_a_photo_outlined),
                title: const Text('录入单品'),
                subtitle: const Text('一件衣物，可添加多张照片'),
                onTap: () => Navigator.pop(context, false),
              ),
              Consumer(
                builder: (context, ref, _) {
                  final drafts = ref.watch(batchImportProvider);
                  final remaining =
                      drafts.asData?.value
                          .where((draft) => !draft.submitted)
                          .length ??
                      0;
                  return ListTile(
                    leading: Icon(
                      remaining > 0
                          ? Icons.edit_note
                          : Icons.photo_library_outlined,
                    ),
                    title: Text(remaining > 0 ? '继续录入 · $remaining 件' : '批量录入'),
                    subtitle: Text(remaining > 0 ? '继续编辑本机草稿' : '一张照片对应一件衣物'),
                    onTap: () => Navigator.pop(context, true),
                  );
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    if (batch == null ||
        !mounted ||
        !identical(database, ref.read(databaseProvider))) {
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            batch ? const BatchImportScreen() : const ItemFormScreen(),
      ),
    );
  }

  void _openSearch([String? query]) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SearchResultsScreen(initialQuery: query?.trim() ?? ''),
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(AppNotice(message: message));
  }

  Future<void> _reorderTags(
    List<WardrobeTag> tags,
    int oldIndex,
    int newIndex,
  ) async {
    final reordered = [...tags];
    final tag = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, tag);
    try {
      await ref.read(wardrobeTagsProvider.notifier).reorder(reordered);
    } catch (error) {
      _showMessage('标签排序保存失败：$error');
    }
  }

  Future<void> _editTag({WardrobeTag? tag, String? parentId}) async {
    await showCategoryEditor(
      context,
      outfits: false,
      tag: tag,
      parentId: parentId,
    );
  }

  Future<void> _deleteTag(WardrobeTag tag) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除标签？'),
        content: Text(
          '删除“${tag.name}”会同时移除所有单品上的该标签标识。${tag.isPrimary ? '其下的细分标签也会被删除。' : ''}',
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
    );
    if (confirmed == true) {
      if (_primaryId == tag.id) {
        setState(() {
          _primaryId = null;
          _detailId = null;
        });
      }
      if (_detailId == tag.id) setState(() => _detailId = null);
      try {
        await ref.read(wardrobeTagsProvider.notifier).remove(tag.id);
      } catch (error) {
        _showMessage('标签删除失败：$error');
      }
    }
  }
}

class _WardrobeOverview extends StatelessWidget {
  const _WardrobeOverview({
    required this.items,
    required this.outfits,
    required this.countLabel,
    required this.onTap,
  });

  final List<WardrobeItem> items;
  final AsyncValue<List<Outfit>> outfits;
  final String countLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final outfitRows = outfits.asData?.value;
    final wardrobeIds = items.map((item) => item.id).toSet();
    final utilizedIds = outfitRows == null
        ? <String>{}
        : outfitRows
              .expand((outfit) => outfit.entries)
              .map((entry) => entry.itemId)
              .whereType<String>()
              .where(wardrobeIds.contains)
              .toSet();
    final utilizedCount = utilizedIds.length;
    final utilization = items.isEmpty
        ? 0
        : (utilizedCount * 100 / items.length).round();
    final assistant = _OverviewCard(
      color: const Color(0xFF4A324E),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AssistantScreen()),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.auto_awesome_outlined, size: 18, color: Color(0xFFF1E4F0)),
          SizedBox(height: 7),
          Text(
            '衣橱助手',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
    final stats = _OverviewCard(
      color: Colors.white,
      onTap: onTap,
      child: Row(
        children: [
          Flexible(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFF0EDE7),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${items.length}',
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF382F29),
                        ),
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        countLabel,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xFF72685E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '搭配利用率',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF382F29),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      outfitRows == null ? '—' : '$utilization%',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF476953),
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: Color(0xFF887E74),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: outfitRows == null || items.isEmpty
                        ? 0
                        : utilizedCount / items.length,
                    minHeight: 5,
                    backgroundColor: const Color(0xFFF0EDE7),
                    color: const Color(0xFF71927E),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  outfitRows == null
                      ? '正在统计'
                      : '已搭配 $utilizedCount 件 · 未搭配 ${items.length - utilizedCount} 件',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF72685E),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return CollectionHeaderCards(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: assistant),
          const SizedBox(width: 10),
          Expanded(flex: 2, child: stats),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.color,
    required this.onTap,
    required this.child,
  });

  final Color color;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 86),
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    ),
  );
}

class _ItemColorDot extends StatelessWidget {
  const _ItemColorDot({required this.colorName});
  final String? colorName;

  @override
  Widget build(BuildContext context) {
    final name = colorName?.toLowerCase() ?? '';
    if (name.trim().isEmpty) return const SizedBox.shrink();
    final color = name.contains('藏青') || name.contains('navy')
        ? const Color(0xFF35445C)
        : name.contains('蓝') || name.contains('blue')
        ? const Color(0xFF7393B5)
        : name.contains('粉') || name.contains('pink')
        ? const Color(0xFFD99DAB)
        : name.contains('黑') || name.contains('black')
        ? const Color(0xFF302E2C)
        : name.contains('米') || name.contains('cream') || name.contains('beige')
        ? const Color(0xFFD6C6AA)
        : name.contains('白') || name.contains('white')
        ? const Color(0xFFFDFCF9)
        : name.contains('灰') || name.contains('gray') || name.contains('grey')
        ? const Color(0xFF9B9B98)
        : name.contains('绿') || name.contains('green')
        ? const Color(0xFF718C70)
        : name.contains('红') || name.contains('red')
        ? const Color(0xFFB85C55)
        : name.contains('橙') || name.contains('orange')
        ? const Color(0xFFD58A51)
        : name.contains('黄') || name.contains('yellow')
        ? const Color(0xFFD0B451)
        : name.contains('棕') || name.contains('咖') || name.contains('brown')
        ? const Color(0xFF8E654D)
        : name.contains('紫') || name.contains('purple')
        ? const Color(0xFF8E769C)
        : const Color(0xFFB8B1A6);
    return Container(
      width: 15,
      height: 15,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
    );
  }
}

class _WardrobeIllustration extends StatelessWidget {
  const _WardrobeIllustration();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: SizedBox(
      width: 84,
      height: 72,
      child: CustomPaint(painter: _WardrobeIllustrationPainter()),
    ),
  );
}

class _WardrobeIllustrationPainter extends CustomPainter {
  const _WardrobeIllustrationPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 112, size.height / 96);
    final stroke = Paint()
      ..color = const Color(0xFF9A8672)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = const Color(0xFFEDE5DA);
    const cabinet = Rect.fromLTWH(12, 6, 88, 78);
    canvas.drawRRect(
      RRect.fromRectAndRadius(cabinet, const Radius.circular(4)),
      Paint()..color = const Color(0xFFF1EBE2),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(cabinet, const Radius.circular(4)),
      stroke,
    );
    canvas.drawLine(const Offset(22, 21), const Offset(90, 21), stroke);
    // A shirt and folded knitwear, rather than another standalone hanger.
    final shirt = Path()
      ..moveTo(45, 31)
      ..lineTo(39, 28)
      ..lineTo(28, 36)
      ..lineTo(33, 45)
      ..lineTo(38, 42)
      ..lineTo(38, 63)
      ..lineTo(62, 63)
      ..lineTo(62, 42)
      ..lineTo(67, 45)
      ..lineTo(72, 36)
      ..lineTo(61, 28)
      ..lineTo(55, 31)
      ..quadraticBezierTo(50, 37, 45, 31)
      ..close();
    canvas.drawPath(shirt, fill);
    canvas.drawPath(shirt, stroke);
    canvas.drawLine(const Offset(50, 22), const Offset(50, 27), stroke);
    canvas.drawLine(const Offset(22, 72), const Offset(90, 72), stroke);
    final folded = RRect.fromRectAndRadius(
      const Rect.fromLTWH(72, 60, 15, 6),
      const Radius.circular(2),
    );
    canvas.drawRRect(folded, fill);
    canvas.drawRRect(folded, stroke);
    canvas.drawLine(const Offset(73, 69), const Offset(87, 69), stroke);
    canvas.drawLine(const Offset(20, 84), const Offset(20, 90), stroke);
    canvas.drawLine(const Offset(92, 84), const Offset(92, 90), stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WardrobeIllustrationPainter oldDelegate) =>
      false;
}
