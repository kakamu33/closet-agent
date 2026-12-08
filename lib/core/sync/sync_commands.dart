import 'sync_collection.dart';

/// A later full save/delete can replace a rejected operation on the same rows.
/// A reorder alone cannot repair a rejected creation or a validation error.
bool supersedesCommand(Json previous, Json next) {
  if (next['op'] == 'reorder') return false;
  final previousIds = _ids(previous);
  return previousIds.isNotEmpty && _ids(next).containsAll(previousIds);
}

Set<String> _ids(Json command) {
  if (command['id'] case final String id) return {id};
  if (command['ids'] case final List ids) return ids.cast<String>().toSet();
  if (command['value'] case final Map value) {
    return {if (value['id'] case final String id) id};
  }
  if (command['values'] case final List values) {
    return {
      for (final value in values)
        if (value is Map && value['id'] is String) value['id'] as String,
    };
  }
  return {};
}
