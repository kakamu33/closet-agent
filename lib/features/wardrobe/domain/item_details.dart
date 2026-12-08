import 'dart:convert';

/// Optional wardrobe facts, kept together so drafts, local storage and cloud use
/// the same representation. Unknown keys survive edits by older app versions.
class ItemDetails {
  const ItemDetails([this.values = const {}]);
  final Map<String, Object?> values;
  static const clothingSizes = ['XS', 'S', 'M', 'L', 'XL', 'XXL', '均码'];
  static const shoeSizes = [
    '35',
    '36',
    '37',
    '38',
    '39',
    '40',
    '41',
    '42',
    '43',
    '44',
  ];
  static const materialOptions = [
    '棉',
    '亚麻',
    '羊毛',
    '羊绒',
    '真丝',
    '涤纶',
    '锦纶',
    '粘纤',
    '皮革',
    '混纺',
  ];
  static const warmthOptions = ['轻薄', '适中', '厚实', '加绒'];
  static const statusLabels = {'ready': '可穿', 'laundry': '待洗', 'paused': '暂不穿'};
  String? get size => values['size'] as String?;
  String? get material => values['material'] as String?;
  String? get warmth => values['warmth'] as String?;
  String get status => values['status'] as String? ?? 'ready';
  List<String> get seasons => (values['seasons'] as List? ?? []).cast<String>();
  Map<String, String> get originals =>
      Map<String, String>.from(values['originals'] as Map? ?? {});
  ItemDetails copyWith({
    String? size,
    String? material,
    String? warmth,
    String? status,
    List<String>? seasons,
    Map<String, String>? originals,
  }) => ItemDetails({
    ...values,
    'size': ?size,
    'material': ?material,
    'warmth': ?warmth,
    'status': ?status,
    'seasons': ?seasons,
    'originals': ?originals,
  });
  static ItemDetails parse(Object? value) {
    if (value is String) value = jsonDecode(value);
    return ItemDetails(
      value == null ? {} : Map<String, Object?>.from(value as Map),
    );
  }

  String encode() => jsonEncode(values);
}
