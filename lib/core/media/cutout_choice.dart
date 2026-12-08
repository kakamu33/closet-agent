import 'package:flutter/material.dart';

/// null = cancel, false = local, true = explicitly consented cloud processing.
Future<bool?> chooseCutout(
  BuildContext context, {
  bool localFailed = false,
}) => showModalBottomSheet<bool>(
  context: context,
  showDragHandle: true,
  backgroundColor: const Color(0xFFFCFBF8),
  builder: (c) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            localFailed ? '本地处理未完成' : '移除背景',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            '默认在 iPhone 上处理，原图保留。效果不满意时，可用原图尝试云端处理。',
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: Color(0xFF706A62),
            ),
          ),
          const SizedBox(height: 12),
          if (!localFailed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.phone_iphone, size: 21),
              title: const Text('本地处理', style: TextStyle(fontSize: 14)),
              subtitle: const Text('照片不上传抠图服务', style: TextStyle(fontSize: 12)),
              onTap: () => Navigator.pop(c, false),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cloud_outlined, size: 21),
            title: const Text('云端重新处理', style: TextStyle(fontSize: 14)),
            subtitle: const Text(
              '原始照片将上传 Poof，可能消耗额度',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(c, true),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
          ),
        ],
      ),
    ),
  ),
);
