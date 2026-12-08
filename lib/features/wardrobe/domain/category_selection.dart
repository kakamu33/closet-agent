import 'wardrobe_tag.dart';

Set<String> includeParentCategories(
  Iterable<String> ids,
  List<WardrobeTag> tags,
) {
  final known = {for (final tag in tags) tag.id: tag};
  final result = ids.where(known.containsKey).toSet();
  for (final id in result.toList()) {
    final parent = known[id]?.parentId;
    if (parent != null && known.containsKey(parent)) result.add(parent);
  }
  return result;
}

Set<String> toggleCategory(
  Iterable<String> ids,
  String id,
  List<WardrobeTag> tags,
) {
  final result = includeParentCategories(ids, tags);
  if (result.remove(id)) {
    result.removeAll(
      tags.where((tag) => tag.parentId == id).map((tag) => tag.id),
    );
  } else {
    result.add(id);
  }
  return includeParentCategories(result, tags);
}
