import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/features/settings/domain/user_profile.dart';
import 'package:diexu/features/settings/domain/preference_memory.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/item_details.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_merge.dart';

void main() {
  test('preference profile survives JSON, version updates and clearing', () {
    final profile = UserProfile.defaults.withPreferences({
      'styles': ['简约'],
      'rules': ['以后都不要露腰'],
    });
    final restored = UserProfile.fromMap(profile.withVersion(7).toSyncMap());
    expect(restored.stylingPreferences, profile.stylingPreferences);
    expect(restored.syncVersion, 7);
    expect(restored.withPreferences({}).stylingPreferences, isEmpty);
  });
  test('only explicit future requests are eligible for memory', () {
    for (final text in ['今天不要裙子', '这套不好看', '喜欢', '还可以', '这套太成熟了']) {
      expect(explicitPreferenceRule(text), isNull);
    }
    expect(explicitPreferenceRule('以后都尽量不要露腰'), '以后都尽量不要露腰');
    expect(explicitPreferenceRule('请记住：我喜欢简约风'), '请记住：我喜欢简约风');
  });
  test(
    'manual color wins late visual result; category correction invalidates AI type',
    () {
      final item = WardrobeItem(
        id: 'item',
        name: '蓝色短裙',
        color: '蓝色',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        details: const ItemDetails({
          'garment_role': 'top',
          'attribute_sources': {'garment_role': 'ai'},
        }),
      );
      final manual = markRecognitionFieldsManual(item, [
        'name',
        'color',
        'category_ids',
      ]);
      final merged = mergeRecognition(manual, {
        'suggestions': {
          'name': {'value': '白色上衣', 'confidence': 'high'},
          'color': {'value': '白色', 'confidence': 'high'},
        },
      }, {});
      expect(merged.name, '蓝色短裙');
      expect(merged.color, '蓝色');
      expect(merged.details.values['garment_role'], '');
    },
  );
}
