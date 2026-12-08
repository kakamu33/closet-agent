import '../domain/item_edit.dart';
import 'dart:convert';
import '../../../features/wardrobe/domain/category_selection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/sync/synced_controller.dart';
import '../../../core/sync/tag_controller.dart';
import '../../../core/sync/sync_providers.dart';
import '../domain/wardrobe_item.dart';
import '../domain/wardrobe_tag.dart';
import 'canvas_controllers.dart';

final wardrobeItemsProvider =
    AsyncNotifierProvider<WardrobeController, List<WardrobeItem>>(
      WardrobeController.new,
    );
final wardrobeTagsProvider =
    AsyncNotifierProvider<WardrobeTagsController, List<WardrobeTag>>(
      WardrobeTagsController.new,
    );

class WardrobeController extends SyncedController<WardrobeItem> {
  @override
  get collectionProvider => wardrobeSyncProvider;
  Future<void> save(WardrobeItem item) async {
    await saveCommand((_) => {'op': 'save', 'value': item.toMap()});
  }

  Future<void> saveEdited(WardrobeItem base, WardrobeItem draft) =>
      saveCommand((records) {
        final latest = records.where((r) => r.id == base.id).firstOrNull;
        if (latest == null) throw StateError('单品已删除，请返回衣橱');
        final merged = mergeItemEdit(base, draft, latest);
        if (merged.conflicts.isNotEmpty) throw StateError('资料已更新，请重新打开并核对草稿');
        return {'op': 'save', 'value': merged.item.toMap()};
      });

  /// Merge one attribute against the latest local record. A concurrent change
  /// to this same attribute needs another user review, never a stale overwrite.
  Future<void> updateAttribute(
    WardrobeItem before,
    String field,
    Object value,
  ) => saveCommand((records) {
    const basic = {'brand', 'color', 'price', 'notes'};
    const extra = {'status', 'seasons', 'warmth', 'size', 'material'};
    if (!basic.contains(field) && !extra.contains(field)) {
      throw ArgumentError('未知属性');
    }
    final current = records.where((r) => r.id == before.id).firstOrNull;
    if (current == null) throw StateError('这件单品已删除');
    if (jsonEncode(current.attribute(field)) !=
            jsonEncode(before.attribute(field)) ||
        (field == 'price' && current.currency != before.currency)) {
      throw StateError('该属性已更新，请重新打开后修改');
    }
    final map = current.toMap();
    if (basic.contains(field)) {
      if (field == 'price') {
        final amount = value is Map
            ? value['amount'] as String
            : value as String;
        map['price'] = amount.isEmpty ? null : double.parse(amount);
        if (value is Map) {
          final currency = value['currency'];
          if (currency is! String ||
              !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
            throw ArgumentError('无效货币');
          }
          map['currency'] = currency;
        }
      } else {
        map[field] = value;
      }
    } else {
      map['details_json'] = jsonEncode({
        ...current.details.values,
        field: value,
      });
    }
    map['updated_at'] = DateTime.now().toUtc().millisecondsSinceEpoch;
    return {'op': 'save', 'value': map};
  });

  Future<void> replacePhotos(WardrobeItem before, WardrobeItem after) =>
      saveCommand((records) {
        final current = records.where((r) => r.id == before.id).firstOrNull;
        if (current == null) throw StateError('单品已删除');
        return {
          'op': 'save',
          'value': replaceItemPhotos(current, before, after).toMap(),
        };
      });

  Future<void> importItem(WardrobeItem item, String mutationId) => saveCommand(
    (_) => {'op': 'save', 'value': item.toMap()},
    mutationId: mutationId,
  );

  Future<void> removeMany(Set<String> ids) async {
    final source = collection;
    for (final id in ids) {
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      final current = await future;
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      if (current.any((record) => record.id == id)) await remove(id);
    }
  }

  Future<void> moveMany(Set<String> ids, List<String> targetIds) async {
    final source = collection;
    final tags = await ref.read(wardrobeTagsProvider.future);
    final normalized = includeParentCategories(targetIds, tags).toList();
    if (targetIds.any((id) => !tags.any((tag) => tag.id == id))) {
      throw StateError('目标分类已删除，请重新选择');
    }
    for (final id in ids) {
      if (!ref.mounted || source.disposed || !identical(collection, source)) {
        throw StateError('账号已切换');
      }
      await saveCommand((records) {
        final current = records.where((record) => record.id == id).firstOrNull;
        if (current == null) throw StateError('部分记录已删除，请刷新后重试');
        return {
          'op': 'save',
          'value': {
            ...current.toMap(),
            'tag_ids_json': jsonEncode(normalized),
            'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
          },
        };
      });
    }
  }

  Future<void> remove(String id) async {
    await saveCommand(
      (items) => {
        'op': 'delete',
        'id': id,
        '_base': {
          id:
              items.where((item) => item.id == id).firstOrNull?.syncVersion ??
              0,
        },
      },
    );
    if (ref.mounted) ref.invalidate(wardrobeCanvasLayoutsProvider);
  }
}

class WardrobeTagsController extends TagController {
  @override
  get collectionProvider => wardrobeTagSyncProvider;
  @override
  List<WardrobeTag> get defaults => defaultWardrobeTags;
}
