import '../../../core/media/image_tasks_banner.dart';
import '../../../core/media/ai_photo_sheet.dart';
import '../recognition/recognition_controller.dart';
import 'draft_categories.dart';
import '../../../core/media/batch_photo_processor.dart';
import '../../../core/media/batch_photo_sheet.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/providers.dart';
import '../../../core/widgets/selection_mark.dart';
import 'batch_draft_row.dart';
import 'batch_field_pickers.dart';
import 'batch_draft.dart';
import 'batch_import_controller.dart';

class BatchImportScreen extends ConsumerStatefulWidget {
  const BatchImportScreen({super.key});
  @override
  ConsumerState<BatchImportScreen> createState() => _BatchImportScreenState();
}

class _BatchImportScreenState extends ConsumerState<BatchImportScreen> {
  final _selected = <String>{};
  bool _working = false;
  String? _error;
  Timer? _noticeTimer;
  String? _notice;
  VoidCallback? _undo;
  bool _allowExit = false;
  bool _leaving = false;
  Set<String>? _completionBaseline;
  Object? _baselineDatabase;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }

  void _dismissNotice() {
    _noticeTimer?.cancel();
    if (mounted) {
      setState(() {
        _notice = null;
        _undo = null;
      });
    }
  }

  void _showNotice(String message, VoidCallback undo) {
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _undo = undo;
    });
    _noticeTimer = Timer(const Duration(seconds: 5), _dismissNotice);
  }

  Future<void> _leave() async {
    if (_working || _leaving) return;
    _leaving = true;
    try {
      await ref.read(batchImportProvider.notifier).flush();
      if (!mounted) return;
      setState(() => _allowExit = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } catch (error) {
      if (mounted) setState(() => _error = '草稿尚未保存，请重试：$error');
    } finally {
      _leaving = false;
    }
  }

  Future<void> _batchPhotos(BatchPhotoOperation operation) async {
    final ids = _selected.toList();
    if (_working || ids.isEmpty) return;
    await _perform(
      () => showBatchPhotoSheet(
        context,
        ref,
        ids: ids,
        operation: operation,
        scope: 'batch',
      ),
    );
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _background(Future<void> operation) {
    unawaited(
      operation.catchError((Object error) {
        if (mounted) setState(() => _error = '草稿保存失败：$error');
      }),
    );
  }

  Future<void> _addPhotos() async {
    final controller = ref.read(batchImportProvider.notifier);
    await _perform(() async {
      final photos = await ImagePicker().pickMultiImage(
        imageQuality: 75,
        maxWidth: 1280,
        requestFullMetadata: false,
        limit: 100,
      );
      if (photos.isEmpty || !mounted) return;
      await controller.addPhotos(photos);
    });
  }

  Future<void> _bulkEdit(List<BatchDraft> rows) async {
    FocusScope.of(context).unfocus();
    final ids = Set<String>.of(_selected);
    if (ids.isEmpty) return;
    final controller = ref.read(batchImportProvider.notifier);
    final tags = mergeDraftCategories(
      ref.read(wardrobeTagsProvider).value ?? [],
      ref.read(draftCategoriesProvider('batch')).value ?? [],
    );
    String? name;
    String? color;
    String? brand;
    List<String>? categoryIds;
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFCFBF8),
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              20 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '编辑已选 ${ids.length} 件',
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '只更改你选择的属性，其他信息保留。',
                  style: TextStyle(fontSize: 13, color: Color(0xFF706A62)),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('名称'),
                  trailing: SizedBox(
                    width: 150,
                    child: Text(
                      name ?? '不修改',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onTap: () async {
                    final value = await editBatchText(
                      context,
                      '批量设置名称',
                      name ?? '',
                      60,
                    );
                    if (value != null && value.isNotEmpty) {
                      update(() => name = value);
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('分类'),
                  trailing: _BatchFieldValue(
                    categoryIds == null
                        ? '不修改'
                        : batchTagLabel(
                            categoryIds!,
                            mergeDraftCategories(
                              ref.read(wardrobeTagsProvider).value ?? [],
                              ref
                                      .read(draftCategoriesProvider('batch'))
                                      .value ??
                                  [],
                            ),
                          ),
                  ),
                  onTap: () async {
                    final result = await pickBatchTags(
                      context,
                      tags,
                      categoryIds ?? [],
                    );
                    if (result != null) update(() => categoryIds = result);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('颜色'),
                  trailing: _BatchFieldValue(
                    color == null
                        ? '不修改'
                        : color!.isEmpty
                        ? '清除颜色'
                        : color!,
                  ),
                  onTap: () async {
                    final value = await pickBatchColor(context, color ?? '');
                    if (value != null) update(() => color = value);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('品牌'),
                  trailing: _BatchFieldValue(
                    brand == null
                        ? '不修改'
                        : brand!.isEmpty
                        ? '清除品牌'
                        : brand!,
                  ),
                  onTap: () async {
                    final value = await editBatchText(
                      context,
                      '设置品牌',
                      brand ?? '',
                      60,
                    );
                    if (value != null) update(() => brand = value);
                  },
                ),
                const Text(
                  '应用后将覆盖已选衣物对应属性。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF706A62)),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed:
                        name == null &&
                            color == null &&
                            brand == null &&
                            categoryIds == null
                        ? null
                        : () => Navigator.pop(context, true),
                    child: Text('应用到 ${ids.length} 件'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (apply != true || !mounted) return;
    final previous = {
      for (final row in rows.where((row) => ids.contains(row.item.id)))
        row.item.id: row.item,
    };
    await _perform(
      () => controller.updateFields(
        ids,
        name: name,
        color: color,
        brand: brand,
        tagIds: categoryIds,
      ),
    );
    if (mounted && _error == null) {
      _showNotice(
        '已更新 ${ids.length} 件',
        () => _background(controller.edit(previous)),
      );
    }
  }

  Future<void> _remove(Set<String> ids) async {
    final controller = ref.read(batchImportProvider.notifier);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('移除 ${ids.length} 件草稿？'),
        content: const Text('仅移出本次录入，不影响衣橱中的已有衣物。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _perform(() => controller.remove(ids));
    if (mounted) setState(() => _selected.removeAll(ids));
  }

  @override
  Widget build(BuildContext context) {
    final drafts = ref.watch(batchImportProvider);
    final recognitionJobs = ref.watch(recognitionProvider).value ?? {};
    final tags = mergeDraftCategories(
      ref.watch(wardrobeTagsProvider).value ?? [],
      ref.watch(draftCategoriesProvider('batch')).value ?? [],
    );
    ref.listen(authSessionProvider.select((state) => state.value?.id), (
      previous,
      next,
    ) {
      if (previous != next && mounted) {
        setState(() => _allowExit = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop();
        });
      }
    });
    return PopScope(
      canPop: _allowExit,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF7F5F1),
        appBar: AppBar(
          title: const Text(
            '批量录入',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
          ),
          actions: [
            TextButton(
              onPressed: _working || !drafts.hasValue ? null : _addPhotos,
              child: const Text('添加照片'),
            ),
          ],
        ),
        body: drafts.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () => ref.invalidate(batchImportProvider),
              child: const Text('草稿读取失败，点击重试'),
            ),
          ),
          data: (allRows) {
            final database = ref.read(databaseProvider);
            if (!identical(_baselineDatabase, database)) {
              _baselineDatabase = database;
              _completionBaseline = null;
            }
            _completionBaseline ??= allRows
                .where((row) => row.submitted)
                .map((row) => row.mutationId)
                .toSet();
            final rows = allRows.where((row) => !row.submitted).toList();
            final submitted = allRows
                .where(
                  (row) =>
                      row.submitted &&
                      !_completionBaseline!.contains(row.mutationId),
                )
                .length;
            final ids = rows
                .where((row) => !row.committing)
                .map((row) => row.item.id)
                .toSet();
            final selected = _selected.intersection(ids);
            final submitting = selected.isEmpty
                ? rows
                : rows.where((row) => selected.contains(row.item.id)).toList();
            final unnamed = submitting
                .where((row) => row.item.name.trim().isEmpty)
                .length;
            return SafeArea(
              child: Column(
                children: [
                  const ImageTasksBanner(scope: 'batch'),
                  if (submitted > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '本次已录入 $submitted 件',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF6E665D),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _working
                                ? null
                                : () => _perform(
                                    () => ref
                                        .read(batchImportProvider.notifier)
                                        .clearSubmitted(),
                                  ),
                            child: const Text('收起'),
                          ),
                        ],
                      ),
                    ),
                  if (rows.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '待录入 ${rows.length} 件',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF706A62),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          SelectionToggle(
                            selected:
                                ids.isNotEmpty && selected.length == ids.length,
                            label: '全选草稿',
                            onChanged: _working
                                ? null
                                : () => setState(() {
                                    final all =
                                        ids.isNotEmpty &&
                                        selected.length == ids.length;
                                    _selected.clear();
                                    if (!all) _selected.addAll(ids);
                                  }),
                          ),
                          Expanded(
                            child: Text(
                              selected.isEmpty
                                  ? '全选'
                                  : '已选 ${selected.length} 件',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          TextButton(
                            onPressed: _working || selected.isEmpty
                                ? null
                                : () => _bulkEdit(rows),
                            child: const Text('批量编辑'),
                          ),
                          IconButton(
                            tooltip: '移除已选草稿',
                            onPressed: _working || selected.isEmpty
                                ? null
                                : () => _remove(selected),
                            icon: const Icon(Icons.delete_outline, size: 20),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (selected.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        shape: const Border(),
                        collapsedShape: const Border(),
                        title: const Text(
                          '图片处理',
                          style: TextStyle(fontSize: 13),
                        ),
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: _working
                                    ? null
                                    : () => _batchPhotos(
                                        BatchPhotoOperation.removeBackground,
                                      ),
                                icon: const Icon(
                                  Icons.layers_clear_outlined,
                                  size: 17,
                                ),
                                label: const Text('移除背景'),
                              ),
                              AiPhotoEntry(
                                scope: 'batch',
                                enabled: !_working,
                                photos: [
                                  for (final row in rows)
                                    if (selected.contains(row.item.id) &&
                                        row.item.imagePath != null)
                                      {
                                        'id': row.item.id,
                                        'name': row.item.name,
                                        'path': row.item.imagePath!,
                                      },
                                ],
                              ),
                              TextButton.icon(
                                onPressed: _working
                                    ? null
                                    : () => _batchPhotos(
                                        BatchPhotoOperation.transform,
                                      ),
                                icon: const Icon(Icons.crop_rotate, size: 17),
                                label: const Text('图片编辑'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.photo_library_outlined,
                                    size: 36,
                                    color: Color(0xFF99836E),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    submitted > 0 ? '本次录入完成' : '一次整理，多件入橱',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    '从相册选择照片，一张对应一件衣物。\n草稿自动保留在当前账号的这台设备上。',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.7,
                                      color: Color(0xFF706A62),
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  FilledButton.icon(
                                    onPressed: _working ? null : _addPhotos,
                                    icon: const Icon(
                                      Icons.add_photo_alternate_outlined,
                                      size: 19,
                                    ),
                                    label: const Text('从相册选择'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 0),
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              return BatchDraftRow(
                                key: ValueKey(row.item.id),
                                draft: row,
                                onRetrySave: _working
                                    ? null
                                    : () => _perform(
                                        () => ref
                                            .read(batchImportProvider.notifier)
                                            .submit(ids: {row.item.id}),
                                      ),
                                onFact: _working || row.committing
                                    ? null
                                    : (field, value) => ref
                                          .read(batchImportProvider.notifier)
                                          .editFact(row.item.id, field, value),
                                recognition:
                                    recognitionJobs['batch/${row.item.id}'],
                                onRetryRecognition: () => ref
                                    .read(recognitionProvider.notifier)
                                    .retry('batch', row.item.id),
                                selected: selected.contains(row.item.id),
                                enabled: !_working && !row.committing,
                                category: batchTagLabel(row.item.tagIds, tags),
                                onSelect: (value) => setState(
                                  () => value
                                      ? _selected.add(row.item.id)
                                      : _selected.remove(row.item.id),
                                ),
                                onName: (value) => _background(
                                  ref
                                      .read(batchImportProvider.notifier)
                                      .updateFields({row.item.id}, name: value),
                                ),
                                onCategory: () async {
                                  final controller = ref.read(
                                    batchImportProvider.notifier,
                                  );
                                  final value = await pickBatchTags(
                                    context,
                                    tags,
                                    row.item.tagIds,
                                  );
                                  if (value != null && mounted) {
                                    await _perform(
                                      () => controller.updateFields({
                                        row.item.id,
                                      }, tagIds: value),
                                    );
                                  }
                                },
                                onColor: () async {
                                  final controller = ref.read(
                                    batchImportProvider.notifier,
                                  );
                                  final value = await pickBatchColor(
                                    context,
                                    row.item.color ?? '',
                                  );
                                  if (value != null && mounted) {
                                    await _perform(
                                      () => controller.updateFields({
                                        row.item.id,
                                      }, color: value),
                                    );
                                  }
                                },
                                onRestorePhoto:
                                    row.item.details.originals[row
                                            .item
                                            .imagePath] ==
                                        null
                                    ? null
                                    : () async {
                                        final controller = ref.read(
                                          batchImportProvider.notifier,
                                        );
                                        await _perform(() async {
                                          final path = row.item.imagePath!;
                                          final original =
                                              row.item.details.originals[path]!;
                                          final originals = {
                                            ...row.item.details.originals,
                                          }..remove(path);
                                          await controller.edit({
                                            row.item.id: row.item.copyWith(
                                              imagePaths: row.item.imagePaths
                                                  .map(
                                                    (photo) => photo == path
                                                        ? original
                                                        : photo,
                                                  )
                                                  .toList(),
                                              details: row.item.details
                                                  .copyWith(
                                                    originals: originals,
                                                  ),
                                            ),
                                          });
                                        });
                                      },
                                onRemove: () => _remove({row.item.id}),
                              );
                            },
                          ),
                  ),
                  if (_notice != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _notice!,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              final undo = _undo;
                              _dismissNotice();
                              undo?.call();
                            },
                            child: const Text('撤销'),
                          ),
                          IconButton(
                            tooltip: '关闭提示',
                            onPressed: _dismissNotice,
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                    child: Text(
                      '照片上传后 AI 自动补充空白属性；可先录入已检查的衣物。',
                      style: TextStyle(fontSize: 11, color: Color(0xFF706A62)),
                    ),
                  ),
                  if (_working) const LinearProgressIndicator(minHeight: 2),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  if (rows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _working
                                  ? '正在保存，请稍候…'
                                  : unnamed > 0
                                  ? '还有 $unnamed 件需要命名'
                                  : '草稿自动保存',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF706A62),
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: _working || unnamed > 0
                                ? null
                                : () {
                                    FocusScope.of(context).unfocus();
                                    _perform(
                                      () => ref
                                          .read(batchImportProvider.notifier)
                                          .submit(
                                            ids: submitting
                                                .map((row) => row.item.id)
                                                .toSet(),
                                          ),
                                    );
                                  },
                            child: Text('录入 ${submitting.length} 件'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BatchFieldValue extends StatelessWidget {
  const _BatchFieldValue(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: MediaQuery.sizeOf(context).width * .45,
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
    ),
  );
}
