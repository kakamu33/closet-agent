import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import 'ai_photo_tasks.dart';
import 'ai_photo_sheet.dart';
import 'photo_task_controller.dart';
import 'batch_photo_sheet.dart';

/// One navigation entry for background image work, regardless of its provider.
class ImageTasksBanner extends ConsumerWidget {
  const ImageTasksBanner({super.key, this.scope});
  final String? scope;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    final photo = ref.watch(photoTasksProvider(db)).value ?? {};
    final showPhoto =
        photo.isNotEmpty &&
        (scope == null || photo['scope'] == scope) &&
        !(photo['status'] == 'done' && photo['notice_dismissed'] == true);
    final ai = (ref.watch(aiPhotoTasksProvider(db)).value ?? [])
        .where((r) => scope == null || r['scope'] == scope)
        .toList();
    if (!showPhoto && ai.isEmpty) return const SizedBox.shrink();
    final ready = ai.where((r) => r['status'] == 'ready').length;
    final pending = ai
        .where((r) => ['pending', 'running'].contains(r['status']))
        .length;
    final attention = ai.length - ready - pending;
    final rows = (photo['entries'] as List? ?? []).cast<Map>();
    final done = rows
        .where((r) => ['done', 'skipped'].contains(r['status']))
        .length;
    final photoLabel =
        '图片处理 $done/${rows.length} · ${photo['status'] == 'running'
            ? '进行中'
            : photo['status'] == 'done'
            ? '已完成'
            : '已暂停'}';
    final aiLabel = ready > 0
        ? '$ready 张待确认'
        : pending > 0
        ? '$pending 张处理中'
        : '$attention 张暂停或失败';
    Future<void> open() async {
      if (!showPhoto) {
        await showAiPhotoSheet(context, scope: scope);
        return;
      }
      if (ai.isEmpty) {
        await showBatchPhotoSheet(context, ref);
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('图片编辑与抠图'),
                subtitle: Text(photoLabel),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(sheet);
                  showBatchPhotoSheet(context, ref);
                },
              ),
              ListTile(
                leading: const Icon(Icons.auto_fix_high_outlined),
                title: const Text('AI 修图'),
                subtitle: Text(aiLabel),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(sheet);
                  showAiPhotoSheet(context, scope: scope);
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: const Color(0xFFEDEAE3),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.only(
              left: 12,
              right: 4,
              top: 2,
              bottom: 2,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.photo_library_outlined,
                  size: 18,
                  color: Color(0xFF706A62),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    showPhoto && ai.isEmpty
                        ? photoLabel
                        : showPhoto
                        ? '图片任务 · $aiLabel'
                        : 'AI 修图 · $aiLabel',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Color(0xFF5F584F),
                    ),
                  ),
                ),
                if (showPhoto && ai.isEmpty && photo['status'] == 'done')
                  IconButton(
                    tooltip: '关闭处理完成提示',
                    onPressed: () => ref
                        .read(photoTasksProvider(db).notifier)
                        .dismissCompletion()
                        .catchError((Object _) {}),
                    icon: const Icon(Icons.close, size: 17),
                  )
                else
                  const SizedBox(
                    width: 40,
                    height: 44,
                    child: Icon(Icons.chevron_right, size: 18),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
