import '../../../core/widgets/zoomable_photo.dart';
import '../../outfits/presentation/try_on_screen.dart';
import 'outfit_count_selector.dart';
import '../../../core/widgets/app_notice.dart';
import '../../../core/widgets/text_entry_dialog.dart';
import 'proposal_actions.dart';
import 'replacement_picker.dart';
import '../../settings/presentation/styling_preferences_screen.dart';
import '../../settings/domain/preference_memory.dart';
import 'dart:convert';
import '../../../core/sync/sync_collection.dart';
import 'package:uuid/uuid.dart';
import '../application/conversation_controller.dart';
import '../domain/assistant_conversation.dart';
import 'assistant_message_text.dart';
import 'conversation_history_sheet.dart';
import '../../wardrobe/domain/wardrobe_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../outfits/domain/outfit.dart';
import '../../outfits/presentation/outfit_canvas.dart';
import '../../outfits/presentation/outfit_detail_screen.dart';
import '../data/assistant_repository.dart';
import '../domain/assistant_turn.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key, this.requiredItem});
  final WardrobeItem? requiredItem;
  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <AssistantTurn>[];
  final _saved = <String, Outfit>{};
  final _saving = <String>{};
  String? _owner;
  String? _error;
  String? _pendingMessage;
  int? _outfitCount;
  bool _busy = false;
  bool _syncWarning = false;
  int _generation = 0;
  String _conversationId = const Uuid().v4();
  DateTime _createdAt = DateTime.now();
  String? _lastSavedContent;
  String? _historyNotice;
  late String? _requiredItemId = widget.requiredItem?.id;
  late String? _requiredItemName = widget.requiredItem?.name;
  bool _historySaving = false;

  final _historyWrites = SerialExecutor();
  Future<void> _persist() {
    final owner = _owner, generation = _generation;
    return _historyWrites.run(() async {
      if (!mounted || owner != _owner || generation != _generation) return;
      await _writeConversation();
    });
  }

  Future<void> _writeConversation() async {
    if (_turns.isEmpty && _pendingMessage == null) return;
    final generation = _generation;
    final owner = _owner;
    final controller = ref.read(conversationsProvider.notifier);
    final rows = await ref.read(conversationsProvider.future);
    if (!mounted ||
        generation != _generation ||
        ref.read(authSessionProvider).value?.id != owner) {
      return;
    }
    final current = rows.where((r) => r.id == _conversationId).firstOrNull;
    final first =
        _turns.where((t) => t.role == 'user').firstOrNull?.text ??
        _pendingMessage ??
        '搭配会话';
    final value = AssistantConversation(
      id: _conversationId,
      title: first.length > 40 ? first.substring(0, 40) : first,
      createdAt: _createdAt,
      updatedAt: DateTime.now(),
      turns: List.of(_turns),
      pendingMessage: _pendingMessage,
      pendingOutfitCount: _pendingMessage == null ? null : _outfitCount,
      requiredItemId: _requiredItemId,
      requiredItemName: _requiredItemName,
      syncVersion: current?.syncVersion ?? 0,
    );
    final content = value.toMap()['content_json'] as String;
    if (current?.toMap()['content_json'] == content &&
        current?.title == value.title) {
      _lastSavedContent = content;
      return;
    }
    _historySaving = true;
    try {
      if (current == null && _lastSavedContent != null) {
        throw const SyncConflictException('这段会话已删除', deleted: true);
      }
      await controller.save(value, expectedContent: _lastSavedContent);
      if (mounted && generation == _generation) {
        _lastSavedContent = value.toMap()['content_json'] as String;
      }
    } on SyncConflictException catch (error) {
      if (!mounted ||
          generation != _generation ||
          ref.read(authSessionProvider).value?.id != owner) {
        rethrow;
      }
      final copy = AssistantConversation(
        id: const Uuid().v4(),
        title: '${value.title}（副本）',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        turns: value.turns,
        pendingMessage: value.pendingMessage,
        pendingOutfitCount: value.pendingOutfitCount,
        requiredItemId: value.requiredItemId,
        requiredItemName: value.requiredItemName,
      );
      await controller.save(copy);
      if (mounted && generation == _generation) {
        setState(() {
          _conversationId = copy.id;
          _createdAt = copy.createdAt;
          _lastSavedContent = copy.toMap()['content_json'] as String;
          _historyNotice = error.deleted
              ? '原会话已删除，本次内容已另存为新会话'
              : '其他设备更新了原会话，本次内容已另存为新会话';
        });
      }
    } finally {
      _historySaving = false;
    }
  }

  Future<void> _history() async {
    if (_busy || _saving.isNotEmpty || _historySaving) return;
    final owner = _owner;
    try {
      await _persist();
      if (!mounted) return;
      final id = await showConversationHistory(context);
      if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
      final rows = await ref.read(conversationsProvider.future);
      if (id == null) {
        if (!rows.any((r) => r.id == _conversationId) &&
            _lastSavedContent != null &&
            mounted) {
          setState(() {
            _generation++;
            _conversationId = const Uuid().v4();
            _outfitCount = null;
            _createdAt = DateTime.now();
            _lastSavedContent = null;
            _turns.clear();
            _pendingMessage = null;
            _saved.clear();
            _error = null;
            _input.clear();
          });
        }
        return;
      }
      final row = rows.where((r) => r.id == id).firstOrNull;
      if (!mounted ||
          row == null ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
      final outfits =
          row.turns.expand((t) => t.proposals).any((p) => p.status == 'saved')
          ? await ref.read(outfitsProvider.future)
          : <Outfit>[];
      if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
      setState(() {
        _generation++;
        _conversationId = row.id;
        _createdAt = row.createdAt;
        _lastSavedContent = row.toMap()['content_json'] as String;
        _turns
          ..clear()
          ..addAll(row.turns);
        _pendingMessage = row.pendingMessage;
        _outfitCount = row.pendingOutfitCount;
        _requiredItemId = row.requiredItemId;
        _requiredItemName = row.requiredItemName;
        _input.clear();
        _saved.clear();
        for (final proposal
            in row.turns
                .expand((t) => t.proposals)
                .where((p) => p.status == 'saved')) {
          final outfit = outfits.where((o) => o.id == proposal.id).firstOrNull;
          if (outfit != null) _saved[proposal.id] = outfit;
        }
        _error = _pendingMessage == null ? null : '上次请求未完成，可重试或修改消息';
      });
      _scrollDown();
    } catch (error) {
      if (mounted) setState(() => _error = '历史记录保存失败：$error');
    }
  }

  Future<void> _options() async {
    final owner = _owner;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFFFCFBF8),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.history_rounded, size: 21),
                title: const Text('历史会话', style: TextStyle(fontSize: 15)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => Navigator.pop(context, 'history'),
              ),
              ListTile(
                leading: const Icon(Icons.tune_rounded, size: 20),
                title: const Text('穿搭偏好', style: TextStyle(fontSize: 15)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => Navigator.pop(context, 'preferences'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || owner != ref.read(authSessionProvider).value?.id) return;
    if (choice == 'history') {
      await _history();
    } else if (choice == 'preferences') {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StylingPreferencesScreen()),
      );
    }
  }

  void _updateProposal(
    String id,
    String status, {
    String? feedback,
    bool clearFeedback = false,
    String? title,
  }) {
    for (var i = 0; i < _turns.length; i++) {
      final turn = _turns[i];
      if (turn.proposals.any((p) => p.id == id)) {
        _turns[i] = turn.withProposals([
          for (final p in turn.proposals)
            p.id == id
                ? p.withStatus(
                    status,
                    feedback: feedback,
                    clearFeedback: clearFeedback,
                    title: title,
                  )
                : p,
        ]);
      }
    }
  }

  Future<void> _feedback(OutfitProposal proposal, String grade) async {
    final owner = _owner;
    String? reason;
    if (grade == '不合适') {
      reason = await showProposalChoice(
        context,
        title: '哪里不合适？',
        choices: ['配色', '版型', '单品组合', '不符合我的风格', '不适合这个场合', '跳过'],
        subtitle: '原因可以跳过。',
      );
      if (!mounted ||
          reason == null ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
    }
    setState(
      () => _updateProposal(
        proposal.id,
        proposal.status,
        feedback: grade + (reason != null && reason != '跳过' ? '：$reason' : ''),
      ),
    );
    try {
      await _persist();
    } catch (_) {
      if (mounted) setState(() => _error = '反馈暂未保存，请重试');
    }
  }

  Future<void> _remember(String message) async {
    final rule = explicitPreferenceRule(message);
    if (rule == null) return;
    final owner = _owner;
    final current = await ref.read(userProfileProvider.future);
    final old = current.stylingPreferences;
    final rules = List<String>.from(old['rules'] as List? ?? []);
    if (rules.contains(rule)) return;
    final next = {
      ...old,
      'rules': [...rules, rule].reversed.take(10).toList().reversed.toList(),
    };
    if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
    await ref
        .read(userProfileProvider.notifier)
        .save(current.withPreferences(next));
    if (!mounted || ref.read(authSessionProvider).value?.id != owner) return;
    ScaffoldMessenger.of(context).showSnackBar(
      AppNotice(
        message: '已记住这条穿搭偏好',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            if (!mounted || ref.read(authSessionProvider).value?.id != owner) {
              return;
            }
            final fresh = await ref.read(userProfileProvider.future);
            // Do not overwrite newer changes made elsewhere.
            if (jsonEncode(fresh.stylingPreferences) != jsonEncode(next)) {
              return;
            }
            try {
              await ref
                  .read(userProfileProvider.notifier)
                  .save(fresh.withPreferences(old));
            } catch (_) {
              if (mounted) setState(() => _error = '撤销失败，可在穿搭偏好中删除');
            }
          },
        ),
      ),
    );
  }

  Future<void> _reject(OutfitProposal proposal) async {
    final owner = _owner;
    final reason = await showProposalChoice(
      context,
      title: '不采用这套',
      choices: ['配色不合适', '风格不喜欢', '单品组合不合适', '不适合这次场景', '先不采用'],
      subtitle: '选择原因，方便下一套调整。',
    );
    if (!mounted ||
        reason == null ||
        ref.read(authSessionProvider).value?.id != owner) {
      return;
    }
    setState(() {
      _outfitCount = 1;
      _updateProposal(proposal.id, 'rejected', feedback: reason);
      _input.text = '「${proposal.displayTitle}」这套不采用（$reason），请换一套。';
    });
    try {
      await _persist();
    } catch (error) {
      if (mounted) setState(() => _error = '拒绝状态尚未保存：$error');
    }
  }

  @override
  void initState() {
    super.initState();
    _owner = ref.read(authSessionProvider).value?.id;
    if (widget.requiredItem != null) {
      _input.text = '请保留「${_requiredItemName ?? '指定单品'}」，帮我搭配，';
    }
  }

  @override
  void dispose() {
    _generation++;
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollDown() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  });

  Future<void> _send({bool retry = false}) async {
    if (!retry && _pendingMessage != null) return;
    final message = retry ? (_pendingMessage ?? '') : _input.text.trim();
    if (_busy || message.isEmpty || _owner == null) return;
    if (utf8.encode(jsonEncode(_turns.map((t) => t.toMap()).toList())).length >
        900 * 1024) {
      setState(() => _error = '这段会话内容较多，请开始新对话；已有记录会保留。');
      return;
    }
    if (_turns.length >= 398) {
      setState(() => _error = '这段会话已很长，请开始新对话；已有记录会保留。');
      return;
    }
    if (_requiredItemId != null) {
      final current = ref
          .read(wardrobeItemsProvider)
          .value
          ?.where((i) => i.id == _requiredItemId)
          .firstOrNull;
      if (current == null || current.details.status != 'ready') {
        setState(() => _error = '这件衣物已删除或暂不可穿，请返回检查状态');
        return;
      }
    }
    final history = List<AssistantTurn>.of(_turns);
    final generation = _generation;
    final owner = _owner!;
    final repository = ref.read(assistantRepositoryProvider);
    final wardrobe = ref.read(wardrobeItemsProvider.notifier);
    final tags = ref.read(wardrobeTagsProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
      _pendingMessage = message;
      _input.clear();
    });
    _scrollDown();
    try {
      await _persist();
      if (!mounted || generation != _generation) return;
      // Reconcile local edits before asking the server to retrieve the wardrobe.
      await Future.wait([wardrobe.refresh(), tags.refresh()]);
      if (!mounted ||
          generation != _generation ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
      final statuses = ref.read(syncStatusProvider);
      _syncWarning = ['wardrobe_items', 'items', 'wardrobe_tags'].any(
        (name) =>
            (statuses[name]?.pending ?? 0) > 0 || statuses[name]?.error != null,
      );
      final reply = await repository.send(
        ownerId: owner,
        message: message,
        history: history,
        requiredItemId: _requiredItemId,
        sessionId: _conversationId,
        outfitCount: _outfitCount,
      );
      if (!mounted ||
          generation != _generation ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
      setState(() {
        _turns.add(AssistantTurn(role: 'user', text: message));
        _turns.add(reply);
        _pendingMessage = null;
      });
      _scrollDown();
      await _persist();
      try {
        await _remember(message);
      } catch (_) {
        if (mounted) setState(() => _historyNotice = '长期偏好保存失败，可在个人页重新填写');
      }
    } catch (error) {
      if (mounted &&
          generation == _generation &&
          ref.read(authSessionProvider).value?.id == owner) {
        setState(() => _error = error.toString());
        try {
          await _persist();
        } catch (_) {
          /* Keep unsaved text visible. */
        }
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
        _scrollDown();
      }
    }
  }

  Future<void> _reset() async {
    if (_busy || _saving.isNotEmpty || _historySaving) return;
    try {
      await _persist();
    } catch (error) {
      if (mounted) setState(() => _error = '当前会话未能保存：$error');
      return;
    }
    if (!mounted) return;
    setState(() {
      _generation++;
      _conversationId = const Uuid().v4();
      _outfitCount = null;
      _createdAt = DateTime.now();
      _lastSavedContent = null;
      _historyNotice = null;
      _turns.clear();
      _pendingMessage = null;
      _saved.clear();
      _error = null;
      _input.clear();
    });
  }

  Future<void> _replaceItem(OutfitProposal proposal, WardrobeItem item) async {
    final generation = _generation;
    final owner = _owner;
    final replacementId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ReplacementPicker(item: item, excluded: proposal.itemIds),
    );
    if (replacementId == null ||
        !mounted ||
        generation != _generation ||
        owner != ref.read(authSessionProvider).value?.id ||
        _busy ||
        _pendingMessage != null ||
        _saved.containsKey(proposal.id) ||
        _saving.contains(proposal.id)) {
      return;
    }
    final names = {
      for (final candidate in ref.read(wardrobeItemsProvider).value ?? [])
        candidate.id: candidate,
    };
    final replacement = names[replacementId];
    if (replacement?.details.status != 'ready') {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(AppNotice(message: '这件衣物暂时不可用，请重新选择'));
      return;
    }
    final index = _turns.indexWhere(
      (turn) => turn.proposals.contains(proposal),
    );
    if (index < 0) return;
    final turn = _turns[index];
    final title = proposal.titleAfterReplacement(replacement!.name);
    setState(() {
      _turns[index] = turn.withProposals([
        for (final current in turn.proposals)
          identical(current, proposal)
              ? current.replaceItem(item.id, replacementId, title: title)
              : current,
      ]);
    });
    try {
      await _persist();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _historyNotice = '已替换单品，但会话保存失败');
      }
    }
  }

  Future<void> _save(OutfitProposal proposal) async {
    if (_saving.contains(proposal.id) || _owner == null) return;
    final existing = _saved[proposal.id];
    if (existing != null) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => OutfitDetailScreen(outfit: existing)),
      );
      return;
    }
    final owner = _owner!;
    final controller = ref.read(outfitsProvider.notifier);
    final generation = _generation;
    final chosenName = await showTextEntryDialog(
      context,
      title: '保存搭配',
      initial: proposal.displayTitle,
      hint: '搭配名称',
      confirmLabel: '确认保存',
    );
    if (chosenName == null ||
        !mounted ||
        generation != _generation ||
        ref.read(authSessionProvider).value?.id != owner) {
      return;
    }
    final title = chosenName.isEmpty ? proposal.displayTitle : chosenName;
    setState(() => _saving.add(proposal.id));
    try {
      final items = await ref.read(wardrobeItemsProvider.future);
      if (!mounted ||
          generation != _generation ||
          ref.read(authSessionProvider).value?.id != owner) {
        return;
      }
      final selected = proposal.itemIds
          .map((id) => items.where((item) => item.id == id).firstOrNull)
          .toList();
      if (selected.isEmpty || selected.any((item) => item == null)) {
        throw Exception('部分单品已删除或尚未同步到本机，请刷新衣橱后重试。');
      }
      if (selected.any((item) => item!.details.status != 'ready')) {
        throw Exception('部分单品已变为待洗或暂不穿，请调整搭配后再保存');
      }
      final now = DateTime.now();
      final outfit = Outfit(
        id: proposal.id,
        name: title,
        occasion: '',
        season: '',
        tags: const [],
        entries: selected
            .map(
              (item) => OutfitEntry(
                itemId: item!.id,
                name: item.name,
                imagePath: item.imagePath,
              ),
            )
            .toList(),
        notes: proposal.reason,
        createdAt: now,
        updatedAt: now,
      );
      await controller.save(outfit);
      if (mounted &&
          generation == _generation &&
          ref.read(authSessionProvider).value?.id == owner) {
        setState(() {
          _saved[proposal.id] = outfit;
          _updateProposal(proposal.id, 'saved', title: title);
        });
        await _persist();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(AppNotice(message: '已保存到搭配，本机会按现有流程同步。'));
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _saving.remove(proposal.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(assistantRepositoryProvider);
    // A changed identity discards drafts before anything can render for the next account.
    ref.listen(authSessionProvider.select((state) => state.value?.id), (
      _,
      owner,
    ) {
      if (owner != _owner) {
        setState(() {
          _generation++;
          _owner = owner;
          _turns.clear();
          _pendingMessage = null;
          _saved.clear();
          _saving.clear();
          _busy = false;
          _error = null;
          _input.clear();
          _conversationId = const Uuid().v4();
          _outfitCount = null;
          _createdAt = DateTime.now();
          _lastSavedContent = null;
          _historyNotice = null;
          _requiredItemId = null;
          _requiredItemName = null;
        });
      }
    });
    final items = ref.watch(wardrobeItemsProvider).value ?? [];
    return Scaffold(
      backgroundColor: const Color(0xFFF7F5F1),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F5F1),
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        leadingWidth: 44,
        titleSpacing: 0,
        title: const Text('衣橱助手'),
        actions: [
          IconButton(
            tooltip: '会话与偏好',
            onPressed: _busy || _saving.isNotEmpty ? null : _options,
            icon: const Icon(Icons.more_horiz_rounded, size: 22),
            style: IconButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _busy || _saving.isNotEmpty ? null : _reset,
              style: TextButton.styleFrom(
                minimumSize: const Size(56, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                foregroundColor: const Color(0xFF705841),
                textStyle: const TextStyle(
                  fontFamily: 'SourceHanSansCN',
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              child: const Text('新对话'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_historyNotice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  _historyNotice!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8B7761),
                  ),
                ),
              ),
            if (_requiredItemId != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    avatar: const Icon(Icons.push_pin_outlined, size: 16),
                    label: Text('保留：${_requiredItemName ?? '指定单品'}'),
                    backgroundColor: const Color(0xFFECE6DC),
                    side: BorderSide.none,
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  if (_turns.isEmpty && _pendingMessage == null) ...[
                    const Text(
                      '今天想穿什么？',
                      style: TextStyle(
                        fontSize: 29,
                        fontFamily: 'LXGWWenKai',
                        letterSpacing: .5,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '告诉我场合、风格，或想保留哪件衣服。\n生成后可以继续调整，满意再保存。',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.7,
                        color: Color(0xFF71675E),
                      ),
                    ),
                    const SizedBox(height: 24),
                    for (final prompt in ['日常通勤，舒服一点', '周末出门，休闲一些'])
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ActionChip(
                            label: Text(prompt),
                            onPressed: _busy
                                ? null
                                : () => setState(() => _input.text = prompt),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    const Text(
                      '使用已同步的衣物；会话自动保存，可从右上角更多菜单继续历史会话。',
                      style: TextStyle(fontSize: 12, color: Color(0xFF706A62)),
                    ),
                  ],
                  for (final turn in [
                    ..._turns,
                    if (_pendingMessage != null)
                      AssistantTurn(role: 'user', text: _pendingMessage!),
                  ]) ...[
                    Align(
                      alignment: turn.role == 'user'
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(top: 18, bottom: 12),
                        padding: turn.role == 'user'
                            ? const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              )
                            : EdgeInsets.zero,
                        decoration: turn.role == 'user'
                            ? BoxDecoration(
                                color: const Color(0xFFECE4D9),
                                borderRadius: BorderRadius.circular(14),
                              )
                            : null,
                        child: turn.role == 'user'
                            ? SelectableText(
                                turn.text,
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.65,
                                ),
                              )
                            : AssistantMessageText(turn.text),
                      ),
                    ),
                    for (final proposal in turn.proposals)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEBE3D9),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (turn.proposals.length > 1) ...[
                              Text(
                                '方案 ${turn.proposals.indexOf(proposal) + 1} / ${turn.proposals.length}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF706A62),
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    proposal.displayTitle,
                                    style: const TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF46372E),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '放大搭配画布',
                                  icon: const Icon(Icons.zoom_in),
                                  onPressed: () => showZoomablePreview(
                                    context,
                                    label: '搭配画布',
                                    preview: outfitCanvasPreview([
                                      for (final id in proposal.itemIds)
                                        OutfitEntry(itemId: id, name: ''),
                                    ]),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              height: switch (proposal.itemIds.length) {
                                0 || 1 => 170,
                                2 => 278,
                                3 => 316,
                                _ => 352,
                              },
                              child: OutfitCanvas(
                                entries: [
                                  for (final id in proposal.itemIds)
                                    OutfitEntry(itemId: id, name: ''),
                                ],
                                radius: 14,
                                showLabels: true,
                                onReplace:
                                    proposal.status == 'draft' &&
                                        !_saved.containsKey(proposal.id) &&
                                        !_busy &&
                                        _pendingMessage == null &&
                                        !_saving.contains(proposal.id)
                                    ? (id) {
                                        final item = items
                                            .where((item) => item.id == id)
                                            .firstOrNull;
                                        if (item != null) {
                                          _replaceItem(proposal, item);
                                        }
                                      }
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (proposal.reason.isNotEmpty)
                              AssistantMessageText(
                                proposal.reason,
                                style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.6,
                                  color: Color(0xFF71675E),
                                ),
                              ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: proposal.status == 'rejected'
                                    ? null
                                    : () => openTryOn(
                                        context,
                                        title: proposal.displayTitle,
                                        entries: [
                                          for (final id in proposal.itemIds)
                                            OutfitEntry(itemId: id, name: ''),
                                        ],
                                      ),
                                child: const Text('试穿'),
                              ),
                            ),
                            ProposalActions(
                              proposal: proposal,
                              enabled: !_busy && _pendingMessage == null,
                              saving: _saving.contains(proposal.id),
                              saved: _saved.containsKey(proposal.id),
                              onSave: () => _save(proposal),
                              onReject: () => _reject(proposal),
                              onFeedback: (grade) => _feedback(proposal, grade),
                              onAdjust: () => setState(() {
                                _outfitCount = 1;
                                _input.text = '调整「${proposal.displayTitle}」：';
                              }),
                              onReconsider: () async {
                                if (_input.text ==
                                    '「${proposal.displayTitle}」这套不采用（${proposal.feedback}），请换一套。') {
                                  _input.clear();
                                }
                                setState(
                                  () => _updateProposal(
                                    proposal.id,
                                    'draft',
                                    clearFeedback: true,
                                  ),
                                );
                                try {
                                  await _persist();
                                } catch (_) {
                                  if (mounted) {
                                    setState(() => _error = '状态尚未保存，请重试');
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 10),
                          Text(
                            '正在查找衣物并整理搭配…',
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFF71675E),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (_syncWarning)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                child: Text(
                  '部分衣物尚未同步，本次仅使用云端已有单品。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF8A572D)),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _pendingMessage != null ? '发送失败：$_error' : _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13,
                      ),
                    ),
                    if (_pendingMessage != null && !_busy)
                      Wrap(
                        spacing: 12,
                        children: [
                          TextButton.icon(
                            onPressed: () => _send(retry: true),
                            icon: const Icon(Icons.refresh, size: 16),
                            label: const Text('重试'),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _input.text = _pendingMessage!;
                              _pendingMessage = null;
                              _error = null;
                            }),
                            child: const Text('修改消息'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutfitCountSelector(
                  value: _outfitCount,
                  enabled: !_busy && _pendingMessage == null,
                  onChanged: (value) => setState(() => _outfitCount = value),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled:
                          !_busy && _owner != null && _pendingMessage == null,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 1500,
                      decoration: InputDecoration(
                        hintText: _turns.isEmpty
                            ? '说说今天想怎么穿'
                            : '继续调整，例如：保留上衣，换条裤子',
                        counterText: '',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: Color(0xFFDDD5CB),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: '发送',
                    onPressed:
                        _busy || _owner == null || _pendingMessage != null
                        ? null
                        : () => _send(),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
