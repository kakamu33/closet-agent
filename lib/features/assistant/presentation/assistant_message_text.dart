import 'package:flutter/material.dart';

/// A small, non-interactive Markdown subset: emphasis, lists, headings and code.
/// Model output never becomes HTML, a webview, or an executable link.
class AssistantMessageText extends StatelessWidget {
  const AssistantMessageText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final base = style ?? const TextStyle(fontSize: 15, height: 1.65);
    final lines = text.replaceAll(r'\*', '*').split('\n');
    final spans = <InlineSpan>[];
    var code = false;
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (line.trimLeft().startsWith('```')) {
        code = !code;
        continue;
      }
      final heading = RegExp(r'^\s*#{1,6}\s+').hasMatch(line);
      line = line
          .replaceFirst(RegExp(r'^\s*#{1,6}\s+'), '')
          .replaceFirst(RegExp(r'^\s*[-*+]\s+'), '• ');
      final lineStyle = base.copyWith(
        fontWeight: heading ? FontWeight.w600 : null,
        fontFamily: code ? 'monospace' : null,
      );
      final expression = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`');
      var end = 0;
      for (final match in expression.allMatches(line)) {
        if (match.start > end) {
          spans.add(
            TextSpan(text: line.substring(end, match.start), style: lineStyle),
          );
        }
        spans.add(
          TextSpan(
            text: match.group(1) ?? match.group(2) ?? match.group(3),
            style: lineStyle.copyWith(
              fontWeight: match.group(3) == null ? FontWeight.w600 : null,
              fontFamily: match.group(3) != null
                  ? 'monospace'
                  : lineStyle.fontFamily,
            ),
          ),
        );
        end = match.end;
      }
      spans.add(TextSpan(text: line.substring(end), style: lineStyle));
      if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
    }
    return SelectableText.rich(TextSpan(style: base, children: spans));
  }
}
