import 'dart:convert';
import 'sync_collection.dart';

/// Durable tombstones also normalize old pending payloads during crash recovery.
Future<void> rememberDeleted(
  SyncJournal db,
  String collection,
  Set<String> ids,
) async {
  if (ids.isEmpty) return;
  final state = await db.readSyncState('references') ?? {};
  final deleted = (state[collection] as List? ?? []).cast<String>().toSet()
    ..addAll(ids);
  await db.writeSyncState('references', {
    ...state,
    collection: deleted.toList(),
  });
}

Future<Json> normalizeReferences(
  SyncJournal db,
  String collection,
  Json command,
) async {
  final result = Map<String, Object?>.from(
    jsonDecode(jsonEncode(command)) as Map,
  );
  if (command['op'] == 'delete') {
    await rememberDeleted(db, collection, commandIds(command));
    return result;
  }
  final state = await db.readSyncState('references') ?? {};
  final deletedItems = (state['items'] as List? ?? []).cast<String>().toSet();
  final deletedTags =
      (state[collection == 'items' ? 'wardrobe_tags' : 'outfit_tags']
                  as List? ??
              [])
          .cast<String>()
          .toSet();
  if (result['value'] case final Map value) {
    if (collection == 'items') {
      final raw = value['tag_ids_json'];
      final tags = raw is String ? jsonDecode(raw) as List : raw as List? ?? [];
      value['tag_ids_json'] = jsonEncode(
        tags.where((id) => !deletedTags.contains(id)).toList(),
      );
    } else if (collection == 'outfits') {
      value['tags'] = (value['tags'] as List? ?? [])
          .where((id) => !deletedTags.contains(id))
          .toList();
      for (final entry in (value['entries'] as List? ?? []).cast<Map>()) {
        if (deletedItems.contains(entry['item_id'])) entry['item_id'] = null;
      }
    }
  }
  return result;
}
