import 'try_on_screen.dart';
import 'outfit_thumbnail.dart';
import '../../../core/widgets/app_notice.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/category_bar.dart';
import '../../../core/widgets/collection_header.dart';
import '../../../core/widgets/category_picker.dart';
import '../../../core/widgets/record_selection.dart';
import '../../../core/widgets/empty_state.dart';
import '../../search/presentation/search_results_screen.dart';
import '../../shell/app_shell.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../wardrobe/domain/wardrobe_tag.dart';
import '../domain/outfit.dart';
import 'outfit_detail_screen.dart';
import 'outfit_form_screen.dart';
import '../../assistant/presentation/assistant_screen.dart';

class OutfitsScreen extends ConsumerStatefulWidget {
  const OutfitsScreen({super.key});
  @override
  ConsumerState<OutfitsScreen> createState() => _OutfitsScreenState();
}

enum _OutfitSort { newest, oldest, name }

class _OutfitsScreenState extends ConsumerState<OutfitsScreen> {
  String? _primaryId;
  String? _detailId;
  bool _editingTags = false;
  bool _selecting = false;
  bool _bulkBusy = false;
  String? _bulkError;
  _OutfitSort _sort = _OutfitSort.newest;
  final _selectedRecords = <String>{};
  Set<String> _visibleRecords = {};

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

  Future<void> _bulkAction(bool moving) async {
    if (_bulkBusy || _selectedRecords.isEmpty) return;
    final owner = ref.read(authSessionProvider).value?.id;
    final controller = ref.read(outfitsProvider.notifier);
    final ids = Set<String>.of(_selectedRecords);
    List<String>? target;
    if (moving) {
      target = await showCategoryPicker(
        context,
        [],
        outfits: true,
        moving: true,
      );
      if (target == null) return;
    } else if (!await confirmRecordDeletion(
      context,
      ids.length,
      outfits: true,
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
    if (shellTabIndex.value != 1 && (_editingTags || _selecting) && mounted) {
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

    final outfits = ref.watch(outfitsProvider);
    final tags = ref.watch(outfitTagsProvider);
    final showsEmpty =
        tags.asData != null &&
        !tags.isLoading &&
        !tags.hasError &&
        outfits.asData?.value.isEmpty == true &&
        !outfits.isLoading &&
        !outfits.hasError;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting && !_bulkBusy) _cancelSelection();
      },
      child: Scaffold(
        appBar: _selecting
            ? AppBar(
                leading: IconButton(
                  tooltip: '取消选择',
                  onPressed: _cancelSelection,
                  icon: const Icon(Icons.close),
                ),
                title: Text('已选 ${_selectedRecords.length} 套搭配'),
              )
            : AppBar(
                titleSpacing: 20,
                title: const CollectionTitle('搭配', 'OUTFITS'),
                actions: [
                  IconButton.filledTonal(
                    tooltip: '搜索搭配',
                    onPressed: () {
                      _exitTagEditing();
                      _openSearch('');
                    },
                    icon: const Icon(Icons.search_rounded),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 2, right: 12),
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: const Color(0xFFE9E2D9),
                      child: IconButton(
                        tooltip: '个人中心',
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SettingsScreen(),
                          ),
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
                onMove: () => _bulkAction(true),
                onDelete: () => _bulkAction(false),
              )
            : null,
        floatingActionButton: _selecting || showsEmpty
            ? null
            : FloatingActionButton.extended(
                heroTag: 'outfit-add',
                onPressed: _openNewOutfit,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: const Icon(Icons.add, size: 20),
                label: const Text('新搭配', style: TextStyle(fontSize: 14)),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        body: tags.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(child: Text('标签加载失败：$error')),
          data: (allTags) {
            final primary = allTags.where((tag) => tag.isPrimary).toList();
            final details = _primaryId == null
                ? <WardrobeTag>[]
                : allTags.where((tag) => tag.parentId == _primaryId).toList();
            return SafeArea(
              top: false,
              child: outfits.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => EmptyState(
                  icon: Icons.error_outline,
                  title: '搭配加载失败',
                  message: '$error',
                ),
                data: (all) {
                  final visible = _detailId != null
                      ? <String>{_detailId!}
                      : _primaryId == null
                      ? <String>{}
                      : <String>{
                          _primaryId!,
                          ...allTags
                              .where((tag) => tag.parentId == _primaryId)
                              .map((tag) => tag.id),
                        };
                  final shown = all.where((outfit) {
                    return visible.isEmpty || outfit.tags.any(visible.contains);
                  }).toList();
                  shown.sort((a, b) {
                    final result = switch (_sort) {
                      _OutfitSort.newest => b.createdAt.compareTo(a.createdAt),
                      _OutfitSort.oldest => a.createdAt.compareTo(b.createdAt),
                      _OutfitSort.name => a.name.compareTo(b.name),
                    };
                    return result == 0 ? a.id.compareTo(b.id) : result;
                  });
                  _visibleRecords = shown.map((outfit) => outfit.id).toSet();

                  return Column(
                    children: [
                      if (!_selecting) ...[
                        CollectionHeaderCards(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: _OutfitEntryCard(
                                  color: const Color(0xFFE8DCF2),
                                  icon: Icons.checkroom_outlined,
                                  title: '虚拟试衣间',
                                  description: '预览搭配上身效果',
                                  onTap: () {
                                    _exitTagEditing();
                                    openTryOn(context);
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _OutfitEntryCard(
                                  color: const Color(0xFFF0E9E0),
                                  icon: Icons.add_rounded,
                                  title: '新搭配',
                                  description: '选单品，组合新搭配',
                                  onTap: _openNewOutfit,
                                ),
                              ),
                            ],
                          ),
                        ),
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
                      ],
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!_selecting && _primaryId != null)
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
                                builder: (context, constraints) => CustomScrollView(
                                  primary: false,
                                  slivers: [
                                    SliverToBoxAdapter(
                                      child: CollectionListToolbar(
                                        title: _primaryId == null
                                            ? '全部搭配'
                                            : '分类搭配',
                                        count: shown.length,
                                        sort: _sort,
                                        sortOptions: _OutfitSort.values,
                                        sortLabel: _sortLabel,
                                        onSort: (value) =>
                                            setState(() => _sort = value),
                                      ),
                                    ),
                                    if (all.isEmpty)
                                      SliverFillRemaining(
                                        hasScrollBody: false,
                                        child: EmptyState(
                                          icon: Icons.view_quilt_outlined,
                                          title: '留下你喜欢的穿搭',
                                          message: '组合衣橱里的单品，保存成一套随时可用的搭配。',
                                          action: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              FilledButton.icon(
                                                onPressed: _openNewOutfit,
                                                icon: const Icon(
                                                  Icons.add,
                                                  size: 18,
                                                ),
                                                label: const Text('创建第一套搭配'),
                                              ),
                                              TextButton(
                                                onPressed: _openStylistPreview,
                                                child: const Text('去衣橱助手'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      )
                                    else if (shown.isEmpty)
                                      const SliverFillRemaining(
                                        hasScrollBody: false,
                                        child: EmptyState(
                                          icon: Icons.filter_alt_off,
                                          title: '没有符合条件的搭配',
                                          message: '切换分类查看，或创建一套新的搭配。',
                                        ),
                                      )
                                    else
                                      SliverPadding(
                                        padding: const EdgeInsets.fromLTRB(
                                          20,
                                          8,
                                          20,
                                          104,
                                        ),
                                        sliver: SliverGrid.builder(
                                          itemCount: shown.length,
                                          gridDelegate:
                                              SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount:
                                                    constraints.maxWidth < 280
                                                    ? 1
                                                    : 2,
                                                crossAxisSpacing: 12,
                                                mainAxisSpacing: 12,
                                                childAspectRatio: .70,
                                              ),
                                          itemBuilder: (_, index) =>
                                              SelectableRecord(
                                                selecting: _selecting,
                                                selected: _selectedRecords
                                                    .contains(shown[index].id),
                                                onEnter: () => _toggleRecord(
                                                  shown[index].id,
                                                ),
                                                onToggle: () => _toggleRecord(
                                                  shown[index].id,
                                                ),
                                                child: _OutfitCard(
                                                  onTap: _exitTagEditing,
                                                  outfit: shown[index],
                                                  tagNames: allTags
                                                      .where(
                                                        (tag) => shown[index]
                                                            .tags
                                                            .contains(tag.id),
                                                      )
                                                      .map((tag) => tag.name)
                                                      .toList(),
                                                ),
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }

  void _openNewOutfit() {
    _exitTagEditing();
    final tagId = _detailId ?? _primaryId;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => OutfitFormScreen(initialTagId: tagId)),
    );
  }

  void _openStylistPreview() {
    _exitTagEditing();
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AssistantScreen()),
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

  String _sortLabel(_OutfitSort sort) => switch (sort) {
    _OutfitSort.newest => '最近添加',
    _OutfitSort.oldest => '最早添加',
    _OutfitSort.name => '名称排序',
  };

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
      await ref.read(outfitTagsProvider.notifier).reorder(reordered);
    } catch (error) {
      _showMessage('标签排序保存失败：$error');
    }
  }

  Future<void> _editTag({WardrobeTag? tag, String? parentId}) async {
    await showCategoryEditor(
      context,
      outfits: true,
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
          '删除“${tag.name}”会同时移除所有搭配上的该标签标识。${tag.isPrimary ? '其下的细分标签也会被删除。' : ''}',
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
        await ref.read(outfitTagsProvider.notifier).remove(tag.id);
      } catch (error) {
        _showMessage('标签删除失败：$error');
      }
    }
  }
}

class _OutfitEntryCard extends StatelessWidget {
  const _OutfitEntryCard({
    required this.color,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(19),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: const Color(0xFF4A324E)),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF382F29),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              description,
              style: const TextStyle(
                fontSize: 11,
                height: 1.2,
                color: Color(0xFF63564D),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _OutfitCard extends StatelessWidget {
  const _OutfitCard({
    required this.outfit,
    required this.tagNames,
    required this.onTap,
  });
  final Outfit outfit;
  final VoidCallback onTap;
  final List<String> tagNames;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(24),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () {
        onTap();
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => OutfitDetailScreen(outfit: outfit)),
        );
      },
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(19),
                child: OutfitThumbnail(
                  outfit: outfit,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 11, 5, 2),
              child: Text(
                outfit.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF302D29),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 2, 5, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${outfit.entries.length} 件单品',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF9A9289),
                      ),
                    ),
                  ),
                  if (tagNames.length > 1)
                    Text(
                      '#${tagNames[1]}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF9A9289),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
