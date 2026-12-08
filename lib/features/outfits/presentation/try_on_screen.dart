import 'personal_avatars_screen.dart';
import '../../../core/widgets/text_entry_dialog.dart';
import '../../../core/widgets/app_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/photo_export.dart';
import '../../../core/providers.dart';
import '../../../core/widgets/app_notice.dart';
import '../../../core/widgets/zoomable_photo.dart';
import '../../../core/widgets/item_image.dart';
import '../application/try_on_controller.dart';
import '../domain/outfit.dart';
import 'outfit_canvas.dart';
import 'outfit_thumbnail.dart';

Future<void> openTryOn(
  BuildContext context, {
  String? title,
  List<OutfitEntry> entries = const [],
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => TryOnScreen(title: title, entries: entries),
  ),
);

class TryOnScreen extends ConsumerStatefulWidget {
  const TryOnScreen({super.key, this.title, this.entries = const []});
  final String? title;
  final List<OutfitEntry> entries;

  @override
  ConsumerState<TryOnScreen> createState() => _TryOnScreenState();
}

class _TryOnScreenState extends ConsumerState<TryOnScreen> {
  late String? _title = widget.title;
  late List<OutfitEntry> _entries = widget.entries;
  String? _modelId;
  String? _error;
  TryOnResult? _result;
  bool _starting = false;
  bool _exporting = false;
  bool _deleting = false;
  final _prompt = TextEditingController();

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _generate(
    TryOnModel model,
    List<String> paths,
    bool again, {
    String? adjustment,
    String? previousPath,
  }) async {
    final prompt = model.supportsPrompt ? adjustment ?? _prompt.text : '';
    FocusScope.of(context).unfocus();
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(tryOnProvider.notifier)
          .generate(
            title: _title!,
            model: model,
            paths: paths,
            regenerate: again,
            prompt: prompt,
            previousPath: previousPath,
          );
      if (mounted && result != null) setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _adjust(
    TryOnModel model,
    List<String> paths,
    TryOnResult result,
  ) async {
    final adjustment = await showTextEntryDialog(
      context,
      title: '调整这张试穿图',
      hint: '例如，把外套敞开，保留裤子和鞋子',
      maxLength: 500,
      minLines: 2,
      maxLines: 4,
      confirmLabel: '生成调整图',
    );
    if (!mounted || adjustment == null) return;
    if (adjustment.trim().isEmpty) {
      _notice('请先填写想调整的地方');
      return;
    }
    await _generate(
      model,
      paths,
      false,
      adjustment: adjustment,
      previousPath: result.path,
    );
  }

  Future<void> _delete(TryOnResult result) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除试穿记录？'),
        content: const Text('这张试穿图会从本机记录中移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _deleting = true);
    try {
      await ref.read(tryOnProvider.notifier).deleteResult(result);
      if (mounted && _result == result) setState(() => _result = null);
    } catch (_) {
      if (mounted) _notice('删除试穿记录失败，请重试');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _save(String path) async {
    setState(() => _exporting = true);
    try {
      await exportPhoto(await ref.read(imageStoreProvider).readBytes(path));
      if (mounted) _notice('试穿图已保存到设备');
    } catch (_) {
      if (mounted) _notice('保存失败，请检查设备的照片权限。');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _notice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(AppNotice(message: message));
  }

  String _message(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Bad state: '), '');

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(tryOnProvider);
    final busy = _starting || _deleting || ref.watch(tryOnBusyProvider);
    final items = {
      for (final item in ref.watch(wardrobeItemsProvider).value ?? [])
        item.id: item,
    };
    final paths = [
      for (final entry in _entries)
        if ((items[entry.itemId]?.imagePath ?? entry.imagePath)
            case final String path when path.isNotEmpty)
          path,
    ];
    final models = ref.watch(tryOnModelsProvider);
    final defaults = models.value ?? const <TryOnModel>[];
    final capabilities = defaults.firstOrNull;
    final personal = capabilities?.supportsCustomAvatar == true
        ? ref.watch(personalAvatarsProvider).value ?? const <PersonalAvatar>[]
        : const <PersonalAvatar>[];
    final available = [
      ...defaults,
      if (capabilities != null)
        for (final avatar in personal)
          (
            id: 'personal:${avatar.path}',
            name: avatar.name,
            url: '',
            localPath: avatar.path,
            supportsCustomAvatar: true,
            supportsAvatarEditing: capabilities.supportsAvatarEditing,
            maxReferenceImages: capabilities.maxReferenceImages,
            renderVersion: capabilities.renderVersion,
            supportsPrompt: capabilities.supportsPrompt,
            supportsAdjustment: capabilities.supportsAdjustment,
          ),
    ];
    final model =
        available.where((item) => item.id == _modelId).firstOrNull ??
        available.firstOrNull;
    final fingerprint = model == null
        ? null
        : TryOnController.fingerprint(paths, model, prompt: _prompt.text);
    final result =
        _result ??
        (history.value ?? [])
            .where((row) => row.fingerprint == fingerprint)
            .firstOrNull;
    final adjusted =
        result != null &&
        Uri.splitQueryString(result.fingerprint).containsKey('previous');
    final hasPhotoProblem = paths.length != _entries.length || paths.isEmpty;
    final canGenerate =
        !busy && model != null && !hasPhotoProblem && paths.length <= 6;
    return Scaffold(
      backgroundColor: const Color(0xFFF3EFF8),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF3EFF8),
        title: const Text('试衣间'),
        actions: [
          TextButton.icon(
            onPressed: busy
                ? null
                : () async {
                    final avatar = await Navigator.of(context)
                        .push<PersonalAvatar>(
                          MaterialPageRoute(
                            builder: (_) => PersonalAvatarsScreen(
                              canGenerate: capabilities?.supportsPrompt == true,
                              canEditPhoto:
                                  capabilities?.supportsAvatarEditing == true,
                              canCreate:
                                  capabilities?.supportsCustomAvatar == true,
                            ),
                          ),
                        );
                    if (!mounted || avatar == null) return;
                    setState(() {
                      _modelId = 'personal:${avatar.path}';
                      _result = null;
                      _error = null;
                    });
                  },
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF44266B),
            ),
            icon: const Icon(Icons.person_outline, size: 19),
            label: const Text('我的模特'),
          ),
          if (_title != null)
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      _title = null;
                      _entries = [];
                      _prompt.clear();
                      _result = null;
                      _error = null;
                    }),
              child: const Text('换一套'),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            if (busy && !_deleting) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              const Text('正在生成试穿图，可以离开这一页，稍后回来查看。'),
              const SizedBox(height: 18),
            ],
            if (_title == null) ...[
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF352050),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.checkroom_outlined,
                      color: Color(0xFFF2FF99),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '选择一套搭配',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: const Color(0xFFF2FF99),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ...ref
                  .watch(outfitsProvider)
                  .when(
                    data: (outfits) => outfits.isEmpty
                        ? [const Text('保存一套搭配，或从「衣橱助手」的搭配结果直接试穿。')]
                        : [
                            for (final outfit in outfits)
                              ListTile(
                                enabled: !busy,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                leading: OutfitThumbnail(
                                  outfit: outfit,
                                  width: 52,
                                  height: 52,
                                ),
                                title: Text(outfit.name),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => setState(() {
                                  _title = outfit.name;
                                  _entries = outfit.entries;
                                  _result = null;
                                  _error = null;
                                }),
                              ),
                          ],
                    loading: () => [const LinearProgressIndicator()],
                    error: (_, _) => [const Text('暂时无法读取搭配')],
                  ),
            ] else ...[
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF352050),
                  borderRadius: BorderRadius.circular(24),
                ),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(5, 3, 5, 10),
                      child: Text(
                        _title!,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: const Color(0xFFF2FF99),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (result != null)
                      ZoomablePhoto(
                        label: '试穿效果',
                        path: result.path,
                        child: ItemImage(
                          path: result.path,
                          height: 360,
                          width: double.infinity,
                          fit: BoxFit.contain,
                          backgroundColor: Colors.white,
                        ),
                      )
                    else
                      _outfitPreview(),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (result != null) ...[
                OverflowBar(
                  spacing: 8,
                  overflowSpacing: 6,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF44266B),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _exporting ? null : () => _save(result.path),
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('保存试穿图'),
                    ),
                    if (model?.supportsAdjustment == true)
                      OutlinedButton.icon(
                        onPressed: canGenerate
                            ? () => _adjust(model, paths, result)
                            : null,
                        icon: const Icon(Icons.tune_rounded, size: 18),
                        label: const Text('调整这张'),
                      ),
                  ],
                ),
                ExpansionTile(
                  title: const Text('查看原搭配'),
                  tilePadding: EdgeInsets.zero,
                  children: [_outfitPreview()],
                ),
              ],
              const SizedBox(height: 16),
              Text('试穿模特', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (models.isLoading == true) const LinearProgressIndicator(),
              if (models.hasError == true) ...[
                Text(_message(models.error!)),
                TextButton(
                  onPressed: () => ref.invalidate(tryOnModelsProvider),
                  child: const Text('重新加载模特'),
                ),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  for (final option in available)
                    _ModelTile(
                      model: option,
                      selected: option.id == model?.id,
                      onSelect: busy
                          ? null
                          : () => setState(() {
                              _modelId = option.id;
                              _result = null;
                              _error = null;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('AI 上身预览，尺码和松紧以实穿为准。'),
              if (model?.supportsPrompt == true) ...[
                const SizedBox(height: 18),
                AppField(
                  label: '试穿要求（选填）',
                  child: TextField(
                    controller: _prompt,
                    enabled: !busy,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 500,
                    onChanged: (_) => setState(() {
                      _result ??= result;
                      _error = null;
                    }),
                    decoration: const InputDecoration(
                      hintText: '例如，白衬衫敞开穿在连衣裙外面',
                      counterText: '',
                    ),
                  ),
                ),
              ],
              if (hasPhotoProblem)
                const Text('这套搭配有单品缺少照片，补齐后可试穿。')
              else if (paths.length > 6)
                const Text('每次最多试穿 6 件单品，请先调整搭配。'),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 12),
              if (result == null)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF44266B),
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  onPressed: canGenerate
                      ? () => _generate(model, paths, false)
                      : null,
                  label: Text(
                    busy
                        ? '生成中…'
                        : _error == null
                        ? '生成试穿'
                        : '重试',
                  ),
                )
              else
                OutlinedButton(
                  onPressed: canGenerate
                      ? () => _generate(
                          model,
                          paths,
                          adjusted || result.fingerprint == fingerprint,
                        )
                      : null,
                  child: Text(
                    adjusted
                        ? '从原搭配重新生成'
                        : (result.fingerprint == fingerprint
                              ? '重新生成'
                              : '按新要求生成'),
                  ),
                ),
            ],
            if (history.value case final rows? when rows.isNotEmpty) ...[
              const SizedBox(height: 26),
              Text('试穿记录', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final row in rows)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: 5),
                  leading: ZoomablePhoto(
                    label: row.title,
                    path: row.path,
                    showIcon: false,
                    child: ItemImage(path: row.path, size: 48, radius: 8),
                  ),
                  title: Text(row.title),
                  trailing: PopupMenuButton<String>(
                    tooltip: '试穿记录操作',
                    enabled: !busy && !_exporting,
                    onSelected: (_) => _delete(row),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          '删除记录',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _TryOnHistoryPhoto(result: row),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _outfitPreview() =>
      ZoomableOutfitCanvas(entries: _entries, height: 215);
}

class _TryOnHistoryPhoto extends ConsumerWidget {
  const _TryOnHistoryPhoto({required this.result});
  final TryOnResult result;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(result.title)),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ZoomablePhoto(
              label: result.title,
              path: result.path,
              child: ItemImage(
                path: result.path,
                width: double.infinity,
                fit: BoxFit.contain,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              onPressed: () async {
                var message = '试穿图已保存到设备';
                try {
                  await exportPhoto(
                    await ref.read(imageStoreProvider).readBytes(result.path),
                  );
                } catch (_) {
                  message = '保存失败，请检查设备的照片权限。';
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(AppNotice(message: message));
                }
              },
              child: const Text('保存试穿图'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.model,
    required this.selected,
    required this.onSelect,
  });

  final TryOnModel model;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final localPath = model.localPath;
    Widget remotePhoto(BoxFit fit) => Image.network(
      model.url,
      fit: fit,
      errorBuilder: (_, _, _) =>
          const Center(child: Icon(Icons.person_outline)),
    );
    const ink = Color(0xFF352050);
    return Material(
      color: selected ? const Color(0xFFE4D6F5) : Colors.white,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: selected ? const Color(0xFF7856A2) : const Color(0xFFE3DCEC),
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: SizedBox(
        width: 96,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Column(
            children: [
              ZoomablePhoto(
                label: model.name,
                path: localPath,
                preview: localPath == null ? remotePhoto(BoxFit.contain) : null,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: double.infinity,
                    height: 78,
                    child: localPath == null
                        ? remotePhoto(BoxFit.cover)
                        : ItemImage(path: localPath, radius: 0),
                  ),
                ),
              ),
              Semantics(
                selected: selected,
                child: TextButton(
                  onPressed: onSelect,
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    foregroundColor: ink,
                  ),
                  child: Text(
                    selected ? '✓ ${model.name}' : model.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
