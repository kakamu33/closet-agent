import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class DetailHeading extends StatelessWidget {
  const DetailHeading({
    super.key,
    required this.title,
    required this.category,
    required this.kind,
  });
  final String title;
  final String category;
  final String kind;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(width: 18, height: 2, color: const Color(0xFF9A7546)),
            const SizedBox(width: 8),
            Text(
              kind,
              style: const TextStyle(
                fontSize: 12,
                letterSpacing: 2,
                color: Color(0xFF706A62),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(
            fontFamily: 'LXGWWenKai',
            fontSize: 28,
            height: 1.35,
            fontWeight: FontWeight.w400,
            color: Color(0xFF352D26),
          ),
        ),
        if (category.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            category,
            style: const TextStyle(
              fontSize: 12,
              letterSpacing: .5,
              color: Color(0xFF8B6F5A),
            ),
          ),
        ],
      ],
    ),
  );
}

class DetailSectionTitle extends StatelessWidget {
  const DetailSectionTitle({super.key, required this.title, this.annotation});
  final String title;
  final String? annotation;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            letterSpacing: .5,
            color: Color(0xFF443C34),
          ),
        ),
        const SizedBox(width: 14),
        const Expanded(child: Divider(height: 1, color: Color(0xFFE2DBD2))),
        if (annotation != null) ...[
          const SizedBox(width: 12),
          Text(
            annotation!,
            style: const TextStyle(fontSize: 12, color: Color(0xFF706A62)),
          ),
        ],
      ],
    ),
  );
}

class DetailFacts extends StatelessWidget {
  const DetailFacts({super.key, required this.values});
  final List<(String, String)> values;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFFF0EBE4),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = constraints.maxWidth < 250 * scale ? 2 : 3;
          final width = (constraints.maxWidth - (columns - 1) * 16) / columns;
          return Wrap(
            spacing: 16,
            runSpacing: 18,
            children: [
              for (final value in values)
                SizedBox(
                  width: width,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value.$1,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF706A62),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        value.$2,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF443C34),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class DetailRecordTime extends StatelessWidget {
  const DetailRecordTime({
    super.key,
    required this.created,
    required this.updated,
    this.label = '录入',
  });
  final DateTime created;
  final DateTime updated;
  final String label;
  @override
  Widget build(BuildContext context) {
    final format = DateFormat('yyyy.MM.dd HH:mm');
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1, color: Color(0xFFE5E0D9)),
          const SizedBox(height: 12),
          Text(
            '$label于 ${format.format(created.toLocal())}',
            style: const TextStyle(
              fontSize: 12,
              height: 1.8,
              color: Color(0xFF706A62),
            ),
          ),
          Text(
            '更新于 ${format.format(updated.toLocal())}',
            style: const TextStyle(
              fontSize: 12,
              height: 1.8,
              color: Color(0xFF706A62),
            ),
          ),
        ],
      ),
    );
  }
}
