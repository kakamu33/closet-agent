import 'package:flutter/material.dart';

/// Small circular mark; the surrounding control owns the accessible tap target.
class SelectionMark extends StatelessWidget {
  const SelectionMark({super.key, required this.selected});
  final bool selected;
  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 120),
    width: 21,
    height: 21,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: selected ? const Color(0xFF705841) : const Color(0xFFFCFBF8),
      border: Border.all(
        color: selected ? const Color(0xFF705841) : const Color(0xFFC9C2B8),
        width: 1.3,
      ),
    ),
    child: selected
        ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
        : null,
  );
}

class SelectionToggle extends StatelessWidget {
  const SelectionToggle({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.label,
  });
  final bool selected;
  final VoidCallback? onChanged;
  final String label;
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    checked: selected,
    button: true,
    child: InkResponse(
      onTap: onChanged,
      radius: 22,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(child: SelectionMark(selected: selected)),
      ),
    ),
  );
}
