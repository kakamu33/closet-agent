import '../domain/item_details.dart';
import 'dart:convert';
import '../domain/wardrobe_tag.dart';
import '../domain/category_selection.dart';
import '../domain/wardrobe_item.dart';

const recognitionFields = [
  'name',
  'color',
  'garment_role',
  'fit',
  'pattern',
  'sleeve_length',
  'length',
  'style',
  'category_ids',
];

String recognitionValue(WardrobeItem item, String field) => switch (field) {
  'name' => item.name,
  'color' => item.color ?? '',
  'category_ids' => item.tagIds.join(','),
  _ => item.details.values[field] as String? ?? '',
};

bool userOwnsRecognitionField(
  WardrobeItem item,
  String field,
  Set<String> touched,
) =>
    touched.contains(field) ||
    (item.details.values['attribute_sources'] as Map?)?[field] == 'user';

WardrobeItem markRecognitionFieldsManual(
  WardrobeItem item,
  Iterable<String> fields,
) => item.copyWith(
  details: ItemDetails({
    ...item.details.values,
    if (fields.contains('category_ids') &&
        (item.details.values['attribute_sources'] as Map?)?['garment_role'] !=
            'user')
      'garment_role': '',
    'attribute_sources': {
      ...Map<String, Object?>.from(
        item.details.values['attribute_sources'] as Map? ?? {},
      ),
      for (final field in fields) field: 'user',
    },
  }),
);

/// Only confident, still-empty and never user-touched values may be filled.
WardrobeItem mergeRecognition(
  WardrobeItem item,
  Map<String, Object?> result,
  Set<String> touched, {
  List<WardrobeTag> categories = const [],
}) {
  final suggestions = result['suggestions'] as Map? ?? {};
  final map = item.toMap();
  final details = {...item.details.values};
  final sources = Map<String, Object?>.from(
    details['attribute_sources'] as Map? ?? {},
  );
  for (final field in recognitionFields) {
    final row = suggestions[field];
    if (field == 'category_ids') {
      if (row is Map &&
          row['confidence'] == 'high' &&
          row['value'] is List &&
          !userOwnsRecognitionField(item, field, touched) &&
          item.tagIds.isEmpty) {
        final ids = (row['value'] as List).whereType<String>().where(
          (id) => categories.any((t) => t.id == id),
        );
        map['tag_ids_json'] = jsonEncode(
          includeParentCategories(ids, categories).toList(),
        );
      }
      continue;
    }
    if (row is! Map ||
        row['confidence'] != 'high' ||
        row['value'] is! String ||
        (row['value'] as String).trim().isEmpty ||
        (row['value'] as String).length > 80 ||
        userOwnsRecognitionField(item, field, touched) ||
        recognitionValue(item, field).trim().isNotEmpty) {
      continue;
    }
    if (field == 'name' || field == 'color') {
      map[field] = row['value'];
    } else {
      details[field] = row['value'];
    }
    sources[field] = 'ai';
  }
  details['recognition_field_states'] =
      result['field_states'] ?? details['recognition_field_states'] ?? {};
  details['attribute_sources'] = sources;
  map['details_json'] = details;
  return WardrobeItem.fromMap(map);
}
