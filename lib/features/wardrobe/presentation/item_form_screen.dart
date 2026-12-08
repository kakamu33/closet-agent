import '../batch/batch_color_palette.dart';
import '../../../core/widgets/detail_photo_gallery.dart';
import '../../../core/widgets/app_notice.dart';
import '../../../core/media/ai_photo_sheet.dart';
import '../../../core/media/cutout_choice.dart';
import '../../../core/widgets/app_field.dart';
import '../domain/item_edit.dart';
import '../application/item_draft_repository.dart';
import '../recognition/recognition_facts.dart';
import '../recognition/recognition_controller.dart';
import '../recognition/recognition_merge.dart';
import 'dart:async';
import '../batch/draft_categories.dart';
import '../../../core/widgets/category_picker.dart';
import '../../../core/media/photo_editor.dart';
import '../domain/item_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/providers.dart';
import '../../../core/media/image_draft.dart';
import '../../../core/media/photo_picker.dart';
import '../../../core/widgets/item_image.dart';
import '../data/background_removal_service.dart';
import '../domain/wardrobe_item.dart';
import '../domain/wardrobe_tag.dart';
import '../domain/category_selection.dart';

class ItemFormScreen extends ConsumerStatefulWidget {
  const ItemFormScreen({super.key, this.item});
  final WardrobeItem? item;

  @override
  ConsumerState<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends ConsumerState<ItemFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.item?.name);
  late final _brand = TextEditingController(text: widget.item?.brand);
  late final _color = TextEditingController(text: widget.item?.color);
  late final _price = TextEditingController(
    text: widget.item?.price?.toString() ?? '',
  );
  late final _notes = TextEditingController(text: widget.item?.notes);
  late String _currency = widget.item?.currency ?? 'CNY';
  late final List<String> _photos = [...?widget.item?.imagePaths];
  late final Set<String> _tagIds = {...?widget.item?.tagIds};
  late String _itemId = widget.item?.id ?? const Uuid().v4();
  late final _size = TextEditingController(text: widget.item?.details.size);
  late final _material = TextEditingController(
    text: widget.item?.details.material,
  );
  late ItemDetails _details = widget.item?.details ?? const ItemDetails();
  var _saving = false;
  var _showNameError = false;
  String? _selectedPhoto;
  final Set<String> _removingBackground = {};

  late final ImageDraft _imageDraft;
  late final _draftDb = ref.read(databaseProvider);
  late final _draftRepository = ref.read(itemDraftRepositoryProvider);
  late WardrobeItem? _editBase = widget.item;
  List<String> _editConflicts = [];
  String? _lastRecognitionRevision;
  bool _restoring = true;
  bool _saved = false;
  bool _disposing = false;
  bool _applyingRecognition = false;
  final Set<String> _touched = {};
  void _fieldChanged(String field) {
    if (!_restoring && !_applyingRecognition) {
      _touched.add(field);
      _details = markRecognitionFieldsManual(_recognitionItem, [field]).details;
    }
    if (!_applyingRecognition) _persistDraft();
  }

  WardrobeItem get _recognitionItem => WardrobeItem(
    id: _itemId,
    tagIds: _tagIds.toList(),
    name: _name.text,
    color: _color.text,
    imagePaths: List.of(_photos),
    createdAt: widget.item?.createdAt ?? DateTime.now(),
    updatedAt: DateTime.now(),
    details: _details.copyWith(size: _size.text, material: _material.text),
  );

  WardrobeItem get _formItem => WardrobeItem(
    id: _itemId,
    name: _name.text.trim(),
    imagePaths: List.of(_photos),
    tagIds: _tagIds.toList(),
    brand: _brand.text.trim(),
    color: _color.text.trim(),
    notes: _notes.text.trim(),
    currency: _currency,
    price: double.tryParse(_price.text.trim()),
    details: _details.copyWith(
      size: _size.text.trim(),
      material: _material.text.trim(),
    ),
    syncVersion: _editBase?.syncVersion ?? 0,
    createdAt: widget.item?.createdAt ?? DateTime.now(),
    updatedAt: DateTime.now(),
  );
  void _installItem(WardrobeItem item) {
    final wasApplying = _applyingRecognition;
    _applyingRecognition = true;
    _name.text = item.name;
    _brand.text = item.brand ?? '';
    _color.text = item.color ?? '';
    _notes.text = item.notes ?? '';
    _price.text = item.price?.toString() ?? '';
    _currency = item.currency;
    _size.text = item.details.size ?? '';
    _material.text = item.details.material ?? '';
    _photos
      ..clear()
      ..addAll(item.imagePaths);
    _tagIds
      ..clear()
      ..addAll(item.tagIds);
    _details = item.details;
    _applyingRecognition = wasApplying;
  }

  Future<void> _applyRecognition(Map<String, Object?>? job) async {
    if (_restoring ||
        _saved ||
        _saving ||
        job?['status'] != 'succeeded' ||
        job?['revision'] != recognitionRevision(_photos)) {
      return;
    }
    final merged = mergeRecognition(
      _recognitionItem,
      Map<String, Object?>.from(job!['result'] as Map? ?? {}),
      _touched,
      categories: mergeDraftCategories(
        ref.read(wardrobeTagsProvider).value ?? [],
        ref.read(draftCategoriesProvider(_draftScope)).value ?? [],
      ),
    );
    _applyingRecognition = true;
    if (_name.text != merged.name) _name.text = merged.name;
    final color = merged.color ?? '';
    if (_color.text != color) _color.text = color;
    _details = merged.details;
    _tagIds
      ..clear()
      ..addAll(merged.tagIds);
    _applyingRecognition = false;
    if (mounted) _updateDraft(() {});
    await _draftRepository.flush(_draftKey);
    if (!mounted || !identical(_draftDb, ref.read(databaseProvider))) return;
    await ref
        .read(recognitionProvider.notifier)
        .applied(_draftScope, _itemId, job['id'] as String);
  }

  String get _draftScope => widget.item == null ? 'single' : 'edit/$_itemId';
  String get _draftKey => 'item_form/$_draftScope';

  Map<String, Object?> _snapshot() => {
    'id': _itemId,
    'name': _name.text,
    'brand': _brand.text,
    'color': _color.text,
    'price': _price.text,
    'notes': _notes.text,
    'size': _size.text,
    'material': _material.text,
    'currency': _currency,
    'photos': List<String>.of(_photos),
    'tags': _tagIds.toList(),
    'details': _details.values,
    'touched_fields': _touched.toList(),
    'base_item': _editBase?.toMap(),
    'conflicts': _editConflicts,
  };

  void _persistDraft() {
    if (_restoring || _saved) return;
    final value = _snapshot();
    final key = _draftKey;
    _imageDraft.preserve([..._photos, ..._details.originals.values]);
    _draftRepository.stage(
      key,
      value,
      onError: (error) {
        if (mounted && !_disposing) _showMessage('草稿暂存失败，请重试保存。');
      },
    );
    if (!_disposing &&
        mounted &&
        !_saving &&
        identical(_draftDb, ref.read(databaseProvider))) {
      final revision = recognitionRevision(_photos);
      if (revision != _lastRecognitionRevision) {
        _lastRecognitionRevision = revision;
        final scope = _draftScope;
        unawaited(
          () async {
            await _draftRepository.flush(key);
            if (mounted &&
                !_disposing &&
                !_saved &&
                revision == recognitionRevision(_photos) &&
                identical(_draftDb, ref.read(databaseProvider))) {
              await ref
                  .read(recognitionProvider.notifier)
                  .ensure(scope, _recognitionItem, Set.of(_touched));
            }
          }().catchError((Object _) {}),
        );
      }
    }
  }

  Future<void> _restoreDraft() async {
    try {
      final value = await _draftRepository.read(_draftKey);
      if (!mounted || !identical(_draftDb, ref.read(databaseProvider))) return;
      if (value != null && value['id'] != null) {
        _itemId = value['id'] as String;
        for (final entry in {
          'name': _name,
          'brand': _brand,
          'color': _color,
          'price': _price,
          'notes': _notes,
          'size': _size,
          'material': _material,
        }.entries) {
          entry.value.text = value[entry.key] as String? ?? '';
        }
        _touched.addAll(
          (value['touched_fields'] as List? ?? []).cast<String>(),
        );
        _currency = value['currency'] as String? ?? 'CNY';
        _photos
          ..clear()
          ..addAll((value['photos'] as List).cast<String>());
        _tagIds
          ..clear()
          ..addAll((value['tags'] as List).cast<String>());
        _details = ItemDetails(
          Map<String, Object?>.from(value['details'] as Map),
        );
        _editConflicts = (value['conflicts'] as List? ?? []).cast<String>();
        if (widget.item != null) {
          final raw = value['base_item'];
          if (raw is Map) {
            final base = WardrobeItem.fromMap(Map<String, Object?>.from(raw));
            final merged = mergeItemEdit(base, _formItem, widget.item!);
            _installItem(merged.item);
            _editConflicts = {..._editConflicts, ...merged.conflicts}.toList();
          } else {
            // Legacy drafts have no reliable baseline: never silently bless old
            // contents with the latest server version.
            _editConflicts = ['旧草稿缺少版本信息'];
          }
          _editBase = widget.item;
        }
      }
    } catch (_) {
      _saved = true; // Do not overwrite a draft that could not be read.
      if (mounted) _showMessage('草稿读取失败，请返回后重试。');
    } finally {
      _restoring = false;
      if (mounted) {
        _updateDraft(() {});
        final jobs = await ref.read(recognitionProvider.future);
        if (mounted) await _applyRecognition(jobs['$_draftScope/$_itemId']);
      }
    }
  }

  void _updateDraft(VoidCallback fn) {
    setState(fn);
    _persistDraft();
  }

  @override
  void initState() {
    super.initState();
    _imageDraft = ImageDraft(delete: ref.read(imageStoreProvider).delete);
    for (final entry in {
      'name': _name,
      'brand': _brand,
      'color': _color,
      'price': _price,
      'notes': _notes,
      'size': _size,
      'material': _material,
    }.entries) {
      var previousText = entry.value.text;
      entry.value.addListener(() {
        final text = entry.value.text;
        if (text == previousText) return;
        previousText = text;
        _fieldChanged(entry.key);
      });
    }
    unawaited(_restoreDraft());
  }

  @override
  void dispose() {
    _disposing = true;
    _persistDraft();
    unawaited(_draftRepository.flush(_draftKey).catchError((Object _) {}));
    _imageDraft.close();
    _name.dispose();
    _brand.dispose();
    _color.dispose();
    _price.dispose();
    _notes.dispose();
    _size.dispose();
    _material.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    final picked = await pickPhotos(context);
    if (picked.isEmpty || !mounted) return;
    final store = ref.read(imageStoreProvider);
    try {
      for (final image in picked) {
        final path = await store.persist(image);
        _imageDraft.track(path);
        if (mounted) _updateDraft(() => _photos.add(path));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(AppNotice(message: '照片保存失败，请重试。'));
      }
    }
  }

  void _removePhoto(String photo) {
    _updateDraft(() {
      _photos.remove(photo);
      if (_selectedPhoto == photo) _selectedPhoto = null;
      _details = _details.copyWith(
        originals: {..._details.originals}..remove(photo),
      );
    });
  }

  Future<void> _applyAiPhoto(String source, String output) async {
    if (!mounted ||
        _saved ||
        !identical(_draftDb, ref.read(databaseProvider))) {
      throw StateError('请回到原单品草稿确认');
    }
    if (_photos.contains(output)) return;
    if (!_photos.contains(source)) throw StateError('照片已更改，修图结果不会覆盖新照片');
    _imageDraft.track(output);
    _updateDraft(() {
      final originals = {..._details.originals}..remove(source);
      originals[output] = _details.originals[source] ?? source;
      _details = _details.copyWith(originals: originals);
      _photos[_photos.indexOf(source)] = output;
    });
    await _draftRepository.flush(_draftKey);
  }

  Future<void> _editPhoto(String photo) async {
    try {
      final next = await editClothingPhoto(context, ref, photo);
      if (next == null || !mounted) return;
      _imageDraft.track(next);
      _updateDraft(() {
        final originals = {..._details.originals}..remove(photo);
        originals[next] = _details.originals[photo] ?? photo;
        _details = _details.copyWith(originals: originals);
        final index = _photos.indexOf(photo);
        if (index >= 0) _photos[index] = next;
      });
    } catch (_) {
      if (mounted) _showMessage('图片编辑失败，请重试');
    }
  }

  Future<void> _confirmRemoveBackground(String photo) async {
    final cloud = await chooseCutout(context);
    if (cloud != null && mounted) await _removeBackground(photo, cloud: cloud);
  }

  Future<void> _removeBackground(String photo, {bool cloud = false}) async {
    _updateDraft(() => _removingBackground.add(photo));
    try {
      final transparentImage = await ref
          .read(backgroundRemovalServiceProvider)
          .removeBackground(
            imagePath: cloud ? _details.originals[photo] ?? photo : photo,
            cloud: cloud,
          );
      _imageDraft.track(transparentImage);
      if (!mounted) return;
      _updateDraft(() {
        final index = _photos.indexOf(photo);
        if (index >= 0) {
          final originals = {..._details.originals}..remove(photo);
          originals[transparentImage] = _details.originals[photo] ?? photo;
          _details = _details.copyWith(originals: originals);
          _photos[index] = transparentImage;
        }
      });
      _showMessage('已移除背景，透明 PNG 将随单品一起保存。');
    } on BackgroundRemovalException catch (error) {
      if (mounted) {
        _showMessage(error.message);
        if (!cloud) {
          final retry = await chooseCutout(context, localFailed: true);
          if (retry == true && mounted) {
            await _removeBackground(photo, cloud: true);
          }
        }
      }
    } catch (_) {
      if (mounted) _showMessage('抠图失败，请稍后重试。');
    } finally {
      if (mounted) _updateDraft(() => _removingBackground.remove(photo));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(AppNotice(message: message));
  }

  void _toggleTag(String id, List<WardrobeTag> allTags) {
    _touched.add('category_ids');
    _details = markRecognitionFieldsManual(_recognitionItem, [
      'category_ids',
    ]).details;
    final next = toggleCategory(_tagIds, id, allTags);
    if (allTags.where((tag) => tag.isPrimary && next.contains(tag.id)).length >
            WardrobeTag.maxPrimaryTagCount ||
        allTags.where((tag) => !tag.isPrimary && next.contains(tag.id)).length >
            WardrobeTag.maxSecondaryTagCount) {
      _showMessage('所选分类超出数量限制');
      return;
    }
    _updateDraft(() {
      _tagIds
        ..clear()
        ..addAll(next);
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_name.text.trim().isEmpty) {
      _updateDraft(() => _showNameError = true);
      _showMessage('名称为必填项，请填写后再保存。');
      return;
    }
    if (_editConflicts.isNotEmpty) {
      _showMessage('请先确认草稿与最新资料的差异');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    _updateDraft(() => _saving = true);
    try {
      await _draftRepository.flush(_draftKey);
      await ref.read(recognitionProvider.notifier).stop(_draftScope, _itemId);
      final resolvedTags = await ref
          .read(draftCategoriesProvider(_draftScope).notifier)
          .publish(_tagIds.toList());
      if (!mounted || !identical(_draftDb, ref.read(databaseProvider))) {
        throw StateError('账号已切换');
      }
      final item = WardrobeItem(
        details: _details.copyWith(
          size: _size.text.trim(),
          material: _material.text.trim(),
        ),
        syncVersion: _editBase?.syncVersion ?? 0,
        id: _itemId,
        name: _name.text.trim(),
        tagIds: resolvedTags,
        imagePaths: List.of(_photos),
        brand: _brand.text.trim(),
        color: _color.text.trim(),
        notes: _notes.text.trim(),
        currency: _currency,
        price: double.tryParse(_price.text.trim()),
        createdAt: widget.item?.createdAt ?? DateTime.now(),
        updatedAt: DateTime.now(),
      );
      _imageDraft.preserve([
        ...item.imagePaths,
        ...item.details.originals.values,
      ]);
      final controller = ref.read(wardrobeItemsProvider.notifier);
      if (_editBase == null) {
        await controller.save(item);
      } else {
        await controller.saveEdited(_editBase!, item);
      }
      _imageDraft.commit([
        ...item.imagePaths,
        ...item.details.originals.values,
      ]);
      _saved = true;
      await _draftRepository.clear(_draftKey);
      if (mounted && identical(_draftDb, ref.read(databaseProvider))) {
        await ref.read(draftCategoriesProvider(_draftScope).notifier).clear();
        if (mounted) Navigator.pop(context, item);
      }
    } catch (_) {
      if (mounted) _showMessage('保存失败，请稍后重试。');
    } finally {
      if (mounted) _updateDraft(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobs = ref.watch(recognitionProvider).value ?? {};
    final job = jobs['$_draftScope/$_itemId'];
    final recognition = job?['revision'] == recognitionRevision(_photos)
        ? job
        : null;
    final recognitionStatus = recognition?['status'];
    final recognizing = const [
      'pending',
      'uploading',
      'queued',
      'running',
    ].contains(recognitionStatus);
    ref.listen(recognitionProvider, (_, next) {
      final job = next.value?['$_draftScope/$_itemId'];
      if (job?['status'] == 'succeeded') unawaited(_applyRecognition(job));
    });
    final tags = ref.watch(wardrobeTagsProvider);
    final draftTags = ref.watch(draftCategoriesProvider(_draftScope));
    final colors =
        ref.watch(batchColorPaletteProvider).value ?? defaultBatchColors;
    final isFootwear = [...?tags.value, ...?draftTags.value].any(
      (tag) => _tagIds.contains(tag.id) && RegExp(r'鞋|靴').hasMatch(tag.name),
    );
    final selectedPhoto =
        _photos.where((p) => p == _selectedPhoto).firstOrNull ??
        _photos.firstOrNull;
    final photoBusy =
        selectedPhoto != null && _removingBackground.contains(selectedPhoto);
    return Scaffold(
      appBar: AppBar(title: Text(widget.item == null ? '录入单品' : '编辑单品')),
      body: _restoring
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
                children: [
                  AiPhotoTaskBanner(
                    scope: '$_draftKey/$_itemId',
                    apply: _applyAiPhoto,
                  ),
                  if (_editConflicts.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0E7DA),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('草稿与最新资料存在差异，请核对后继续。'),
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: () =>
                                    _updateDraft(() => _editConflicts = []),
                                child: const Text('保留草稿中的冲突修改'),
                              ),
                              TextButton(
                                onPressed: () => _updateDraft(() {
                                  _installItem(widget.item!);
                                  _editBase = widget.item;
                                  _editConflicts = [];
                                }),
                                child: const Text('使用最新资料'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  const _FormSectionTitle('单品照片'),
                  const SizedBox(height: 4),
                  const Text(
                    '添加照片后，AI 会尝试补充空白属性。',
                    style: TextStyle(fontSize: 13, color: Color(0xFF6E665D)),
                  ),
                  if (recognitionLabel(recognition).isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEBE5DC),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            if (recognizing)
                              const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else
                              Icon(
                                recognitionStatus == 'failed'
                                    ? Icons.info_outline
                                    : Icons.check_circle_outline,
                                size: 16,
                              ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                recognizing
                                    ? recognitionStatus == 'running'
                                          ? 'AI 正在识别 · 可以继续填写'
                                          : 'AI ${recognitionLabel(recognition)}'
                                    : recognitionStatus == 'failed'
                                    ? recognitionLabel(recognition)
                                    : 'AI 识别完成 · 请核对属性',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF51463D),
                                ),
                              ),
                            ),
                            if (recognitionStatus == 'failed')
                              TextButton(
                                onPressed: () => ref
                                    .read(recognitionProvider.notifier)
                                    .retry(_draftScope, _itemId),
                                child: const Text('重试'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 118,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final photo in _photos)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Semantics(
                              selected: photo == selectedPhoto,
                              label: '查看第 ${_photos.indexOf(photo) + 1} 张照片',
                              button: true,
                              child: GestureDetector(
                                onTap: () {
                                  setState(() => _selectedPhoto = photo);
                                  showClothingPhotoViewer(
                                    context,
                                    paths: List.of(_photos),
                                    initialPage: _photos.indexOf(photo),
                                  );
                                },
                                child: Container(
                                  width: 112,
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: photo == selectedPhoto
                                          ? const Color(0xFF8B6F5A)
                                          : Colors.transparent,
                                      width: 2,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ItemImage(
                                        path: photo,
                                        radius: 9,
                                        fit: BoxFit.contain,
                                      ),
                                      if (_removingBackground.contains(photo))
                                        const ColoredBox(
                                          color: Color(0x55000000),
                                          child: Center(
                                            child: CircularProgressIndicator(),
                                          ),
                                        ),
                                      Positioned(
                                        top: 0,
                                        right: 0,
                                        child: IconButton(
                                          tooltip:
                                              '删除第 ${_photos.indexOf(photo) + 1} 张照片',
                                          onPressed:
                                              _saving ||
                                                  _removingBackground.contains(
                                                    photo,
                                                  )
                                              ? null
                                              : () => _removePhoto(photo),
                                          style: IconButton.styleFrom(
                                            foregroundColor: const Color(
                                              0xFFA54848,
                                            ),
                                            minimumSize: const Size.square(40),
                                            padding: EdgeInsets.zero,
                                          ),
                                          alignment: Alignment.topRight,
                                          icon: Container(
                                            width: 23,
                                            height: 23,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF7F6),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: const Color(0xFFE7C5C2),
                                              ),
                                            ),
                                            child: const Icon(
                                              Icons.close_rounded,
                                              size: 14,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        SizedBox(
                          width: 108,
                          child: OutlinedButton(
                            onPressed: _addPhotos,
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.add_photo_alternate_outlined,
                                  size: 22,
                                ),
                                SizedBox(height: 8),
                                Text('添加照片'),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (selectedPhoto != null) ...[
                    const SizedBox(height: 8),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('图片处理', style: TextStyle(fontSize: 13)),
                      children: [
                        Wrap(
                          spacing: 4,
                          children: [
                            AiPhotoEntry(
                              enabled: !photoBusy,
                              beforeStart: () =>
                                  _draftRepository.flush(_draftKey),
                              scope: '$_draftKey/$_itemId',
                              photos: [
                                {
                                  'id': _itemId,
                                  'name': _name.text,
                                  'path': selectedPhoto,
                                },
                              ],
                              apply: _applyAiPhoto,
                            ),
                            TextButton.icon(
                              onPressed: photoBusy
                                  ? null
                                  : () => _editPhoto(selectedPhoto),
                              icon: const Icon(Icons.crop_rotate, size: 16),
                              label: const Text('编辑图片'),
                            ),
                            TextButton.icon(
                              onPressed: photoBusy
                                  ? null
                                  : () =>
                                        _confirmRemoveBackground(selectedPhoto),
                              icon: const Icon(
                                Icons.layers_clear_outlined,
                                size: 16,
                              ),
                              label: const Text('移除背景'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  const _FormSectionTitle('基本信息'),
                  const SizedBox(height: 12),
                  AppField(
                    label: '名称 *',
                    child: TextFormField(
                      key: const ValueKey('item-name-input'),
                      controller: _name,
                      autovalidateMode: _showNameError
                          ? AutovalidateMode.always
                          : AutovalidateMode.onUserInteraction,
                      onChanged: (value) {
                        if (_showNameError && value.trim().isNotEmpty) {
                          _updateDraft(() => _showNameError = false);
                        }
                      },
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) {
                        _fillExample(_name, '天蓝色短袖衬衫');
                        if (_name.text.trim().isNotEmpty && _showNameError) {
                          _updateDraft(() => _showNameError = false);
                        }
                      },
                      decoration: _formInput('天蓝色短袖衬衫'),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? '请输入名称'
                          : null,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '分类',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final result = await showCategoryPicker(
                            context,
                            _tagIds.toList(),
                            draftScope: _draftScope,
                          );
                          if (result != null && mounted) {
                            _updateDraft(() {
                              _touched.add('category_ids');
                              _details = markRecognitionFieldsManual(
                                _recognitionItem,
                                ['category_ids'],
                              ).details;
                              _tagIds
                                ..clear()
                                ..addAll(result);
                            });
                          }
                        },
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('选择或新增分类'),
                      ),
                    ],
                  ),
                  tags.when(
                    data: (allTags) {
                      final available = mergeDraftCategories(
                        allTags,
                        draftTags.value ?? [],
                      );
                      final selected = available
                          .where((t) => _tagIds.contains(t.id))
                          .toList();
                      return Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (selected.isEmpty)
                            const Text(
                              '未选择分类',
                              style: TextStyle(
                                fontSize: 13,
                                color: Color(0xFF706A62),
                              ),
                            ),
                          for (final tag in selected)
                            InputChip(
                              label: Text(tag.name),
                              onDeleted: () => _toggleTag(tag.id, available),
                            ),
                        ],
                      );
                    },
                    loading: () => const LinearProgressIndicator(),
                    error: (_, _) => const Text('标签加载失败'),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(child: _FormSectionTitle('穿着信息')),
                      RecognitionFacts(
                        categoryNames: [
                          for (final t in [...?tags.value, ...?draftTags.value])
                            if (_tagIds.contains(t.id)) t.name,
                        ],
                        item: _recognitionItem,
                        onChange: (field, value) {
                          _touched.add(field);
                          _details = markRecognitionFieldsManual(
                            _recognitionItem,
                            [field],
                          ).details;
                          _updateDraft(
                            () => _details = ItemDetails({
                              ..._details.values,
                              field: value,
                            }),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('季节（可多选）', style: TextStyle(fontSize: 13)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final season in ['春季', '夏季', '秋季', '冬季'])
                        FilterChip(
                          label: Text(season),
                          selected: _details.seasons.contains(season),
                          onSelected: (v) => _updateDraft(() {
                            final next = {..._details.seasons};
                            v ? next.add(season) : next.remove(season);
                            _details = _details.copyWith(
                              seasons: next.toList(),
                            );
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('厚薄（选填）', style: TextStyle(fontSize: 13)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final value in ItemDetails.warmthOptions)
                        ChoiceChip(
                          label: Text(value),
                          selected: _details.warmth == value,
                          onSelected: (v) => _updateDraft(
                            () => _details = _details.copyWith(
                              warmth: v ? value : '',
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('衣物状态', style: TextStyle(fontSize: 13)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in ItemDetails.statusLabels.entries)
                        ChoiceChip(
                          label: Text(entry.value),
                          selected: _details.status == entry.key,
                          backgroundColor: _statusColor(
                            entry.key,
                          ).withAlpha(17),
                          selectedColor: _statusColor(entry.key).withAlpha(40),
                          checkmarkColor: _statusColor(entry.key),
                          labelStyle: TextStyle(
                            color: _statusColor(entry.key),
                            fontWeight: FontWeight.w600,
                          ),
                          side: BorderSide(
                            color: _statusColor(entry.key).withAlpha(52),
                          ),
                          shape: const StadiumBorder(),
                          onSelected: (_) => _updateDraft(
                            () =>
                                _details = _details.copyWith(status: entry.key),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const _FormSectionTitle('补充资料'),
                  const SizedBox(height: 12),
                  _SuggestedField(
                    label: '尺码（选填）',
                    controller: _size,
                    example: isFootwear ? '38' : 'M',
                    groups: {
                      if (!isFootwear) '服装尺码': ItemDetails.clothingSizes,
                      '鞋码（欧码）': ItemDetails.shoeSizes,
                    },
                    maxLength: 30,
                  ),
                  const SizedBox(height: 12),
                  _SuggestedField(
                    label: '材质（选填）',
                    controller: _material,
                    example: '100% 棉',
                    groups: const {'常用材质': ItemDetails.materialOptions},
                    multiSelect: true,
                    maxLength: 100,
                  ),
                  const SizedBox(height: 12),
                  _SuggestedField(
                    label: '品牌（选填）',
                    controller: _brand,
                    example: '优衣库',
                    groups: {
                      '衣橱里的品牌': <String>{
                        for (final item
                            in ref.watch(wardrobeItemsProvider).value ?? [])
                          if (item.brand case final brand?
                              when brand.trim().isNotEmpty)
                            brand.trim(),
                      }.take(12).toList(),
                    },
                  ),
                  const SizedBox(height: 12),
                  _SuggestedField(
                    label: '颜色（选填）',
                    controller: _color,
                    example: '米白色',
                    groups: {'常用颜色': colors},
                  ),
                  const SizedBox(height: 12),
                  AppField(
                    label: '购入价格（选填）',
                    child: TextFormField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _fillExample(_price, '199'),
                      decoration: _formInput('199').copyWith(
                        prefixIcon: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _currency,
                              icon: const Icon(
                                Icons.keyboard_arrow_down,
                                size: 17,
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                              items: [
                                for (final code in {
                                  'CNY',
                                  'USD',
                                  'EUR',
                                  'GBP',
                                  'JPY',
                                  'HKD',
                                  _currency,
                                })
                                  DropdownMenuItem(
                                    value: code,
                                    child: Text(code),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  _updateDraft(() => _currency = value);
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                      validator: (value) =>
                          value == null ||
                              value.trim().isEmpty ||
                              double.tryParse(value.trim()) != null
                          ? null
                          : '请输入有效金额',
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SuggestedField(
                    label: '衣物说明（选填）',
                    controller: _notes,
                    example: '适合日常叠穿',
                    maxLines: 3,
                  ),
                  const SizedBox(height: 28),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        _saving
                            ? '保存中…'
                            : widget.item == null
                            ? '保存单品'
                            : '保存修改',
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

Color _statusColor(String status) => switch (status) {
  'ready' => const Color(0xFF3F654D),
  'laundry' => const Color(0xFF826112),
  _ => const Color(0xFF5F6164),
};

InputDecoration _formInput(String hint) => InputDecoration(
  hintText: '例如 $hint',
  hintStyle: const TextStyle(color: Color(0xFF746B61)),
  isDense: true,
  counterText: '',
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
);

void _fillExample(TextEditingController controller, String example) {
  if (controller.text.trim().isNotEmpty) return;
  _setFieldText(controller, example);
}

void _setFieldText(TextEditingController controller, String text) {
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
}

class _FormSectionTitle extends StatelessWidget {
  const _FormSectionTitle(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

class _SuggestedField extends StatefulWidget {
  const _SuggestedField({
    required this.label,
    required this.controller,
    required this.example,
    this.groups = const {},
    this.multiSelect = false,
    this.maxLength,
    this.maxLines = 1,
  });

  final String label, example;
  final TextEditingController controller;
  final Map<String, List<String>> groups;
  final bool multiSelect;
  final int? maxLength;
  final int maxLines;

  @override
  State<_SuggestedField> createState() => _SuggestedFieldState();
}

class _SuggestedFieldState extends State<_SuggestedField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() => setState(() {});

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<String> _selected(String text) => widget.multiSelect
      ? text
            .split(RegExp(r'[、,，;/；\n]+'))
            .map((part) => part.trim())
            .where((part) => part.isNotEmpty)
            .toList()
      : [text];

  void _select(String option, List<String> selection) {
    if (!widget.multiSelect) {
      _setFieldText(widget.controller, option);
      _focus.unfocus();
      return;
    }
    if (selection.contains(option)) {
      selection.removeWhere((part) => part == option);
    } else {
      selection.add(option);
    }
    final text = selection.join('、');
    if (widget.maxLength == null || text.length <= widget.maxLength!) {
      _setFieldText(widget.controller, text);
    }
  }

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: AppField(
      label: widget.label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: widget.controller,
            focusNode: _focus,
            maxLength: widget.maxLength,
            minLines: widget.maxLines == 1 ? 1 : 2,
            maxLines: widget.maxLines,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) =>
                _fillExample(widget.controller, widget.example),
            onTapOutside: (_) => _focus.unfocus(),
            decoration: _formInput(widget.example),
          ),
          if (_focus.hasFocus &&
              widget.groups.values.any((values) => values.isNotEmpty))
            ValueListenableBuilder(
              valueListenable: widget.controller,
              builder: (context, value, _) {
                final selection = _selected(value.text);
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final group in widget.groups.entries)
                        if (group.value.isNotEmpty) ...[
                          Text(
                            group.key,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final option in group.value)
                                ChoiceChip(
                                  label: Text(option),
                                  visualDensity: VisualDensity.compact,
                                  selected: selection.contains(option),
                                  onSelected: (_) =>
                                      _select(option, [...selection]),
                                ),
                            ],
                          ),
                        ],
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    ),
  );
}
