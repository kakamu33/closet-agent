import 'app_notice.dart';
import '../../features/assistant/application/conversation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../../features/settings/data/profile_sync.dart';
import '../sync/sync_collection.dart';

class SyncStatusTile extends ConsumerWidget {
  const SyncStatusTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statuses = ref.watch(syncStatusProvider).values;
    final pending = statuses.fold(0, (sum, status) => sum + status.pending);
    final busy = statuses.any((status) => status.syncing);
    final failed = statuses.any((status) => status.error != null);
    final label = busy
        ? '正在同步'
        : pending > 0
        ? '$pending 项修改待同步'
        : failed
        ? '同步未完成'
        : '查看状态';
    return Material(
      color: Colors.transparent,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('云同步', style: TextStyle(fontSize: 14)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Color(0xFF706A62)),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: Color(0xFFABA298),
            ),
          ],
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const _SyncDetailsScreen()),
        ),
      ),
    );
  }
}

class _SyncDetailsScreen extends ConsumerWidget {
  const _SyncDetailsScreen();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusMap = ref.watch(syncStatusProvider);
    final statuses = statusMap.values;
    final pending = statuses.fold(0, (sum, status) => sum + status.pending);
    final busy = statuses.any((status) => status.syncing);
    final errors = statuses.where((status) => status.error != null);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '云同步',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
        ),
        backgroundColor: const Color(0xFFF7F5F1),
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            busy
                ? '正在同步'
                : pending > 0
                ? '$pending 项修改待同步'
                : errors.isNotEmpty
                ? '同步未完成'
                : '暂无待同步修改',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 12),
          const Text(
            '衣物、搭配、分类、个人资料和历史会话同步到当前账号。尚未同步的修改保留在本机。',
            style: TextStyle(
              fontSize: 14,
              height: 1.6,
              color: Color(0xFF71675E),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '线上衣柜布局仅保存在当前设备。照片未上传时，请勿清除浏览器数据或卸载应用。',
            style: TextStyle(
              fontSize: 13,
              height: 1.6,
              color: Color(0xFF706A62),
            ),
          ),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: Text(busy ? '正在同步…' : '重试同步'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF805A3B),
              ),
              onPressed: busy
                  ? null
                  : () async {
                      try {
                        await Future.wait([
                          ref.read(userProfileProvider.notifier).refresh(),
                          ref.read(conversationsProvider.notifier).refresh(),
                          ref.read(wardrobeItemsProvider.notifier).refresh(),
                          ref.read(outfitsProvider.notifier).refresh(),
                          ref.read(wardrobeTagsProvider.notifier).refresh(),
                          ref.read(outfitTagsProvider.notifier).refresh(),
                        ]);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(AppNotice(message: '同步未完成，修改已保留在本机'));
                        }
                      }
                    },
            ),
          ),
          for (final entry in statusMap.entries)
            for (final issue in entry.value.issues) ...[
              const Divider(height: 24),
              Text(
                issue.label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                issue.message,
                style: const TextStyle(fontSize: 12, height: 1.6),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (issue.conflict && !issue.deleted)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _resolveIssue(
                              context,
                              ref,
                              entry.key,
                              issue,
                              true,
                            ),
                      child: const Text('保留本机版本'),
                    ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _resolveIssue(
                            context,
                            ref,
                            entry.key,
                            issue,
                            false,
                          ),
                    child: Text(issue.conflict ? '使用云端结果' : '放弃本次修改'),
                  ),
                ],
              ),
            ],
          if (errors.isNotEmpty) ...[
            const Divider(height: 32, color: Color(0xFFE5E0D9)),
            const Text(
              '失败原因',
              style: TextStyle(fontSize: 12, color: Color(0xFF706A62)),
            ),
            const SizedBox(height: 8),
            SelectableText(
              errors
                  .map((status) => status.error.toString())
                  .toSet()
                  .join('\n\n'),
              style: const TextStyle(
                fontSize: 12,
                height: 1.6,
                color: Color(0xFF706A62),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _resolveIssue(
  BuildContext context,
  WidgetRef ref,
  String collection,
  SyncIssue issue,
  bool useLocal,
) async {
  // Bind the account-scoped source before showing a dialog.
  final source = switch (collection) {
    'assistant_sessions' => ref.read(conversationSyncProvider),
    'profile' => ref.read(profileSyncProvider),
    'items' => ref.read(wardrobeSyncProvider),
    'outfits' => ref.read(outfitSyncProvider),
    'wardrobe_tags' => ref.read(wardrobeTagSyncProvider),
    'outfit_tags' => ref.read(outfitTagSyncProvider),
    _ => null,
  };
  if (source == null) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(useLocal ? '保留本机版本？' : '放弃本机的这条修改？'),
      content: Text(
        useLocal
            ? '将尝试用本机内容更新云端；如果其他设备再次修改，会继续提示冲突。'
            : '此记录尚未同步的本机修改将被移除，并重新读取云端结果。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('确认'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await source.resolve(issue.mutation, useLocal: useLocal);
    if (context.mounted) {
      ref.invalidate(conversationsProvider);
      ref.invalidate(userProfileProvider);
      ref.invalidate(wardrobeItemsProvider);
      ref.invalidate(outfitsProvider);
      ref.invalidate(wardrobeTagsProvider);
      ref.invalidate(outfitTagsProvider);
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(AppNotice(message: error.toString()));
    }
  }
}
