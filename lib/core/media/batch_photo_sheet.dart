import 'cutout_choice.dart';
import '../providers.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'batch_photo_processor.dart';
import 'photo_task_controller.dart';

Future<void> showBatchPhotoSheet(
  BuildContext context,
  WidgetRef ref, {
  List<String> ids = const [],
  BatchPhotoOperation operation = BatchPhotoOperation.removeBackground,
  String scope = 'wardrobe',
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: const Color(0xFFFCFBF8),
  builder: (_) =>
      _BatchPhotoSheet(ids: ids, operation: operation, scope: scope),
);

class _BatchPhotoSheet extends ConsumerStatefulWidget {
  const _BatchPhotoSheet({
    required this.ids,
    required this.operation,
    required this.scope,
  });
  final List<String> ids;
  final BatchPhotoOperation operation;
  final String scope;
  @override
  ConsumerState<_BatchPhotoSheet> createState() => _BatchPhotoSheetState();
}

class _BatchPhotoSheetState extends ConsumerState<_BatchPhotoSheet> {
  bool allPhotos = false,
      flipX = false,
      flipY = false,
      busy = false,
      cloud = false;
  int turns = 0;
  bool inspecting = false, launched = false;
  String? error;
  Future<void> act(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(photoTasksProvider(ref.watch(databaseProvider)));
    final task = value.value ?? {};
    final rows = (task['entries'] as List? ?? []).cast<Map>();
    final existing =
        task.isNotEmpty && (widget.ids.isEmpty || inspecting || launched);
    final conflict = !existing && task.isNotEmpty && task['status'] != 'done';
    final running = task['status'] == 'running';
    final done = task['status'] == 'done';
    final removing = existing
        ? task['removing'] == true
        : widget.operation == BatchPhotoOperation.removeBackground;
    final success = rows.where((r) => r['status'] == 'done').length;
    final skipped = rows.where((r) => r['status'] == 'skipped').length;
    final failures = rows.where((r) => r['status'] == 'failed').toList();
    final total = existing ? rows.length : widget.ids.length;
    final controller = ref.read(
      photoTasksProvider(ref.read(databaseProvider)).notifier,
    );
    if (conflict) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '有一个未完成的图片任务',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '已有任务 ${rows.length} 件，本次选择 ${widget.ids.toSet().length} 件。请选择继续原任务，或放弃未完成部分后设置新任务。',
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: Color(0xFF706A62),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => inspecting = true),
                  child: const Text('查看已有任务'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: const Text('放弃未完成的图片处理？'),
                              content: const Text('已经保存的结果会保留，未完成部分不再继续。'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: const Text('取消'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text('放弃并新建'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true && mounted) {
                            await act(controller.discard);
                          }
                        },
                  child: const Text('放弃旧任务，设置本次处理'),
                ),
              ),
              if (error != null)
                Text(error!, style: const TextStyle(color: Color(0xFF995A48))),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .75,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        removing ? '批量移除背景' : '批量图片编辑',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                Text(
                  existing
                      ? done
                            ? '处理结果已保存，原图保留。'
                            : '本任务共 $total 件。关闭面板后，可从进度入口查看。'
                      : '原图保留。开始后可关闭面板，继续使用 App。',
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Color(0xFF706A62),
                  ),
                ),
                const SizedBox(height: 20),
                if (!existing && removing)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '使用 Poof 云端',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      '默认本地；云端会上传照片并消耗额度',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: cloud,
                    onChanged: (value) => setState(() => cloud = value),
                  ),
                if (!existing) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('仅主图'),
                        selected: !allPhotos,
                        onSelected: (_) => setState(() => allPhotos = false),
                      ),
                      ChoiceChip(
                        label: const Text('全部照片'),
                        selected: allPhotos,
                        onSelected: (_) => setState(() => allPhotos = true),
                      ),
                    ],
                  ),
                  if (!removing) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final n in [0, 1, 2, 3])
                          ChoiceChip(
                            label: Text('${n * 90}°'),
                            selected: turns == n,
                            onSelected: (_) => setState(() => turns = n),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('水平翻转'),
                          selected: flipX,
                          onSelected: (v) => setState(() => flipX = v),
                        ),
                        FilterChip(
                          label: const Text('垂直翻转'),
                          selected: flipY,
                          onSelected: (v) => setState(() => flipY = v),
                        ),
                      ],
                    ),
                  ],
                ] else ...[
                  Text(
                    '成功 $success 件 · 失败 ${failures.length} 件 · 无照片跳过 $skipped 件',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: total == 0 ? 0 : (success + skipped) / total,
                    minHeight: 3,
                    color: const Color(0xFF80735E),
                    backgroundColor: const Color(0xFFEAE5DC),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    running
                        ? '正在处理，可收起面板'
                        : done
                        ? '处理完成'
                        : '已暂停，进度已暂存',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF706A62),
                    ),
                  ),
                  if (!done) const SizedBox(height: 8),
                  if (!done)
                    const Text(
                      '可暂停并保留进度，已进入保存步骤的单品会先完成保存。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: Color(0xFF706A62),
                      ),
                    ),
                  if (task['runtime'] == 'limited')
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        '此设备仅支持有限后台时间；系统中断时自动暂存。',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF706A62),
                        ),
                      ),
                    ),
                  for (final row in failures)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        '${row['name'] ?? '单品'}：${row['error']}',
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: Color(0xFF995A48),
                        ),
                      ),
                    ),
                ],
                if (existing && !running && removing && task['cloud'] != true)
                  TextButton(
                    onPressed: () async {
                      final confirmed = await chooseCutout(
                        context,
                        localFailed: true,
                      );
                      if (confirmed == true && mounted) {
                        await act(() => controller.retryWithCloud(all: done));
                      }
                    },
                    child: Text(done ? '效果不满意？用原图尝试云端处理' : '未完成项改用云端处理'),
                  ),
                if (error != null || value.hasError || task['error'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error ?? task['error']?.toString() ?? '暂存读取失败，请稍后重试',
                      style: const TextStyle(
                        color: Color(0xFF995A48),
                        fontSize: 13,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$total 件衣物',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF706A62),
                        ),
                      ),
                    ),
                    if (existing && !running)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => act(() async {
                                await controller.clear();
                                if (context.mounted) Navigator.pop(context);
                              }),
                        child: const Text('清除任务'),
                      ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed:
                          busy ||
                              value.isLoading ||
                              value.hasError ||
                              (!existing &&
                                  !removing &&
                                  turns == 0 &&
                                  !flipX &&
                                  !flipY)
                          ? null
                          : () {
                              if (existing) {
                                if (running) {
                                  act(controller.pause);
                                } else if (done) {
                                  Navigator.pop(context);
                                } else {
                                  unawaited(controller.resume());
                                }
                              } else if (total > 0) {
                                act(() async {
                                  await controller.start(
                                    scope: widget.scope,
                                    ids: widget.ids,
                                    removing: removing,
                                    allPhotos: allPhotos,
                                    cloud: cloud,
                                    turns: turns,
                                    flipX: flipX,
                                    flipY: flipY,
                                  );
                                  if (mounted) setState(() => launched = true);
                                });
                              }
                            },
                      child: Text(
                        existing
                            ? running
                                  ? '暂停任务'
                                  : done
                                  ? '完成'
                                  : '继续未完成'
                            : '开始处理',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Permanent, small re-entry point. Hiding a sheet never hides the task itself.
class PhotoTaskBanner extends ConsumerWidget {
  const PhotoTaskBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task =
        ref.watch(photoTasksProvider(ref.watch(databaseProvider))).value ?? {};
    if (task.isEmpty ||
        (task['status'] == 'done' && task['notice_dismissed'] == true)) {
      return const SizedBox.shrink();
    }
    final rows = (task['entries'] as List).cast<Map>();
    final done = rows
        .where((e) => e['status'] == 'done' || e['status'] == 'skipped')
        .length;
    return Material(
      color: const Color(0xFFF0ECE4),
      child: InkWell(
        onTap: () => showBatchPhotoSheet(context, ref),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const Icon(
                Icons.photo_library_outlined,
                size: 16,
                color: Color(0xFF796C59),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '图片处理 $done/${rows.length} · ${task['status'] == 'running'
                      ? '进行中'
                      : task['status'] == 'done'
                      ? '已完成'
                      : '已暂停'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF655E53),
                  ),
                ),
              ),
              if (task['status'] == 'done')
                IconButton(
                  tooltip: '关闭处理完成提示',
                  icon: const Icon(
                    Icons.close,
                    size: 17,
                    color: Color(0xFF796C59),
                  ),
                  constraints: const BoxConstraints(
                    minHeight: 28,
                    minWidth: 32,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => ref
                      .read(
                        photoTasksProvider(ref.read(databaseProvider)).notifier,
                      )
                      .dismissCompletion()
                      .catchError((Object _) {}),
                ),
              if (task['status'] != 'done')
                const Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: Color(0xFF796C59),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
