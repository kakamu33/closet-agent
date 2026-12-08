import 'package:flutter/material.dart';

/// Inline options keep the composer and conversation visible while choosing.
class OutfitCountSelector extends StatelessWidget {
  const OutfitCountSelector({
    super.key,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });
  final int? value;
  final bool enabled;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      const Padding(
        padding: EdgeInsets.only(right: 2),
        child: Text(
          '套数',
          style: TextStyle(fontSize: 12, color: Color(0xFF817A70)),
        ),
      ),
      for (final count in <int?>[null, 1, 2, 3])
        Tooltip(
          message: count == null ? '按描述决定，默认 1 套' : '生成 $count 套搭配',
          child: Material(
            color: value == count
                ? const Color(0xFFE7E3DC).withValues(alpha: .7)
                : Colors.white.withValues(alpha: .35),
            shape: StadiumBorder(
              side: BorderSide(
                color: value == count
                    ? const Color(0xFFD2CCC1)
                    : const Color(0xFFE7E2DA).withValues(alpha: .6),
              ),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: enabled ? () => onChanged(count) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                child: Text(
                  count == null ? '自动' : '$count 套',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    color: enabled
                        ? const Color(0xFF625B51)
                        : const Color(0xFFA6A097),
                    fontWeight: value == count
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
