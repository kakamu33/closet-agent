import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/features/wardrobe/domain/category_selection.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';

void main() {
  const tags = [
    WardrobeTag(id: 'top', name: '上装', sortOrder: 0),
    WardrobeTag(id: 'cami', name: '吊带', parentId: 'top', sortOrder: 0),
    WardrobeTag(id: 'shirt', name: '衬衫', parentId: 'top', sortOrder: 1),
    WardrobeTag(id: 'bottom', name: '下装', sortOrder: 1),
  ];
  test(
    'secondary selection includes parent and removing parent removes descendants only',
    () {
      expect(toggleCategory([], 'cami', tags), {'top', 'cami'});
      expect(toggleCategory(['bottom', 'top', 'cami', 'shirt'], 'top', tags), {
        'bottom',
      });
      expect(toggleCategory(['top', 'cami', 'shirt'], 'cami', tags), {
        'top',
        'shirt',
      });
      expect(includeParentCategories(['cami', 'deleted'], tags), {
        'top',
        'cami',
      });
    },
  );
}
