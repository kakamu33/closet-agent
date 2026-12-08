import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/features/outfits/domain/outfit.dart';
import 'package:diexu/features/assistant/application/conversation_controller.dart';
import 'package:diexu/features/assistant/domain/assistant_conversation.dart';
import 'dart:async';
import 'package:diexu/core/providers.dart';
import 'package:diexu/features/assistant/data/assistant_repository.dart';
import 'package:diexu/features/assistant/domain/assistant_turn.dart';
import 'package:diexu/features/assistant/presentation/assistant_screen.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class SignedIn extends AuthSessionController {
  @override
  Future<AuthUser?> build() async => AuthUser(
    id: 'a',
    username: 'a',
    nickname: 'a',
    email: '',
    emailVerified: true,
    createdAt: DateTime(2026),
  );
}

class Items extends WardrobeController {
  Items([this.items = const []]);
  final List<WardrobeItem> items;

  @override
  Future<List<WardrobeItem>> build() async => items;
  @override
  Future<void> refresh() async {}
}

class Tags extends WardrobeTagsController {
  @override
  Future<List<WardrobeTag>> build() async => [];
  @override
  Future<void> refresh() async {}
}

class MemoryConversations extends ConversationController {
  final stored = <AssistantConversation>[];
  @override
  Future<List<AssistantConversation>> build() async => [...stored];
  @override
  Future<void> refresh() async {}
  @override
  Future<void> save(
    AssistantConversation value, {
    String? expectedContent,
  }) async {
    final current = stored.where((r) => r.id == value.id).firstOrNull;
    if (current != null &&
        expectedContent != null &&
        current.toMap()['content_json'] != expectedContent) {
      throw const SyncConflictException('会话已更新');
    }
    stored.removeWhere((r) => r.id == value.id);
    stored.add(value);
    state = AsyncData([...stored]);
  }

  @override
  Future<void> remove(String id) async {
    stored.removeWhere((r) => r.id == id);
    state = AsyncData([...stored]);
  }
}

class EmptyOutfits extends OutfitController {
  @override
  Future<List<Outfit>> build() async => [];
}

class TestAssistant implements AssistantRepository {
  final histories = <List<AssistantTurn>>[];
  bool fail = false;
  String? responseText;
  Completer<AssistantTurn>? pending;
  final messages = <String>[];
  final counts = <int?>[];
  final sessions = <String?>[];
  @override
  Future<AssistantTurn> send({
    required String ownerId,
    required String message,
    required List<AssistantTurn> history,
    String? requiredItemId,
    String? sessionId,
    int? outfitCount,
  }) async {
    histories.add(List.of(history));
    messages.add(message);
    counts.add(outfitCount);
    sessions.add(sessionId);
    if (pending != null) return pending!.future;
    if (fail) throw Exception('服务暂不可用');
    return AssistantTurn(
      role: 'assistant',
      text: responseText ?? '请继续调整',
      proposals: [
        OutfitProposal(
          id: 'p-${histories.length}',
          title: histories.length == 1 ? '轻松通勤' : '调整后的通勤',
          reason: '适合日常',
          itemIds: ['a'],
        ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MultipleAssistant extends TestAssistant {
  @override
  Future<AssistantTurn> send({
    required String ownerId,
    required String message,
    required List<AssistantTurn> history,
    String? requiredItemId,
    String? sessionId,
    int? outfitCount,
  }) async {
    await super.send(
      ownerId: ownerId,
      message: message,
      history: history,
      requiredItemId: requiredItemId,
      sessionId: sessionId,
      outfitCount: outfitCount,
    );
    return AssistantTurn(
      role: 'assistant',
      text: '准备了三套搭配',
      proposals: [
        for (final index in [1, 2, 3])
          OutfitProposal(
            id: 'p-$index',
            title: '搭配方案$index',
            reason: '',
            itemIds: ['a'],
          ),
      ],
    );
  }
}

void main() {
  testWidgets('replacing a draft item updates only that proposal', (
    tester,
  ) async {
    final repository = MultipleAssistant();
    final history = MemoryConversations();
    final now = DateTime(2026);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          conversationsProvider.overrideWith(() => history),
          outfitsProvider.overrideWith(EmptyOutfits.new),
          authSessionProvider.overrideWith(SignedIn.new),
          wardrobeItemsProvider.overrideWith(
            () => Items([
              WardrobeItem(
                id: 'a',
                name: '白衬衫',
                createdAt: now,
                updatedAt: now,
              ),
              WardrobeItem(
                id: 'b',
                name: '蓝衬衫',
                createdAt: now,
                updatedAt: now,
              ),
            ]),
          ),
          wardrobeTagsProvider.overrideWith(Tags.new),
          assistantRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(home: AssistantScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '通勤');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('搭配方案3'),
      160,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final card = find
        .ancestor(of: find.text('搭配方案3'), matching: find.byType(Container))
        .first;
    final replace = find.descendant(
      of: card,
      matching: find.byTooltip('换一件 · 白衬衫'),
    );
    await tester.ensureVisible(replace);
    await tester.tap(replace);
    await tester.pumpAndSettle();
    expect(find.text('替换「白衬衫」'), findsOneWidget);
    await tester.tap(find.text('蓝衬衫'));
    await tester.pumpAndSettle();
    expect(history.stored.single.turns.last.proposals.map((p) => p.itemIds), [
      ['a'],
      ['a'],
      ['b'],
    ]);
    expect(history.stored.single.turns.last.proposals.map((p) => p.title), [
      '搭配方案1',
      '搭配方案2',
      '蓝衬衫',
    ]);
    expect(find.text('搭配方案3'), findsNothing);
    expect(repository.messages, ['通勤']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'count selector sends three and rejecting one card leaves the others unchanged',
    (tester) async {
      final repository = MultipleAssistant();
      final history = MemoryConversations();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(() => history),
            outfitsProvider.overrideWith(EmptyOutfits.new),
            authSessionProvider.overrideWith(SignedIn.new),
            wardrobeItemsProvider.overrideWith(Items.new),
            wardrobeTagsProvider.overrideWith(Tags.new),
            assistantRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: AssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 套'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '通勤');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(repository.counts, [3]);
      expect(repository.sessions.single, history.stored.single.id);
      expect(history.stored.single.turns.last.proposals, hasLength(3));
      await tester.ensureVisible(find.text('搭配方案2'));
      await tester.pumpAndSettle();
      final card = find
          .ancestor(of: find.text('搭配方案2'), matching: find.byType(Container))
          .first;
      final reject = find.descendant(of: card, matching: find.text('不采用'));
      await tester.ensureVisible(reject);
      await tester.pumpAndSettle();
      await tester.tap(reject);
      await tester.pumpAndSettle();
      await tester.tap(find.text('先不采用'));
      await tester.pumpAndSettle();
      expect(history.stored.single.turns.last.proposals.map((p) => p.status), [
        'draft',
        'rejected',
        'draft',
      ]);
      expect(find.byTooltip('生成 1 套搭配'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Markdown, rejection and historical context survive new conversation and reopening',
    (tester) async {
      final repository = TestAssistant()
        ..responseText = '**搭配建议**\n- **白衬衫**更清爽';
      final history = MemoryConversations();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(() => history),
            outfitsProvider.overrideWith(EmptyOutfits.new),
            authSessionProvider.overrideWith(SignedIn.new),
            wardrobeItemsProvider.overrideWith(Items.new),
            wardrobeTagsProvider.overrideWith(Tags.new),
            assistantRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: AssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final appbar = tester.widget<AppBar>(find.byType(AppBar));
      expect(appbar.leadingWidth, 44);
      expect(appbar.titleSpacing, 0);
      await tester.enterText(find.byType(TextField), '通勤');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(history.stored, hasLength(1));
      expect(find.textContaining('**'), findsNothing);
      final response = find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.textSpan?.toPlainText() == '搭配建议\n• 白衬衫更清爽',
      );
      await tester.scrollUntilVisible(
        response,
        -160,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(response, findsOneWidget);
      await tester.ensureVisible(find.text('不采用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('不采用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('风格不喜欢'));
      await tester.pumpAndSettle();
      expect(
        history.stored.single.turns.last.proposals.single.status,
        'rejected',
      );
      expect(
        history.stored.single.turns.last.proposals.single.feedback,
        '风格不喜欢',
      );
      await tester.tap(find.text('新对话'));
      await tester.pumpAndSettle();
      expect(find.text('轻松通勤'), findsNothing);
      expect(history.stored, hasLength(1));
      await tester.tap(find.byTooltip('会话与偏好'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史会话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('通勤'));
      await tester.pumpAndSettle();
      expect(find.text('轻松通勤'), findsOneWidget);
      final original = history.stored.single;
      final external = AssistantConversation(
        id: original.id,
        title: original.title,
        createdAt: original.createdAt,
        updatedAt: DateTime.now(),
        turns: [
          ...original.turns,
          const AssistantTurn(role: 'user', text: '其他设备的新消息'),
        ],
      );
      history.stored
        ..clear()
        ..add(external);
      history.state = AsyncData([...history.stored]);
      await tester.enterText(find.byType(TextField), '换一个方向');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(repository.histories.last, hasLength(2));
      expect(
        repository.histories.last.last.proposals.single.status,
        'rejected',
      );
      expect(history.stored, hasLength(2));
      expect(history.stored.first.turns.last.text, '其他设备的新消息');
      expect(history.stored.last.turns, hasLength(4));
      expect(find.textContaining('另存为新会话'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'first and follow-up user bubbles appear before model replies and input clears immediately',
    (tester) async {
      final repository = TestAssistant()..pending = Completer<AssistantTurn>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(MemoryConversations.new),
            outfitsProvider.overrideWith(EmptyOutfits.new),
            authSessionProvider.overrideWith(SignedIn.new),
            wardrobeItemsProvider.overrideWith(Items.new),
            wardrobeTagsProvider.overrideWith(Tags.new),
            assistantRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: AssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '日常通勤');
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      expect(find.text('日常通勤'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('正在查找衣物并整理搭配…'), findsOneWidget);
      repository.pending!.complete(
        const AssistantTurn(role: 'assistant', text: '第一套建议'),
      );
      await tester.pumpAndSettle();
      repository.pending = Completer<AssistantTurn>();
      await tester.enterText(find.byType(TextField), '保留上衣，换条裤子');
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('保留上衣，换条裤子'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(repository.histories.last.map((t) => t.text), ['日常通勤', '第一套建议']);
      expect(find.text('正在查找衣物并整理搭配…'), findsOneWidget);
      repository.pending!.complete(
        const AssistantTurn(role: 'assistant', text: '已换成更休闲的裤子'),
      );
      await tester.pumpAndSettle();
      expect(find.text('保留上衣，换条裤子'), findsOneWidget);
      expect(find.text('已换成更休闲的裤子'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'follow-up preserves context and failed visible messages retry without duplication',
    (tester) async {
      final repository = TestAssistant();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(MemoryConversations.new),
            outfitsProvider.overrideWith(EmptyOutfits.new),
            authSessionProvider.overrideWith(SignedIn.new),
            wardrobeItemsProvider.overrideWith(Items.new),
            wardrobeTagsProvider.overrideWith(Tags.new),
            assistantRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: AssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '通勤');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(find.text('轻松通勤'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '保留上衣，换裤子');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(find.text('调整后的通勤'), findsOneWidget);
      expect(repository.histories[1].length, 2);
      expect(repository.histories[1].last.proposals.single.itemIds, ['a']);
      repository.fail = true;
      await tester.enterText(find.byType(TextField), '再休闲一点');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(find.text('再休闲一点'), findsOneWidget);
      expect(repository.histories.last.length, 4);
      expect(find.textContaining('服务暂不可用'), findsOneWidget);
      repository.fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(repository.histories.last.length, 4);
      expect(repository.messages.last, '再休闲一点');
      // The expanded result may move the previous bubble above the viewport.
      await tester.scrollUntilVisible(
        find.text('再休闲一点'),
        -150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('再休闲一点'), findsOneWidget);
      expect(find.text('重试'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
