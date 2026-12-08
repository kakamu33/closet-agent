import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/widgets/app_field.dart';

const stylingOptions = {
  'styles': ('喜欢的风格', ['简约', '休闲', '甜美', '甜酷', '成熟', '运动', '复古']),
  'fits': ('版型倾向', ['修身', '适中', '宽松']),
  'palettes': ('配色倾向', ['基础色', '低饱和', '亮色', '同色系', '撞色']),
  'avoid': ('尽量避免', ['露腰', '过短', '紧身', '大面积撞色']),
};

class StylingPreferencesScreen extends ConsumerStatefulWidget {
  const StylingPreferencesScreen({super.key});
  @override
  ConsumerState<StylingPreferencesScreen> createState() =>
      _StylingPreferencesScreenState();
}

class _StylingPreferencesScreenState
    extends ConsumerState<StylingPreferencesScreen> {
  Map<String, Object?>? draft;
  String? baseline, error;
  bool busy = false, dirty = false, allowPop = false;
  final notes = TextEditingController();
  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }

  Future<void> leave({bool saved = false}) async {
    if (busy && !saved) return;
    if (dirty && !saved) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('放弃未保存的修改？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('放弃修改'),
            ),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (!mounted) return;
    setState(() => allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final current = await ref.read(userProfileProvider.future);
      if (jsonEncode(current.stylingPreferences) != baseline) {
        throw StateError('偏好已在其他位置更新，请重新打开后编辑');
      }
      final value = {
        ...draft!,
        if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
      };
      if (notes.text.trim().isEmpty) value.remove('notes');
      value.removeWhere((key, value) => value is List && value.isEmpty);
      await ref
          .read(userProfileProvider.notifier)
          .save(current.withPreferences(value));
      if (mounted) await leave(saved: true);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(userProfileProvider);
    return PopScope(
      canPop: allowPop || (!busy && !dirty),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('穿搭偏好'),
          actions: [
            TextButton(
              onPressed: busy || !dirty ? null : save,
              child: Text(busy ? '保存中' : '保存'),
            ),
          ],
        ),
        body: profile.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('偏好读取失败'),
                TextButton(
                  onPressed: () => ref.invalidate(userProfileProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
          data: (profile) {
            if (draft == null) {
              baseline = jsonEncode(profile.stylingPreferences);
              draft = Map<String, Object?>.from(jsonDecode(baseline!) as Map);
              notes.text = draft!['notes'] as String? ?? '';
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                const Text(
                  '选你平时喜欢的，不必全部填写。临时的场合和穿法，直接告诉搭配助手即可。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.6,
                    color: Color(0xFF706A62),
                  ),
                ),
                for (final option in stylingOptions.entries) ...[
                  const SizedBox(height: 24),
                  Text(
                    option.value.$1,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final text in option.value.$2)
                        FilterChip(
                          label: Text(
                            text,
                            style: const TextStyle(fontSize: 13),
                          ),
                          selected: (draft![option.key] as List? ?? [])
                              .contains(text),
                          onSelected: busy
                              ? null
                              : (selected) => setState(() {
                                  final values = List<String>.from(
                                    draft![option.key] as List? ?? [],
                                  );
                                  selected
                                      ? values.add(text)
                                      : values.remove(text);
                                  draft![option.key] = values;
                                  dirty = true;
                                }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 24),
                AppField(
                  label: '其他偏好',
                  child: TextField(
                    controller: notes,
                    maxLength: 300,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: '例如：喜欢利落的穿法，鞋子以舒适为主',
                    ),
                    onChanged: (_) => setState(() => dirty = true),
                  ),
                ),
                if ((draft!['rules'] as List? ?? []).isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '明确记住的要求',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  for (final rule in List<String>.from(draft!['rules'] as List))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(rule, style: const TextStyle(fontSize: 13)),
                      trailing: IconButton(
                        tooltip: '删除偏好',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                draft!['rules'] = List<String>.from(
                                  draft!['rules'] as List,
                                )..remove(rule);
                                dirty = true;
                              }),
                      ),
                    ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF995A48),
                    ),
                  ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: const Text('清空穿搭偏好？'),
                              content: const Text('衣物和搭配不会删除，之后仍可重新填写。'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: const Text('取消'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text('清空'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true && mounted) {
                            setState(() {
                              draft = {};
                              notes.clear();
                              dirty = true;
                            });
                          }
                        },
                  child: const Text('清空偏好'),
                ),
                const Text(
                  '偏好随账号同步。未同步的修改保留在本机；搭配反馈不会自动变成长期偏好。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Color(0xFF706A62),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
