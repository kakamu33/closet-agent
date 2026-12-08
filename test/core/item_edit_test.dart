import 'package:diexu/features/wardrobe/domain/item_edit.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:flutter_test/flutter_test.dart';

WardrobeItem record(String name, String brand, int version) =>
    WardrobeItem.fromMap({
      'id': 'i',
      'name': name,
      'brand': brand,
      'sync_version': version,
      'created_at': 1,
      'updated_at': 1,
    });
void main() {
  test(
    'three-way edit preserves remote fields while applying independent draft changes',
    () {
      final base = record('旧名称', '旧品牌', 1),
          draft = record('用户名称', '旧品牌', 1),
          latest = record('旧名称', '新品牌', 7);
      final merged = mergeItemEdit(base, draft, latest);
      expect(merged.item.name, '用户名称');
      expect(merged.item.brand, '新品牌');
      expect(merged.item.syncVersion, 7);
      expect(merged.conflicts, isEmpty);
    },
  );
  test(
    'same-field edits conflict even when local sync version is unchanged',
    () {
      final result = mergeItemEdit(
        record('旧', '品牌', 0),
        record('草稿', '品牌', 0),
        record('另一次修改', '品牌', 0),
      );
      expect(result.conflicts, ['name']);
    },
  );
  test('unchanged draft never restores removed remote details', () {
    final base = record('旧', '品牌', 1);
    final latest = WardrobeItem.fromMap({
      ...base.toMap(),
      'brand': null,
      'sync_version': 2,
    });
    expect(mergeItemEdit(base, base, latest).item.brand, isNull);
  });
}
