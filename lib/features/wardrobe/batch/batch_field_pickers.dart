import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import 'batch_color_palette.dart';
import '../../../core/widgets/category_picker.dart';
import '../domain/wardrobe_tag.dart';

String batchTagLabel(List<String> ids, List<WardrobeTag> tags) {
  final names = tags
      .where((tag) => ids.contains(tag.id))
      .map((tag) => tag.name)
      .toList();
  if (ids.isEmpty) return '选择分类';
  return names.isEmpty ? '分类已失效，请重选' : names.join(' / ');
}

Future<String?> editBatchText(
  BuildContext context,
  String title,
  String initial,
  int maxLength,
) => showDialog<String>(
  context: context,
  builder: (_) =>
      _TextDialog(title: title, initial: initial, maxLength: maxLength),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.initial,
    required this.maxLength,
  });
  final String title, initial;
  final int maxLength;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final input = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: input,
      autofocus: true,
      maxLength: widget.maxLength,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text.trim()),
        child: const Text('确定'),
      ),
    ],
  );
}

Future<String?> pickBatchColor(BuildContext context, String initial) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFCFBF8),
      showDragHandle: true,
      builder: (_) => _ColorPicker(initial: initial),
    );

class _ColorPicker extends ConsumerStatefulWidget {
  const _ColorPicker({required this.initial});
  final String initial;
  @override
  ConsumerState<_ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends ConsumerState<_ColorPicker> {
  bool _saving = false;
  String? _error;
  Future<void> _create() async {
    final db = ref.read(databaseProvider);
    final value = await editBatchText(context, '新增颜色', '', 30);
    if (value == null || value.isEmpty || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!identical(db, ref.read(databaseProvider))) throw StateError('账号已切换');
      await db.runLocal(() async {
        final state = await db.readSyncState('batch_colors');
        final colors = <String>{
          ...?((state?['colors'] as List?)?.cast<String>()),
          value,
        };
        await db.writeSyncState('batch_colors', {'colors': colors.toList()});
      });
      if (!mounted || !identical(db, ref.read(databaseProvider))) return;
      ref.invalidate(batchColorPaletteProvider);
      Navigator.pop(context, value);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ref.watch(batchColorPaletteProvider);
    final colors = {
      ...(palette.value ?? defaultBatchColors),
      if (widget.initial.isNotEmpty) widget.initial,
    }.toList();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '选择颜色',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final color in colors)
                  ActionChip(
                    label: Text(color),
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, color),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: _saving ? null : _create,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('新增颜色'),
                ),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context, ''),
                  child: const Text('清除颜色'),
                ),
              ],
            ),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: Colors.red),
              ),
          ],
        ),
      ),
    );
  }
}

Future<List<String>?> pickBatchTags(
  BuildContext context,
  List<WardrobeTag> tags,
  List<String> initial,
) => showCategoryPicker(context, initial, draftScope: 'batch');
