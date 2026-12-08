import 'package:flutter/material.dart';

/// Owns its controller and uses a fixed title outside the editable area.
Future<String?> showTextEntryDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  String? suggestion,
  String? description,
  int? maxLength,
  int minLines = 1,
  int maxLines = 1,
  String confirmLabel = '保存',
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextEntryDialog(
    title: title,
    initial: initial,
    hint: hint,
    suggestion: suggestion,
    description: description,
    maxLength: maxLength,
    minLines: minLines,
    maxLines: maxLines,
    confirmLabel: confirmLabel,
  ),
);

class _TextEntryDialog extends StatefulWidget {
  const _TextEntryDialog({
    required this.title,
    required this.initial,
    this.hint,
    this.suggestion,
    this.description,
    this.maxLength,
    required this.minLines,
    required this.maxLines,
    required this.confirmLabel,
  });
  final String title, initial, confirmLabel;
  final String? hint, description, suggestion;
  final int? maxLength;
  final int minLines, maxLines;
  @override
  State<_TextEntryDialog> createState() => _TextEntryDialogState();
}

class _TextEntryDialogState extends State<_TextEntryDialog> {
  late final _text = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void fillSuggestion() {
    final value = widget.suggestion!;
    _text.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.description != null) ...[
            Text(
              widget.description!,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: widget.maxLength,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            onChanged: (value) {
              if (widget.suggestion != null &&
                  value.contains('\n') &&
                  value.trim().isEmpty) {
                fillSuggestion();
              }
            },
            textInputAction: widget.maxLines == 1
                ? TextInputAction.done
                : TextInputAction.newline,
            decoration: InputDecoration(hintText: widget.hint),
            onSubmitted: widget.maxLines == 1
                ? (value) => Navigator.pop(context, value.trim())
                : null,
          ),
          if (widget.suggestion != null)
            TextButton(onPressed: fillSuggestion, child: const Text('填入示例')),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _text.text.trim()),
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}
