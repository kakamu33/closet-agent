import '../domain/wardrobe_item.dart';

/// One draft is an item, with a photo list ready for future multi-photo grouping.
class BatchDraft {
  const BatchDraft({
    required this.item,
    required this.mutationId,
    this.submitted = false,
    this.committing = false,
    this.writing = false,
    this.touchedFields = const {},
  });
  final WardrobeItem item;
  final String mutationId;
  final bool submitted;
  final bool committing;
  final bool writing;
  final Set<String> touchedFields;
  BatchDraft withItem(WardrobeItem value, {Set<String>? touched}) => BatchDraft(
    item: value,
    mutationId: mutationId,
    submitted: submitted,
    committing: committing,
    writing: writing,
    touchedFields: touched ?? touchedFields,
  );
  BatchDraft markCommitting() => BatchDraft(
    item: item,
    mutationId: mutationId,
    committing: true,
    touchedFields: touchedFields,
  );
  BatchDraft markWriting() => BatchDraft(
    item: item,
    mutationId: mutationId,
    committing: true,
    writing: true,
    touchedFields: touchedFields,
  );
  BatchDraft editable() => BatchDraft(
    item: item,
    mutationId: mutationId,
    touchedFields: touchedFields,
  );
  BatchDraft markSubmitted() => BatchDraft(
    item: item,
    mutationId: mutationId,
    submitted: true,
    touchedFields: touchedFields,
  );
  Map<String, Object?> toMap() => {
    'item': item.toMap(),
    'mutation': mutationId,
    'submitted': submitted,
    'committing': committing,
    'writing': writing,
    'touched_fields': touchedFields.toList(),
  };
  factory BatchDraft.fromMap(Map<String, Object?> value) => BatchDraft(
    item: WardrobeItem.fromMap(Map<String, Object?>.from(value['item'] as Map)),
    mutationId: value['mutation']! as String,
    submitted: value['submitted'] == true,
    committing: value['committing'] == true,
    writing: value.containsKey('writing')
        ? value['writing'] == true
        : value['committing'] == true,
    touchedFields: (value['touched_fields'] as List? ?? [])
        .cast<String>()
        .toSet(),
  );
}
