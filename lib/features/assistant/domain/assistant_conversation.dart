import 'dart:convert';
import '../../../core/time_utils.dart';
import 'assistant_turn.dart';

class AssistantConversation {
  const AssistantConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.turns = const [],
    this.pendingMessage,
    this.pendingOutfitCount,
    this.requiredItemId,
    this.requiredItemName,
    this.syncVersion = 0,
  });
  final String id, title;
  final DateTime createdAt, updatedAt;
  final List<AssistantTurn> turns;
  final String? pendingMessage, requiredItemId, requiredItemName;
  final int syncVersion;
  final int? pendingOutfitCount;
  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'created_at': toTimestamp(createdAt),
    'updated_at': toTimestamp(updatedAt),
    'sync_version': syncVersion,
    'content_json': jsonEncode({
      'turns': turns.map((t) => t.toMap()).toList(),
      'pending_message': pendingMessage,
      if (pendingOutfitCount != null)
        'pending_outfit_count': pendingOutfitCount,
      'required_item_id': requiredItemId,
      'required_item_name': requiredItemName,
    }),
  };
  factory AssistantConversation.fromMap(Map<String, Object?> map) {
    final raw = map['content_json'];
    final data = Map<String, Object?>.from(
      (raw is String ? jsonDecode(raw) : raw ?? {}) as Map,
    );
    return AssistantConversation(
      id: map['id']! as String,
      title: map['title']! as String,
      createdAt: parseTimestamp(map['created_at'])!,
      updatedAt: parseTimestamp(map['updated_at'])!,
      syncVersion: (map['sync_version'] as num?)?.toInt() ?? 0,
      turns: (data['turns'] as List? ?? [])
          .map(
            (v) => AssistantTurn.fromMap(Map<String, Object?>.from(v as Map)),
          )
          .toList(),
      pendingMessage: data['pending_message'] as String?,
      pendingOutfitCount: data['pending_outfit_count'] as int?,
      requiredItemId: data['required_item_id'] as String?,
      requiredItemName: data['required_item_name'] as String?,
    );
  }
}
