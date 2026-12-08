import '../../../core/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../application/conversation_controller.dart';
import '../../../core/providers.dart';

Future<String?> showConversationHistory(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFCFBF8),
      showDragHandle: true,
      builder: (_) => const _HistorySheet(),
    );

class _HistorySheet extends ConsumerWidget {
  const _HistorySheet();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(conversationsProvider);
    final status = ref.watch(syncStatusProvider)['assistant_sessions'];
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '历史会话',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新会话',
                    onPressed: () =>
                        ref.read(conversationsProvider.notifier).refresh(),
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                ],
              ),
            ),
            if (status?.pending != null && status!.pending > 0)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 4,
                ),
                child: Text(
                  '${status.pending} 项待同步',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8B7761),
                  ),
                ),
              ),
            if (status?.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 4,
                ),
                child: Text(
                  '${status!.error}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF995A48),
                  ),
                ),
              ),
            Expanded(
              child: data.when(
                data: (rows) {
                  final sorted = [...rows]
                    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
                  if (sorted.isEmpty) {
                    return const Center(
                      child: Text(
                        '还没有会话，聊过的搭配会保留在这里',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF706A62),
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    itemCount: sorted.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 24, endIndent: 24),
                    itemBuilder: (context, index) {
                      final row = sorted[index];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 6,
                        ),
                        title: Text(
                          row.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          '${DateFormat('MM.dd HH:mm').format(row.updatedAt.toLocal())} · ${row.turns.length} 条消息',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF706A62),
                          ),
                        ),
                        onTap: () => Navigator.pop(context, row.id),
                        trailing: IconButton(
                          tooltip: '删除会话',
                          icon: const Icon(Icons.delete_outline, size: 19),
                          onPressed: () async {
                            final owner = ref
                                .read(authSessionProvider)
                                .value
                                ?.id;
                            final controller = ref.read(
                              conversationsProvider.notifier,
                            );
                            final yes = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('删除这段会话？'),
                                content: const Text(
                                  '会话记录会从你的设备同步删除，已保存的搭配不受影响。',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: const Text('取消'),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            );
                            if (yes == true &&
                                context.mounted &&
                                ref.read(authSessionProvider).value?.id ==
                                    owner) {
                              try {
                                await controller.remove(row.id);
                              } catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    AppNotice(message: '删除失败：$error'),
                                  );
                                }
                              }
                            }
                          },
                        ),
                      );
                    },
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(child: Text('无法读取会话：$error')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
