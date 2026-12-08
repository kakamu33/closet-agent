import '../widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../widgets/item_image.dart';
import '../widgets/text_entry_dialog.dart';
import 'ai_photo_tasks.dart';
import 'photo_preview.dart';

Future<void> showAiPhotoSheet(
  BuildContext context, {
  String? scope,
  Future<void> Function(String, String)? apply,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: const Color(0xFFFCFBF8),
  builder: (_) => _AiPhotoSheet(scope: scope, apply: apply),
);

Future<void> startAiPhotoEdit(
  BuildContext context,
  WidgetRef ref, {
  required String scope,
  required List<Map<String, String>> photos,
  Future<void> Function(String, String)? apply,
  Future<void> Function()? beforeStart,
}) async {
  if (photos.isEmpty) return;
  final database = ref.read(databaseProvider);
  final prompt = await showTextEntryDialog(
    context,
    title: '你想怎样修正照片？',
    description: '将处理所选 ${photos.length} 张照片，确认结果后才应用，原图保留。',
    minLines: 3,
    maxLines: 6,
    confirmLabel: '开始修图',
    hint: '例如：实物是天蓝色，请校正偏色并保留纹理',
    suggestion: '实物是天蓝色，请校正偏色并保留纹理',
    maxLength: 1000,
  );
  if (prompt == null || prompt.trim().isEmpty || !context.mounted) return;
  try {
    await beforeStart?.call();
    if (!context.mounted) return;
    if (!identical(ref.read(databaseProvider), database)) {
      throw StateError('账号已变化，请重新选择照片');
    }
    await ref
        .read(aiPhotoTasksProvider(ref.read(databaseProvider)).notifier)
        .enqueue(scope: scope, photos: photos, prompt: prompt);
    if (context.mounted) {
      await showAiPhotoSheet(context, scope: scope, apply: apply);
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(AppNotice(message: error.toString()));
    }
  }
}

class AiPhotoEntry extends ConsumerWidget {
  const AiPhotoEntry({
    super.key,
    required this.scope,
    required this.photos,
    this.apply,
    this.beforeStart,
    this.enabled = true,
  });
  final bool enabled;
  final Future<void> Function()? beforeStart;
  final String scope;
  final List<Map<String, String>> photos;
  final Future<void> Function(String, String)? apply;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(aiPhotoTasksProvider(ref.watch(databaseProvider)));
    return TextButton.icon(
      icon: const Icon(Icons.auto_fix_high_outlined, size: 17),
      label: const Text('AI 修图'),
      onPressed: !enabled || photos.isEmpty
          ? null
          : () => startAiPhotoEdit(
              context,
              ref,
              scope: scope,
              photos: photos,
              apply: apply,
              beforeStart: beforeStart,
            ),
    );
  }
}

class AiPhotoTaskBanner extends ConsumerWidget {
  const AiPhotoTaskBanner({super.key, this.scope, this.apply});
  final String? scope;
  final Future<void> Function(String, String)? apply;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all =
        ref.watch(aiPhotoTasksProvider(ref.watch(databaseProvider))).value ??
        [];
    final rows = all
        .where((r) => scope == null || r['scope'] == scope)
        .toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final ready = rows.where((r) => r['status'] == 'ready').length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: const Color(0xFFEDEAE3),
        borderRadius: BorderRadius.circular(10),
        child: ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: const Icon(Icons.auto_fix_high_outlined, size: 18),
          title: Text(
            ready > 0 ? 'AI 修图 · $ready 张待确认' : 'AI 修图 · ${rows.length} 张任务',
            style: const TextStyle(fontSize: 12),
          ),
          trailing: const Icon(Icons.chevron_right, size: 17),
          onTap: () => showAiPhotoSheet(context, scope: scope, apply: apply),
        ),
      ),
    );
  }
}

class _AiPhotoSheet extends ConsumerStatefulWidget {
  const _AiPhotoSheet({this.scope, this.apply});
  final String? scope;
  final Future<void> Function(String, String)? apply;
  @override
  ConsumerState<_AiPhotoSheet> createState() => _AiPhotoSheetState();
}

class _AiPhotoSheetState extends ConsumerState<_AiPhotoSheet> {
  String? error;
  bool busy = false;
  bool canApply(Map<String, Object?> row) =>
      row['scope'] == 'batch' ||
      row['scope'] == 'wardrobe' ||
      row['scope'] == 'item/${row['target']}' ||
      (widget.scope == row['scope'] && widget.apply != null);
  Future<void> act(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> acceptRows(
    AiPhotoTasks controller,
    List<Map<String, Object?>> rows,
  ) async {
    // Apply only the snapshot explicitly confirmed by the user. New results wait.
    for (final row in rows) {
      await controller.accept(
        row['id'] as String,
        apply: widget.scope == row['scope'] ? widget.apply : null,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = aiPhotoTasksProvider(ref.watch(databaseProvider));
    final rows = (ref.watch(provider).value ?? [])
        .where((r) => widget.scope == null || r['scope'] == widget.scope)
        .toList();
    final controller = ref.read(provider.notifier);
    final ready = rows
        .where((r) => r['status'] == 'ready' && canApply(r))
        .toList();
    final running = rows.any(
      (r) => ['pending', 'running'].contains(r['status']),
    );
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '修图工作台',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1ECE4),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      leading: const Icon(
                        Icons.info_outline_rounded,
                        size: 17,
                        color: Color(0xFF92745B),
                      ),
                      title: Text(
                        rows.isEmpty
                            ? '没有待处理的照片'
                            : '${rows.length} 张照片 · ${ready.length} 张可采用',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF706052),
                        ),
                      ),
                      children: const [
                        Text(
                          '照片按顺序处理，关闭面板不影响当前任务。结果只在你采用后更新，原图保留。采用全部仅应用当前已完成的结果；未完成或失败的任务不会一并应用。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.6,
                            color: Color(0xFF81766A),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        error!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFAA514A),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('暂无待处理的修图'))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      itemCount: rows.length,
                      separatorBuilder: (_, index) =>
                          const SizedBox(height: 12),
                      itemBuilder: (context, index) =>
                          _card(rows[index], controller, index),
                    ),
            ),
            if (running || ready.isNotEmpty)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFE8E4DE))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: running
                          ? TextButton(
                              onPressed: busy
                                  ? null
                                  : () => act(controller.pause),
                              child: const Text('暂停处理'),
                            )
                          : Text(
                              '${ready.length} 张待确认',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF706A62),
                              ),
                            ),
                    ),
                    if (ready.length > 1)
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => act(() => acceptRows(controller, ready)),
                        child: Text(busy ? '正在应用…' : '采用全部 ${ready.length} 张'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(Map<String, Object?> row, AiPhotoTasks controller, int index) {
    final status = row['status'];
    final ready = status == 'ready';
    final label = switch (status) {
      'ready' => '待确认',
      'running' => '处理中',
      'pending' => '排队中',
      'failed' => '未完成',
      _ => '已暂停',
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE9E5DF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 48,
                height: 56,
                child: ItemImage(
                  path: row['source'] as String?,
                  radius: 10,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row['name'] as String? ?? '衣物照片',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      row['prompt'] as String,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: Color(0xFF81766A),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: ready
                      ? const Color(0xFFEDF1E8)
                      : const Color(0xFFF2EFEA),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    color: ready
                        ? const Color(0xFF66755E)
                        : const Color(0xFF81766A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (ready)
            Stack(
              alignment: Alignment.center,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _preview('原图', row['source'] as String)),
                    const SizedBox(width: 12),
                    Expanded(child: _preview('修图结果', row['output'] as String)),
                  ],
                ),
                IgnorePointer(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFCFBF8),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFEAE3D9)),
                    ),
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      size: 17,
                      color: Color(0xFF92745B),
                    ),
                  ),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F4EF),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (status == 'running')
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: Color(0xFF927052),
                        ),
                      ),
                    )
                  else
                    Icon(
                      status == 'failed'
                          ? Icons.error_outline_rounded
                          : Icons.schedule_rounded,
                      size: 16,
                      color: const Color(0xFF927052),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status == 'failed'
                          ? row['error'] as String? ?? '处理失败，请重试'
                          : status == 'running'
                          ? '正在修正照片，完成后可预览对比'
                          : status == 'pending'
                          ? '将按顺序处理，无需停留等待'
                          : '任务已保留，点击重试继续',
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: Color(0xFF81766A),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (ready && !canApply(row))
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                '请回到对应单品录入页确认使用',
                style: TextStyle(fontSize: 12, color: Color(0xFF777166)),
              ),
            ),
          if (ready)
            Container(
              margin: const EdgeInsets.only(top: 16, bottom: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFAF6EF),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 17,
                    color: Color(0xFFAA8759),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '采用前，确认颜色与实物一致，印花和纹理未被改变。点击图片可放大、保存。',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: Color(0xFF887561),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: ready
                      ? (constraints.maxWidth - 10) / 2
                      : constraints.maxWidth,
                  child: OutlinedButton(
                    onPressed: busy
                        ? null
                        : () =>
                              act(() => controller.remove(row['id'] as String)),
                    style: _secondaryStyle(),
                    child: Text(status == 'running' ? '取消此张' : '放弃'),
                  ),
                ),
                if (ready)
                  SizedBox(
                    width: (constraints.maxWidth - 10) / 2,
                    child: OutlinedButton(
                      onPressed: busy ? null : () => _revise(row, controller),
                      style: _secondaryStyle(),
                      child: const Text('重新调整'),
                    ),
                  ),
                if (['failed', 'paused'].contains(status))
                  SizedBox(
                    width: constraints.maxWidth,
                    child: OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => act(
                              () => controller.retry(row['id'] as String),
                            ),
                      style: _secondaryStyle(),
                      child: const Text('重试'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (ready && canApply(row))
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () => act(() => acceptRows(controller, [row])),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF927052),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(23),
                  ),
                ),
                child: const Text('采用结果'),
              ),
            ),
        ],
      ),
    );
  }

  ButtonStyle _secondaryStyle() => OutlinedButton.styleFrom(
    foregroundColor: const Color(0xFF806C59),
    side: const BorderSide(color: Color(0xFFD8CEC2)),
    minimumSize: const Size(0, 42),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    textStyle: const TextStyle(fontFamily: 'SourceHanSansCN', fontSize: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
  );

  Widget _preview(String title, String path) => Column(
    children: [
      AspectRatio(
        aspectRatio: .72,
        child: GestureDetector(
          onTap: () => showPhotoPreview(context, path: path, title: title),
          child: ItemImage(
            path: path,
            fit: BoxFit.contain,
            radius: 12,
            backgroundColor: title == '原图'
                ? const Color(0xFFF3F0EC)
                : const Color(0xFFF1F2F4),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        title,
        style: const TextStyle(fontSize: 11, color: Color(0xFF8A8379)),
      ),
    ],
  );
  Future<void> _revise(
    Map<String, Object?> row,
    AiPhotoTasks controller,
  ) async {
    final prompt = await showTextEntryDialog(
      context,
      title: '重新调整照片',
      minLines: 3,
      maxLines: 6,
      confirmLabel: '开始修图',
      initial: row['prompt'] as String,
      maxLength: 1000,
    );
    if (prompt != null && mounted) {
      await act(() => controller.revise(row['id'] as String, prompt));
    }
  }
}
