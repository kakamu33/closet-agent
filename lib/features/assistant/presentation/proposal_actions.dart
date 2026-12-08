import 'package:flutter/material.dart';
import '../domain/assistant_turn.dart';

/// Keep proposal actions in stable slots when the adoption state changes.
class ProposalActions extends StatelessWidget {
  const ProposalActions({
    super.key,
    required this.proposal,
    required this.enabled,
    required this.saving,
    required this.saved,
    required this.onSave,
    required this.onReject,
    required this.onFeedback,
    required this.onAdjust,
    required this.onReconsider,
  });
  final OutfitProposal proposal;
  final bool enabled, saving, saved;
  final VoidCallback onSave, onReject, onAdjust, onReconsider;
  final ValueChanged<String> onFeedback;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF6F6258);
    const padding = EdgeInsets.symmetric(horizontal: 5, vertical: 8);
    const shape = StadiumBorder();
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w500);
    final secondary = OutlinedButton.styleFrom(
      foregroundColor: ink,
      side: const BorderSide(color: Color(0xFFD9CDC3)),
      minimumSize: const Size(0, 44),
      padding: padding,
      shape: shape,
      textStyle: labelStyle,
    );
    final primary = FilledButton.styleFrom(
      backgroundColor: const Color(0xFFECE0D9),
      foregroundColor: ink,
      minimumSize: const Size(0, 44),
      padding: padding,
      shape: shape,
      textStyle: labelStyle,
    );
    final rejected = proposal.status == 'rejected';
    final choices = [
      ('喜欢', Icons.sentiment_satisfied_alt, const Color(0xFF607859)),
      ('还可以', Icons.sentiment_neutral, const Color(0xFF946715)),
      ('不合适', Icons.sentiment_dissatisfied, const Color(0xFFAD5C56)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!rejected)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Text(
                  '这套怎么样？',
                  style: TextStyle(fontSize: 13, color: ink),
                ),
              ),
              for (final (label, icon, color) in choices)
                IconButton(
                  tooltip: label,
                  isSelected: proposal.feedback?.split('：').first == label,
                  onPressed: enabled ? () => onFeedback(label) : null,
                  icon: Icon(icon),
                  iconSize: 21,
                  style:
                      IconButton.styleFrom(
                        foregroundColor: color,
                        minimumSize: const Size(44, 44),
                      ).copyWith(
                        backgroundColor: WidgetStateProperty.resolveWith(
                          (states) => states.contains(WidgetState.selected)
                              ? color.withValues(alpha: .12)
                              : null,
                        ),
                      ),
                ),
            ],
          ),
        const Divider(height: 16, color: Color(0xFFECE6E0)),
        Row(
          spacing: 8,
          children: [
            if (proposal.status == 'draft' || rejected)
              Expanded(
                child: OutlinedButton(
                  style: secondary,
                  onPressed: enabled
                      ? (rejected ? onReconsider : onReject)
                      : null,
                  child: Text(
                    rejected ? '已不采用' : '不采用',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            Expanded(
              child: OutlinedButton(
                style: secondary,
                onPressed: enabled ? onAdjust : null,
                child: const Text('调整这套', textAlign: TextAlign.center),
              ),
            ),
            if (!rejected)
              Expanded(
                child: FilledButton(
                  style: primary,
                  onPressed:
                      !enabled ||
                          saving ||
                          (proposal.status == 'saved' && !saved)
                      ? null
                      : onSave,
                  child: Text(
                    saving
                        ? '保存中…'
                        : saved
                        ? '查看已保存'
                        : proposal.status == 'saved'
                        ? '搭配已移除'
                        : '保存搭配',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

Future<String?> showProposalChoice(
  BuildContext context, {
  required String title,
  required List<String> choices,
  String? subtitle,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: const Color(0xFFFCFBF8),
  builder: (c) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(c),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: Color(0xFF706A62),
                ),
              ),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final text in choices)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: Text(text, style: const TextStyle(fontSize: 14)),
                    trailing: const Icon(
                      Icons.chevron_right,
                      size: 17,
                      color: Color(0xFFAAA095),
                    ),
                    onTap: () => Navigator.pop(c, text),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);
