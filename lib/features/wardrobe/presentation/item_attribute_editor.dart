import 'package:flutter/material.dart';
import '../domain/item_details.dart';
import '../domain/wardrobe_item.dart';

const itemAttributeLabels = {
  'status': '衣物状态',
  'color': '颜色',
  'seasons': '季节',
  'warmth': '厚薄',
  'size': '尺码',
  'material': '材质',
  'brand': '品牌',
  'price': '购入价格',
  'notes': '单品笔记',
};
Future<Object?> editItemAttribute(
  BuildContext context,
  WardrobeItem item,
  String field,
) => showModalBottomSheet<Object>(
  context: context,
  isScrollControlled: true,
  backgroundColor: const Color(0xFFFCFBF8),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
  ),
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            (MediaQuery.sizeOf(context).height * .9 -
                    MediaQuery.viewInsetsOf(context).bottom)
                .clamp(120.0, double.infinity),
      ),
      child: _AttributeEditor(item: item, field: field),
    ),
  ),
);

class _AttributeEditor extends StatefulWidget {
  const _AttributeEditor({required this.item, required this.field});
  final WardrobeItem item;
  final String field;
  @override
  State<_AttributeEditor> createState() => _AttributeEditorState();
}

class _AttributeEditorState extends State<_AttributeEditor> {
  late final initial = widget.item.attribute(widget.field);
  late final text = TextEditingController(
    text: initial is List ? '' : initial?.toString() ?? '',
  );
  late final seasons = {...widget.item.details.seasons};
  late String currency = widget.item.currency;
  String? error;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void save() {
    if (widget.field == 'price' &&
        text.text.trim().isNotEmpty &&
        (double.tryParse(text.text.trim()) == null ||
            !double.parse(text.text.trim()).isFinite ||
            double.parse(text.text.trim()) < 0)) {
      setState(() => error = '请输入有效的非负金额');
      return;
    }
    Navigator.pop(
      context,
      widget.field == 'seasons'
          ? seasons.toList()
          : widget.field == 'price'
          ? {'amount': text.text.trim(), 'currency': currency}
          : text.text.trim(),
    );
  }

  Widget _currencyPicker() => Padding(
    padding: const EdgeInsets.only(left: 12, right: 10),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: currency,
            isDense: true,
            borderRadius: BorderRadius.circular(12),
            dropdownColor: const Color(0xFFFCFBF8),
            icon: const Icon(Icons.keyboard_arrow_down, size: 16),
            style: const TextStyle(
              fontFamily: 'SourceHanSansCN',
              fontSize: 14,
              color: Color(0xFF51483F),
            ),
            selectedItemBuilder: (_) => [
              for (final code in _currencies.keys) Text(code),
            ],
            items: [
              for (final entry in _currencies.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => currency = value);
            },
          ),
        ),
        const SizedBox(width: 10),
        Container(width: 1, height: 18, color: const Color(0xFFD8D0C5)),
      ],
    ),
  );

  Map<String, String> get _currencies => {
    'CNY': '人民币 CNY',
    'USD': '美元 USD',
    'EUR': '欧元 EUR',
    'GBP': '英镑 GBP',
    'JPY': '日元 JPY',
    'HKD': '港币 HKD',
    if (!['CNY', 'USD', 'EUR', 'GBP', 'JPY', 'HKD'].contains(currency))
      currency: currency,
  };

  List<String> get _materials => text.text
      .split(RegExp(r'[、,，;/；\n]+'))
      .map((v) => v.trim())
      .where((v) => v.isNotEmpty)
      .toList();

  Widget _presetGroup(String title, List<String> values) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 12, color: Color(0xFF80786B)),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final value in values) _presetChip(value, value)],
      ),
    ],
  );

  Widget _presetChip(String value, String label) => ChoiceChip(
    label: Text(
      label,
      style: const TextStyle(fontSize: 14, color: Color(0xFF51483F)),
    ),
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    showCheckmark: widget.field == 'material',
    selected: widget.field == 'seasons'
        ? seasons.contains(value)
        : widget.field == 'material'
        ? _materials.contains(value)
        : text.text == value,
    selectedColor: const Color(0xFFE8DFD2),
    backgroundColor: const Color(0xFFF3F0EA),
    side: BorderSide.none,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    onSelected: (_) => setState(() {
      if (widget.field == 'seasons') {
        seasons.contains(value) ? seasons.remove(value) : seasons.add(value);
      } else if (widget.field == 'material') {
        final values = _materials;
        values.contains(value)
            ? values.removeWhere((v) => v == value)
            : values.add(value);
        text.text = values.join('、');
      } else {
        text.text = value;
      }
    }),
  );

  @override
  Widget build(BuildContext context) {
    final options = switch (widget.field) {
      'status' => ItemDetails.statusLabels,
      'warmth' => {for (final v in ItemDetails.warmthOptions) v: v},
      'seasons' => {
        for (final v in ['春季', '夏季', '秋季', '冬季']) v: v,
      },
      'material' => {for (final v in ItemDetails.materialOptions) v: v},
      'color' => {
        for (final v in [
          '黑色',
          '白色',
          '灰色',
          '米色',
          '蓝色',
          '绿色',
          '黄色',
          '红色',
          '粉色',
          '棕色',
          '多色',
        ])
          v: v,
      },
      _ => <String, String>{},
    };
    final custom = !['status', 'warmth', 'seasons'].contains(widget.field);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      itemAttributeLabels[widget.field]!,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF302D28),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (widget.field == 'size') ...[
                _presetGroup('服装尺码', ItemDetails.clothingSizes),
                const SizedBox(height: 18),
                _presetGroup('鞋码（欧码）', ItemDetails.shoeSizes),
                const SizedBox(height: 16),
              ],
              if (options.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in options.entries)
                      _presetChip(option.key, option.value),
                  ],
                ),
              if (custom) ...[
                if (options.isNotEmpty) const SizedBox(height: 16),
                TextField(
                  controller: text,
                  onChanged: (_) => setState(() => error = null),
                  autofocus: options.isEmpty && widget.field != 'size',
                  minLines: 1,
                  maxLines: widget.field == 'notes' ? 4 : 1,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.4,
                    color: Color(0xFF352F29),
                  ),
                  maxLength: widget.field == 'notes' ? 1000 : 100,
                  keyboardType: widget.field == 'price'
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.text,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    prefixIcon: widget.field == 'price'
                        ? _currencyPicker()
                        : null,
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 0,
                      minHeight: 0,
                    ),
                    hintStyle: const TextStyle(
                      fontSize: 14,
                      color: Color(0xFF80786B),
                    ),
                    hintText: widget.field == 'color'
                        ? '或填写其他颜色'
                        : widget.field == 'price'
                        ? '输入金额'
                        : '填写${itemAttributeLabels[widget.field]}',
                    counterText: '',
                    errorText: error,
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                    filled: true,
                    fillColor: const Color(0xFFF3F0EA),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE3DED6)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE3DED6)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFF705841)),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (widget.field != 'status')
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        textStyle: const TextStyle(
                          fontFamily: 'SourceHanSansCN',
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                        overlayColor: const Color(0xFF9A795B),
                        foregroundColor: const Color(0xFF705841),
                        minimumSize: const Size(64, 34),
                        side: const BorderSide(color: Color(0xFFB6A58F)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 7,
                        ),
                      ),
                      onPressed: () {
                        if (widget.field == 'seasons') {
                          setState(seasons.clear);
                        } else {
                          setState(() => text.clear());
                        }
                      },
                      child: const Text('清空'),
                    ),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      textStyle: const TextStyle(
                        fontFamily: 'SourceHanSansCN',
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      overlayColor: Colors.white,
                      minimumSize: const Size(64, 34),
                      backgroundColor: const Color(0xFF9A795B),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 7,
                      ),
                    ),
                    onPressed: save,
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
