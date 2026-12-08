import 'dart:convert';
import 'wardrobe_item.dart';

class ItemEditMerge {
  const ItemEditMerge(this.item, this.conflicts);
  final WardrobeItem item;
  final List<String> conflicts;
}

/// Three-way edit merge. Changed fields are compared with the original content,
/// not just a sync version (several local edits can share the same version).
ItemEditMerge mergeItemEdit(
  WardrobeItem base,
  WardrobeItem draft,
  WardrobeItem latest,
) {
  if (base.id != draft.id || base.id != latest.id) throw StateError('单品已变化');
  final conflicts = <String>[];
  Object? choose(String key, Object? before, Object? wanted, Object? now) {
    if (jsonEncode(wanted) == jsonEncode(before)) return now;
    if (jsonEncode(now) != jsonEncode(before) &&
        jsonEncode(now) != jsonEncode(wanted)) {
      conflicts.add(key);
    }
    return wanted;
  }

  final result = latest.toMap();
  final a = base.toMap(), b = draft.toMap(), c = latest.toMap();
  for (final field in [
    'name',
    'brand',
    'color',
    'notes',
    'currency',
    'price',
    'tag_ids_json',
    'image_paths_json',
  ]) {
    result[field] = choose(field, a[field], b[field], c[field]);
  }
  final details = <String, Object?>{};
  for (final field in {
    ...base.details.values.keys,
    ...draft.details.values.keys,
    ...latest.details.values.keys,
  }) {
    if (field == 'attribute_sources') {
      final before = base.details.values[field] as Map? ?? {};
      final wanted = draft.details.values[field] as Map? ?? {};
      final now = latest.details.values[field] as Map? ?? {};
      details[field] = {
        ...now,
        for (final key in wanted.keys)
          if (wanted[key] != before[key]) key: wanted[key],
      };
    } else {
      final value = choose(
        field,
        base.details.values[field],
        draft.details.values[field],
        latest.details.values[field],
      );
      if (value != null) details[field] = value;
    }
  }
  result['details_json'] = details;
  result['updated_at'] = draft.toMap()['updated_at'];
  return ItemEditMerge(WardrobeItem.fromMap(result), conflicts);
}
