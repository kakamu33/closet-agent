import 'package:flutter/material.dart';

class CollectionTitle extends StatelessWidget {
  const CollectionTitle(this.title, this.subtitle, {super.key});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: Color(0xFF382F29),
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            subtitle,
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.5,
              color: Color(0xFF776E65),
            ),
          ),
        ),
      ],
    ),
  );
}

class CollectionHeaderCards extends StatelessWidget {
  const CollectionHeaderCards({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    return SizedBox(
      height: 116 + 64 * (scale - 1).clamp(0, 1),
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
        child: child,
      ),
    );
  }
}

class CollectionListToolbar<T> extends StatelessWidget {
  const CollectionListToolbar({
    super.key,
    required this.title,
    required this.count,
    required this.sort,
    required this.sortOptions,
    required this.sortLabel,
    required this.onSort,
  });

  final String title;
  final int count;
  final T sort;
  final List<T> sortOptions;
  final String Function(T) sortLabel;
  final ValueChanged<T> onSort;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 5, 16, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '$title  $count',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF74665F),
            ),
          ),
        ),
        PopupMenuButton<T>(
          tooltip: '排序',
          position: PopupMenuPosition.under,
          offset: const Offset(0, 4),
          color: const Color(0xFFFCFBF8),
          surfaceTintColor: Colors.transparent,
          shadowColor: const Color(0x24000000),
          elevation: 4,
          constraints: const BoxConstraints.tightFor(width: 148),
          menuPadding: const EdgeInsets.symmetric(vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE7E2DA)),
          ),
          onSelected: onSort,
          itemBuilder: (_) => [
            for (final value in sortOptions)
              PopupMenuItem<T>(
                value: value,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        sortLabel(value),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: sort == value
                              ? FontWeight.w500
                              : FontWeight.w400,
                          color: const Color(0xFF514A42),
                        ),
                      ),
                    ),
                    if (sort == value)
                      const Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: Color(0xFF805A3B),
                      ),
                  ],
                ),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  sortLabel(sort),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF51483F),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 17,
                  color: Color(0xFF706A62),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
