import '../../../core/widgets/detail_photo_gallery.dart';
import '../../../core/widgets/swipe_delete_row.dart';
import 'dart:async';
import '../recognition/recognition_facts.dart';
import '../recognition/recognition_controller.dart';
import 'package:flutter/material.dart';
import '../../../core/widgets/item_image.dart';
import '../../../core/widgets/selection_mark.dart';
import 'batch_draft.dart';

class BatchDraftRow extends StatefulWidget {
  const BatchDraftRow({
    super.key,
    required this.draft,
    required this.selected,
    required this.enabled,
    required this.category,
    required this.onSelect,
    required this.onName,
    required this.onCategory,
    required this.onColor,
    required this.onRemove,
    this.onRestorePhoto,
    this.recognition,
    this.onRetryRecognition,
    this.onFact,
    this.onRetrySave,
  });
  final VoidCallback? onRestorePhoto;
  final VoidCallback? onRetrySave;
  final Map<String, Object?>? recognition;
  final FutureOr<void> Function(String, String)? onFact;
  final VoidCallback? onRetryRecognition;
  final BatchDraft draft;
  final bool selected, enabled;
  final String category;
  final ValueChanged<bool> onSelect;
  final ValueChanged<String> onName;
  final VoidCallback onCategory, onColor, onRemove;
  @override
  State<BatchDraftRow> createState() => _BatchDraftRowState();
}

class _BatchDraftRowState extends State<BatchDraftRow> {
  late final _name = TextEditingController(text: widget.draft.item.name);
  late final _focus = FocusNode();
  @override
  void didUpdateWidget(covariant BatchDraftRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && _name.text != widget.draft.item.name) {
      _name.text = widget.draft.item.name;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Widget _photo() => GestureDetector(
    onTap: widget.draft.item.imagePath == null
        ? null
        : () => showClothingPhotoViewer(
            context,
            paths: [widget.draft.item.imagePath!],
            onRestore: widget.onRestorePhoto,
          ),
    child: ItemImage(
      path: widget.draft.item.imagePath,
      size: 84,
      fit: BoxFit.cover,
      radius: 11,
      backgroundColor: Colors.white,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final failed = widget.recognition?['status'] == 'failed';
    final status = switch (widget.recognition?['status']) {
      'succeeded' || 'applied' => 'AI 已补充',
      'failed' => '识别未完成',
      _ => recognitionLabel(widget.recognition),
    };
    return SwipeDeleteRow(
      enabled: widget.enabled,
      onDelete: widget.onRemove,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFE7E1D9))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SelectionToggle(
                  selected: widget.selected,
                  label:
                      '选择${widget.draft.item.name.isEmpty ? "衣物" : widget.draft.item.name}',
                  onChanged: widget.enabled
                      ? () => widget.onSelect(!widget.selected)
                      : null,
                ),
                _photo(),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _name,
                              focusNode: _focus,
                              enabled: widget.enabled,
                              onChanged: widget.onName,
                              maxLength: 60,
                              minLines: 1,
                              maxLines: 2,
                              style: const TextStyle(
                                fontSize: 16,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: const InputDecoration(
                                hintText: '衣物名称',
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: Color(0xFF9A938A),
                                ),
                                counterText: '',
                                filled: false,
                                isDense: true,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                focusedBorder: UnderlineInputBorder(
                                  borderSide: BorderSide(
                                    color: Color(0xFFBBA994),
                                  ),
                                ),
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _MetadataButton(
                            label: widget.category,
                            onTap: widget.enabled ? widget.onCategory : null,
                          ),
                          _MetadataButton(
                            label: widget.draft.item.color?.isNotEmpty == true
                                ? widget.draft.item.color!
                                : '颜色',
                            onTap: widget.enabled ? widget.onColor : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(left: 40),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        if (widget.recognition?['status'] == 'succeeded' ||
                            widget.recognition?['status'] == 'applied') ...[
                          Container(
                            width: 15,
                            height: 15,
                            decoration: const BoxDecoration(
                              color: Color(0xFFA4AE9A),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_rounded,
                              size: 11,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 7),
                        ],
                        Flexible(
                          child: Text(
                            status.isEmpty ? '填写信息后即可录入' : status,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: failed
                                  ? const Color(0xFF995A48)
                                  : const Color(0xFF706A62),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (failed)
                    TextButton(
                      onPressed: widget.enabled
                          ? widget.onRetryRecognition
                          : null,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      child: const Text('重试'),
                    ),
                  if (widget.onFact != null)
                    RecognitionFacts(
                      categoryNames: widget.category.split(RegExp(r'[/·]')),
                      item: widget.draft.item,
                      onChange: widget.onFact!,
                      showChevron: true,
                      includeBrand: true,
                    ),
                ],
              ),
            ),
            if (widget.draft.committing)
              Padding(
                padding: const EdgeInsets.only(left: 40),
                child: TextButton(
                  onPressed: widget.onRetrySave,
                  child: const Text('重试保存（不会重复录入）'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MetadataButton extends StatelessWidget {
  const _MetadataButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(7),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFEFEAE3),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12.5,
          height: 1.3,
          color: Color(0xFF71675E),
        ),
      ),
    ),
  );
}
