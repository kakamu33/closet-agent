import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/item_image.dart';
import '../../wardrobe/domain/category_selection.dart';
import '../../wardrobe/domain/wardrobe_item.dart';

class ReplacementPicker extends ConsumerStatefulWidget {
  const ReplacementPicker({
    super.key,
    required this.item,
    required this.excluded,
  });

  final WardrobeItem item;
  final List<String> excluded;

  @override
  ConsumerState<ReplacementPicker> createState() => _ReplacementPickerState();
}

class _ReplacementPickerState extends ConsumerState<ReplacementPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(wardrobeItemsProvider).value ?? [];
    final tags = ref.watch(wardrobeTagsProvider).value ?? [];
    final currentCategories = includeParentCategories(widget.item.tagIds, tags);
    final sameCategory = <WardrobeItem>[];
    final other = <WardrobeItem>[];
    for (final item in items) {
      if (widget.excluded.contains(item.id) || item.details.status != 'ready') {
        continue;
      }
      if (!item.name.toLowerCase().contains(_query)) continue;
      final categories = includeParentCategories(item.tagIds, tags);
      if (categories.any(currentCategories.contains)) {
        sameCategory.add(item);
      } else {
        other.add(item);
      }
    }
    final candidates = [...sameCategory, ...other];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: Column(
            children: [
              ListTile(
                title: Text('替换「${widget.item.name}」'),
                trailing: IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: '搜索衣物名称',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: candidates.isEmpty
                    ? Center(
                        child: Text(_query.isEmpty ? '暂无可替换的衣物' : '没有找到匹配的衣物'),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: candidates.length,
                        itemBuilder: (context, index) {
                          final item = candidates[index];
                          return ListTile(
                            leading: ItemImage(
                              path: item.imagePath,
                              size: 48,
                              fit: BoxFit.contain,
                            ),
                            title: Text(item.name),
                            subtitle: index < sameCategory.length
                                ? const Text('同类单品')
                                : null,
                            trailing: const Icon(Icons.swap_horiz),
                            onTap: () => Navigator.pop(context, item.id),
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
}
