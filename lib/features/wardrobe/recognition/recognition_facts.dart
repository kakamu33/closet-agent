import 'dart:async';
import '../../../core/widgets/text_entry_dialog.dart';
import 'package:flutter/material.dart';
import '../domain/wardrobe_item.dart';

const recognitionFactLabels = {
  'fit': '版型',
  'pattern': '图案',
  'sleeve_length': '袖长',
  'length': '衣长',
  'style': '风格',
};
const recognitionRoleLabels = {
  'top': '上装',
  'bottom': '下装',
  'one_piece': '连体装',
  'outerwear': '外套',
  'shoes': '鞋',
  'accessory': '配饰',
  'set': '套装',
};

Map<String, String> recognitionFieldsForItem(
  WardrobeItem item,
  List<String> categoryNames,
) {
  final text = categoryNames.isEmpty ? item.name : categoryNames.join(' ');
  final role = RegExp('鞋|靴').hasMatch(text)
      ? 'shoes'
      : RegExp('下装|裤|半身|短裙|长裙').hasMatch(text)
      ? 'bottom'
      : RegExp('上装|上衣|衬衫|T恤|外套|卫衣|连衣裙|套装').hasMatch(text)
      ? 'top'
      : RegExp('配饰|首饰|项链|围巾|帽子|包|腰带').hasMatch(text)
      ? 'accessory'
      : item.details.values['garment_role'];
  return {
    if (role != 'shoes' && role != 'accessory') 'fit': '版型',
    'pattern': '图案',
    if (!['bottom', 'shoes', 'accessory'].contains(role)) 'sleeve_length': '袖长',
    if (role != 'shoes' && role != 'accessory')
      'length': role == 'bottom' ? (text.contains('裙') ? '裙长' : '裤长') : '衣长',
    'style': '风格',
  };
}

/// Show inferred facts for review instead of silently storing invisible labels.
class RecognitionFacts extends StatelessWidget {
  const RecognitionFacts({
    super.key,
    required this.item,
    required this.onChange,
    this.showChevron = false,
    this.includeBrand = false,
    this.categoryNames = const [],
  });
  final bool showChevron, includeBrand;
  final List<String> categoryNames;
  final WardrobeItem item;
  final FutureOr<void> Function(String field, String value) onChange;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      foregroundColor: const Color(0xFF706A62),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12),
    ),
    icon: const Icon(Icons.tune, size: 15),
    label: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('更多属性'),
        if (showChevron) ...[
          const SizedBox(width: 3),
          const Icon(Icons.chevron_right, size: 16),
        ],
      ],
    ),
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: const Color(0xFFFCFBF8),
      builder: (_) => _FactsEditor(
        item: item,
        onChange: onChange,
        includeBrand: includeBrand,
        categoryNames: categoryNames,
      ),
    ),
  );
}

class _FactsEditor extends StatefulWidget {
  const _FactsEditor({
    required this.item,
    required this.onChange,
    required this.includeBrand,
    required this.categoryNames,
  });
  final bool includeBrand;
  final List<String> categoryNames;
  final WardrobeItem item;
  final FutureOr<void> Function(String, String) onChange;
  @override
  State<_FactsEditor> createState() => _FactsEditorState();
}

class _FactsEditorState extends State<_FactsEditor> {
  String? error;
  late final values = {
    ...widget.item.details.values,
    if (widget.includeBrand) 'brand': widget.item.brand ?? '',
  };
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '衣物属性',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '不确定的内容可以留空，手动修改会优先用于搭配。',
              style: TextStyle(fontSize: 12, color: Color(0xFF706A62)),
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(
                      color: Color(0xFF995A48),
                      fontSize: 13,
                    ),
                  ),
                for (final entry in {
                  if (widget.includeBrand) 'brand': '品牌',
                  ...recognitionFieldsForItem(
                    widget.item,
                    widget.categoryNames,
                  ),
                }.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      entry.value,
                      style: const TextStyle(fontSize: 14),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: MediaQuery.sizeOf(context).width * .45,
                          child: Text(
                            recognitionRoleLabels[values[entry.key]] ??
                                ((values[entry.key] as String?)?.isNotEmpty ==
                                        true
                                    ? values[entry.key] as String
                                    : '未填写'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF706A62),
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, size: 17),
                      ],
                    ),
                    onTap: () async {
                      final next = await showTextEntryDialog(
                        context,
                        title: '修改${entry.value}',
                        initial: values[entry.key] as String? ?? '',
                        hint: '留空则清除',
                        maxLength: 40,
                      );
                      if (next != null && mounted) {
                        try {
                          await widget.onChange(entry.key, next);
                          if (mounted) {
                            setState(() {
                              values[entry.key] = next;
                              error = null;
                            });
                          }
                        } catch (_) {
                          if (mounted) setState(() => error = '属性保存失败，请重试');
                        }
                      }
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
