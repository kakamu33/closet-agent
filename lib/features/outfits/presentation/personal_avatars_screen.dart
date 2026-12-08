import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/photo_picker.dart';
import '../../../core/widgets/app_field.dart';
import '../../../core/widgets/item_image.dart';
import '../../../core/widgets/zoomable_photo.dart';
import '../application/try_on_controller.dart';

class PersonalAvatarsScreen extends ConsumerStatefulWidget {
  const PersonalAvatarsScreen({
    super.key,
    required this.canGenerate,
    required this.canEditPhoto,
    this.canCreate = true,
  });

  final bool canGenerate;
  final bool canEditPhoto;
  final bool canCreate;

  @override
  ConsumerState<PersonalAvatarsScreen> createState() =>
      _PersonalAvatarsScreenState();
}

class _PersonalAvatarsScreenState extends ConsumerState<PersonalAvatarsScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _photoInstructions = TextEditingController();
  final _replacementBackground = TextEditingController();
  bool _virtual = false;
  String _backgroundMode = 'keep';
  String _clothing = 'base';
  Uint8List? _source;
  final _references = <Uint8List>[];
  static const _maxReferences = 3;
  Uint8List? _preview;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _photoInstructions.dispose();
    _replacementBackground.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(TryOnController) action) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(ref.read(tryOnProvider.notifier));
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePhoto() => _run((_) async {
    final photos = await pickPhotos(context, multiple: false);
    if (photos.isEmpty || !mounted) return;
    final bytes = await photos.first.readAsBytes();
    if (!mounted) return;
    setState(() {
      _source = bytes;
      _preview = widget.canEditPhoto ? null : bytes;
    });
  });

  Future<void> _addReferences() => _run((_) async {
    final photos = await pickPhotos(context, multiple: true);
    if (photos.isEmpty || !mounted) return;
    if (photos.length > _maxReferences - _references.length) {
      throw StateError('最多添加 3 张补充照片，请减少本次选择的数量');
    }
    final bytes = await Future.wait(photos.map((photo) => photo.readAsBytes()));
    if (!mounted) return;
    setState(() {
      _references.addAll(bytes);
      _preview = null;
    });
  });

  Future<void> _generate() => _run((controller) async {
    final description = _description.text.trim();
    if (description.isEmpty) throw StateError('请先描述想要的模特外观');
    final bytes = await controller.createAvatar(description);
    if (mounted) setState(() => _preview = bytes);
  });

  Future<void> _processPhoto() => _run((controller) async {
    final source = _source;
    if (source == null) return;
    final background = _replacementBackground.text.trim();
    if (_backgroundMode == 'replace' && background.isEmpty) {
      throw StateError('请描述想换成什么背景');
    }
    final bytes = await controller.editAvatar(
      photo: source,
      references: List.of(_references),
      backgroundMode: _backgroundMode,
      background: background,
      clothing: _clothing,
      description: _photoInstructions.text.trim(),
    );
    if (mounted) setState(() => _preview = bytes);
  });

  Widget _field(
    String label,
    TextEditingController controller,
    String hint, {
    required int limit,
    int lines = 1,
  }) => AppField(
    label: label,
    child: TextField(
      controller: controller,
      enabled: !_busy,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 4,
      maxLength: limit,
      decoration: InputDecoration(hintText: hint, counterText: ''),
    ),
  );

  Widget _choices(
    String label,
    Map<String, String> options,
    String selection,
    ValueChanged<String> select,
  ) => AppField(
    label: label,
    child: Wrap(
      spacing: 8,
      children: [
        for (final entry in options.entries)
          ChoiceChip(
            label: Text(entry.value),
            selected: entry.key == selection,
            onSelected: _busy ? null : (_) => setState(() => select(entry.key)),
          ),
      ],
    ),
  );

  Future<void> _save() => _run((controller) async {
    final bytes = _preview;
    if (bytes == null) return;
    final name = _name.text.trim();
    final avatar = await controller.saveAvatar(
      name.isEmpty ? '我的模特' : name,
      bytes,
    );
    if (mounted) Navigator.pop(context, avatar);
  });

  Future<void> _remove(PersonalAvatar avatar) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个模特？'),
        content: Text('「${avatar.name}」将从本机模特列表移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _run((controller) => controller.deleteAvatar(avatar));
    }
  }

  @override
  Widget build(BuildContext context) {
    final avatars = ref.watch(personalAvatarsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('我的模特')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            if (avatars.value case final saved? when saved.isNotEmpty) ...[
              Text('已保存的模特', style: Theme.of(context).textTheme.titleMedium),
              for (final avatar in saved)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ZoomablePhoto(
                    label: avatar.name,
                    path: avatar.path,
                    showIcon: false,
                    child: ItemImage(path: avatar.path, size: 48, radius: 9),
                  ),
                  title: Text(avatar.name),
                  onTap: _busy ? null : () => Navigator.pop(context, avatar),
                  trailing: IconButton(
                    tooltip: '删除模特',
                    onPressed: _busy ? null : () => _remove(avatar),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ),
            ],
            if (avatars.isLoading) const LinearProgressIndicator(),
            if (avatars.hasError) const Text('暂时无法读取已保存的模特'),
            if (!widget.canCreate && avatars.value?.isEmpty == true)
              const Text('还没有保存的模特。'),
            if (widget.canCreate) ...[
              if (avatars.value?.isNotEmpty == true) const SizedBox(height: 20),
              if (widget.canGenerate) ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('真人照片')),
                    ButtonSegment(value: true, label: Text('虚拟形象')),
                  ],
                  selected: {_virtual},
                  onSelectionChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _virtual = value.single;
                          _preview = !_virtual && !widget.canEditPhoto
                              ? _source
                              : null;
                          _error = null;
                        }),
                ),
                const SizedBox(height: 20),
              ],
              if (_virtual) ...[
                _field(
                  '描述你想生成的模特',
                  _description,
                  '例如，短发、宽肩，站在浅灰色棚拍背景前',
                  limit: 200,
                  lines: 2,
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : _generate,
                  child: const Text('生成虚拟模特'),
                ),
              ] else ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _choosePhoto,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(_source == null ? '选择正面全身照' : '更换原照'),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.canEditPhoto
                      ? '请用本人或已获授权的照片。点击生成后，主照和补充照片会提交给 Seedream 处理。'
                      : '请用本人或已获授权的照片。用于试穿时，照片会提交给当前试穿服务。',
                ),
                if (_source case final source? when widget.canEditPhoto) ...[
                  const SizedBox(height: 12),
                  AppField(
                    label: '全身主照',
                    child: ZoomablePhoto(
                      label: '全身主照',
                      preview: Image.memory(source, fit: BoxFit.contain),
                      child: Image.memory(
                        source,
                        width: double.infinity,
                        height: 144,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ],
                if (_source != null && widget.canEditPhoto) ...[
                  const SizedBox(height: 12),
                  AppField(
                    label: '补充照片（选填）',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('最多 3 张，请选同一人的清晰脸部近照或其他角度照片。'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            for (final (index, photo) in _references.indexed)
                              Stack(
                                children: [
                                  ZoomablePhoto(
                                    label: '补充照片 ${index + 1}',
                                    showIcon: false,
                                    preview: Image.memory(
                                      photo,
                                      fit: BoxFit.contain,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.memory(
                                        photo,
                                        width: 86,
                                        height: 86,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: IconButton.filledTonal(
                                      tooltip: '移除补充照片 ${index + 1}',
                                      iconSize: 16,
                                      icon: const Icon(Icons.close),
                                      onPressed: _busy
                                          ? null
                                          : () => setState(() {
                                              _references.removeAt(index);
                                              _preview = null;
                                            }),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (_references.length < _maxReferences)
                          TextButton.icon(
                            onPressed: _busy ? null : _addReferences,
                            icon: const Icon(
                              Icons.add_photo_alternate_outlined,
                            ),
                            label: Text('添加补充照片（${_references.length}/3）'),
                          ),
                      ],
                    ),
                  ),
                ],
                if (widget.canEditPhoto) ...[
                  const SizedBox(height: 18),
                  _choices(
                    '背景处理',
                    const {
                      'keep': '保留原背景',
                      'remove': '去原背景 · 白底',
                      'replace': '替换背景',
                    },
                    _backgroundMode,
                    (value) => _backgroundMode = value,
                  ),
                  if (_backgroundMode == 'replace') ...[
                    const SizedBox(height: 8),
                    _field(
                      '新背景',
                      _replacementBackground,
                      '例如，采光柔和的暖白室内',
                      limit: 80,
                    ),
                  ],
                  const SizedBox(height: 12),
                  _choices(
                    '模特底衣',
                    const {
                      'base': '素色打底',
                      'underwear': '运动内衣',
                      'keep': '保留原衣服',
                    },
                    _clothing,
                    (value) => _clothing = value,
                  ),
                  const SizedBox(height: 12),
                  _field(
                    '照片调整要求（选填）',
                    _photoInstructions,
                    '例如，身高 165 cm、体重 58 kg，保留肩宽和原发型',
                    limit: 500,
                    lines: 2,
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy || _source == null ? null : _processPhoto,
                    child: const Text('生成真人模特'),
                  ),
                ],
              ],
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_preview case final preview?) ...[
                const SizedBox(height: 20),
                Text('模特预览', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ZoomablePhoto(
                    label: '模特预览',
                    preview: Image.memory(preview, fit: BoxFit.contain),
                    child: Image.memory(
                      preview,
                      width: double.infinity,
                      height: 290,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text('无法预览此照片，请重新选择。'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                AppField(
                  label: '模特名称（选填）',
                  child: TextField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 30,
                    decoration: const InputDecoration(
                      hintText: '我的模特',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: const Text('保存并使用'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
