import 'package:diexu/core/widgets/zoomable_photo.dart';
import 'package:diexu/features/outfits/presentation/personal_avatars_screen.dart';
import 'package:diexu/features/outfits/presentation/try_on_screen.dart';
import 'core/batch_import_test.dart' show DraftDatabase, DraftImages;
import 'package:diexu/features/wardrobe/domain/item_details.dart';
import 'package:diexu/app.dart';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/widgets/category_bar.dart';
import 'package:diexu/core/widgets/record_selection.dart';
import 'package:diexu/core/widgets/selection_mark.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:diexu/core/widgets/detail_photo_gallery.dart';
import 'ui_repair_layout_test.dart' show capture;
import 'package:diexu/core/theme/app_theme.dart';
import 'package:diexu/core/widgets/detail_layout.dart';
import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/features/settings/presentation/settings_screen.dart';
import 'package:diexu/core/widgets/empty_state.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:diexu/features/outfits/domain/outfit.dart';
import 'package:diexu/features/outfits/presentation/outfit_form_screen.dart';
import 'package:diexu/features/outfits/presentation/outfit_detail_screen.dart';
import 'package:diexu/features/search/presentation/search_results_screen.dart';
import 'package:diexu/features/settings/domain/user_profile.dart';
import 'package:diexu/features/shell/app_shell.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:diexu/features/wardrobe/presentation/item_detail_screen.dart';
import 'package:diexu/features/wardrobe/presentation/item_form_screen.dart';
import 'package:diexu/features/wardrobe/presentation/wardrobe_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class SignedOut extends AuthSessionController {
  @override
  Future<AuthUser?> build() async => null;
}

class _TestWardrobe extends WardrobeController {
  _TestWardrobe([this.initial = const []]);
  final List<WardrobeItem> initial;

  @override
  Future<List<WardrobeItem>> build() async => initial;

  @override
  Future<void> save(WardrobeItem item) async {
    final items = await future;
    state = AsyncData([...items.where((entry) => entry.id != item.id), item]);
  }

  @override
  Future<void> saveEdited(WardrobeItem base, WardrobeItem draft) => save(draft);

  @override
  Future<void> updateAttribute(
    WardrobeItem before,
    String field,
    Object value,
  ) async {
    final current = (await future).singleWhere((i) => i.id == before.id);
    final map = current.toMap();
    if ({'color', 'brand', 'price', 'notes'}.contains(field)) {
      map[field] = value;
    } else {
      map['details_json'] = jsonEncode({
        ...current.details.values,
        field: value,
      });
    }
    await save(WardrobeItem.fromMap(map));
  }

  @override
  Future<void> removeMany(Set<String> ids) async => state = AsyncData(
    (await future).where((row) => !ids.contains(row.id)).toList(),
  );
  @override
  Future<void> moveMany(Set<String> ids, List<String> tags) async =>
      state = AsyncData(
        (await future)
            .map(
              (row) => ids.contains(row.id)
                  ? WardrobeItem.fromMap({
                      ...row.toMap(),
                      'tag_ids_json': jsonEncode(tags),
                    })
                  : row,
            )
            .toList(),
      );
  void replace(List<WardrobeItem> items) => state = AsyncData(items);
  void fail() => state = AsyncError(StateError('offline'), StackTrace.current);
}

class _TestTags extends WardrobeTagsController {
  _TestTags([this.initial = const []]);
  final List<WardrobeTag> initial;
  var reorderCount = 0;

  @override
  Future<List<WardrobeTag>> build() async => initial;

  void fail() => state = AsyncError(StateError('offline'), StackTrace.current);

  @override
  Future<void> save(WardrobeTag tag) async {
    final tags = await future;
    validateTagName(tag, tags);
    state = AsyncData([...tags.where((entry) => entry.id != tag.id), tag]);
  }

  @override
  Future<void> reorder(List<WardrobeTag> tags) async {
    reorderCount++;
    state = AsyncData(tags);
  }
}

class _TestOutfits extends OutfitController {
  _TestOutfits([this.initial = const []]);
  final List<Outfit> initial;
  @override
  Future<List<Outfit>> build() async => initial;
  @override
  Future<void> save(Outfit outfit) async => state = AsyncData([
    ...(await future).where((row) => row.id != outfit.id),
    outfit,
  ]);
  @override
  Future<void> remove(String id) async => state = AsyncData(
    (await future).where((outfit) => outfit.id != id).toList(),
  );
  @override
  Future<void> removeMany(Set<String> ids) async => state = AsyncData(
    (await future).where((row) => !ids.contains(row.id)).toList(),
  );
  @override
  Future<void> moveMany(Set<String> ids, List<String> tags) async =>
      state = AsyncData(
        (await future)
            .map(
              (row) => ids.contains(row.id)
                  ? Outfit.fromMap({...row.toMap(), 'tags': tags})
                  : row,
            )
            .toList(),
      );
}

class _TestOutfitTags extends OutfitTagsController {
  @override
  Future<List<WardrobeTag>> build() async => [];
  @override
  Future<void> save(WardrobeTag tag) async {
    final current = await future;
    validateTagName(tag, current);
    state = AsyncData([...current.where((row) => row.id != tag.id), tag]);
  }
}

class _TestProfile extends UserProfileController {
  @override
  Future<UserProfile> build() async => UserProfile.defaults;
  @override
  Future<void> save(UserProfile profile) async => state = AsyncData(profile);
}

const _tags = [
  WardrobeTag(id: 'tops', name: '上装', sortOrder: 0),
  WardrobeTag(id: 'bottoms', name: '下装', sortOrder: 1),
  WardrobeTag(id: 'shirts', name: '衬衫', parentId: 'tops', sortOrder: 0),
];

final _items = [
  WardrobeItem(
    id: 'shirt',
    name: '白衬衫',
    tagIds: ['shirts'],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  ),
  WardrobeItem(
    id: 'trousers',
    name: '直筒裤',
    tagIds: ['bottoms'],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  ),
];

Future<void> _pumpWardrobe(
  WidgetTester tester, {
  _TestWardrobe? items,
  _TestTags? tags,
  bool shell = false,
  GlobalKey? captureKey,
  _TestOutfits? outfits,
}) async {
  shellTabIndex.value = 0;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(DraftDatabase('test')),
        authSessionProvider.overrideWith(SignedOut.new),
        wardrobeItemsProvider.overrideWith(() => items ?? _TestWardrobe()),
        wardrobeTagsProvider.overrideWith(() => tags ?? _TestTags()),
        outfitsProvider.overrideWith(() => outfits ?? _TestOutfits()),
        outfitTagsProvider.overrideWith(_TestOutfitTags.new),
        userProfileProvider.overrideWith(_TestProfile.new),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        builder: captureKey == null
            ? null
            : (context, child) =>
                  RepaintBoundary(key: captureKey, child: child!),
        home: shell ? const AppShell() : const WardrobeScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('personal avatar modes show only their own fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(DraftDatabase('test'))],
        child: const MaterialApp(
          home: PersonalAvatarsScreen(canGenerate: true, canEditPhoto: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('照片调整要求（选填）'), findsOneWidget);
    expect(find.text('描述你想生成的模特'), findsNothing);
    await tester.tap(find.text('替换背景'));
    await tester.pumpAndSettle();
    expect(find.text('新背景'), findsOneWidget);
    await tester.tap(find.text('虚拟形象'));
    await tester.pumpAndSettle();
    expect(find.text('描述你想生成的模特'), findsOneWidget);
    expect(find.text('新背景'), findsNothing);
    expect(find.text('照片调整要求（选填）'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('try-on history removes only the confirmed local record', (
    tester,
  ) async {
    final db = DraftDatabase('test');
    final images = DraftImages();
    await db.writeSyncState('try_on_history', {
      'results': [
        {'title': '要删除的试穿', 'path': 'photo-a', 'fingerprint': 'a'},
        {'title': '保留的试穿', 'path': 'photo-b', 'fingerprint': 'b'},
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          imageStoreProvider.overrideWithValue(images),
          authSessionProvider.overrideWith(SignedOut.new),
          wardrobeItemsProvider.overrideWith(_TestWardrobe.new),
          outfitsProvider.overrideWith(_TestOutfits.new),
        ],
        child: const MaterialApp(home: TryOnScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的模特'));
    await tester.pumpAndSettle();
    expect(find.text('我的模特'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is ZoomablePhoto && widget.path == 'photo-a',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭图片'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('关闭图片'));
    await tester.pumpAndSettle();

    final menu = find.byTooltip('试穿记录操作').first;
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(images.deleted, isEmpty);
    expect(find.text('要删除的试穿'), findsOneWidget);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('要删除的试穿'), findsNothing);
    expect(find.text('保留的试穿'), findsOneWidget);
    expect(images.deleted, ['photo-a']);
    expect(db.states['try_on_history']!['results'], [
      {'title': '保留的试穿', 'path': 'photo-b', 'fingerprint': 'b'},
    ]);
  });

  testWidgets(
    'item detail has bounded full photo, grouped attributes and one main action',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final pair in [
        ('SourceHanSansCN', 'assets/fonts/SourceHanSansCN-Normal.otf'),
        ('PingFang SC', 'assets/fonts/SourceHanSansCN-Normal.otf'),
        ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ('LXGWWenKai', 'assets/fonts/LXGWWenKai-Regular.ttf'),
      ]) {
        await (FontLoader(pair.$1)..addFont(rootBundle.load(pair.$2))).load();
      }
      final key = GlobalKey();
      final item = _items.first.copyWith(imagePaths: ['photo.png']);
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe([item]),
        tags: _TestTags(_tags),
        captureKey: key,
      );
      await tester.tap(find.text(item.name));
      await tester.pumpAndSettle();
      expect(find.text('单品详情'), findsOneWidget);
      expect(find.text('单品属性'), findsNothing);
      expect(find.text('补充'), findsOneWidget);
      expect(find.text('1 / 1'), findsNothing);
      expect(find.text('单品档案'), findsNothing);
      expect(
        tester
            .widget<DetailPhotoGallery>(find.byType(DetailPhotoGallery))
            .height,
        closeTo(844 * .33, 1),
      );
      expect(find.text('手动创建搭配'), findsNothing);
      expect(find.widgetWithText(FilledButton, '用这件创建搭配'), findsOneWidget);
      await capture(tester, key, 'item-detail-redesign');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detail status and color edit in place with no large facts card',
    (tester) async {
      final item = WardrobeItem.fromMap({
        ..._items.first.toMap(),
        'color': '灰色',
      });
      final records = _TestWardrobe([item]);
      await _pumpWardrobe(tester, items: records, tags: _TestTags(_tags));
      await tester.tap(find.text(item.name));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('可穿'));
      expect(find.byType(DetailFacts), findsNothing);
      expect(
        (tester.getCenter(find.text('可穿')).dy -
                tester.getCenter(find.text('灰色')).dy)
            .abs(),
        lessThan(5),
      );
      await tester.tap(find.text('可穿'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '待洗'));
      await tester.tap(find.text('保存').last);
      await tester.pumpAndSettle();
      expect(records.state.value!.single.details.status, 'laundry');
      expect(find.byType(ItemFormScreen), findsNothing);
      await tester.tap(find.text('灰色'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '蓝色'));
      await tester.tap(find.text('保存').last);
      await tester.pumpAndSettle();
      expect(find.text('蓝色'), findsOneWidget);
      expect(records.state.value!.single.details.status, 'laundry');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'item detail offers seeded outfit creation and pinned assistant without auto-saving',
    (tester) async {
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe(_items),
        tags: _TestTags(_tags),
      );
      await tester.tap(find.text('白衬衫'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('用这件创建搭配'));
      await tester.tap(find.text('用这件创建搭配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI 帮我搭配'));
      await tester.pumpAndSettle();
      expect(find.text('保留：白衬衫'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('白衬衫'),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('用这件创建搭配'));
      await tester.tap(find.text('用这件创建搭配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动搭配'));
      await tester.pumpAndSettle();
      expect(find.text('白衬衫'), findsOneWidget);
      expect(find.byType(OutfitFormScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'attribute supplement stays underneath editors and refreshes values',
    (tester) async {
      final captureKey = GlobalKey();
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe(_items),
        tags: _TestTags(_tags),
        captureKey: captureKey,
      );
      await tester.tap(find.text('白衬衫'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('补充'));
      await tester.tap(find.text('补充'));
      await tester.pumpAndSettle();
      await capture(tester, captureKey, 'attribute-list');
      expect(find.text('已填写'), findsWidgets);
      expect(find.text('未填写'), findsWidgets);
      await tester.tap(find.text('厚薄'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      expect(find.text('补充属性'), findsOneWidget);
      await tester.tap(find.text('厚薄'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '厚实'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('补充属性'), findsOneWidget);
      expect(find.text('厚实'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'optional clothing attributes survive editing and display without layout overflow',
    (tester) async {
      final item = _items.first.copyWith(
        details: const ItemDetails({
          'size': 'M',
          'material': '100% 棉',
          'warmth': '轻薄',
          'status': 'laundry',
          'seasons': ['春季', '夏季'],
        }),
      );
      final items = _TestWardrobe([item]);
      await _pumpWardrobe(tester, items: items, tags: _TestTags(_tags));
      await tester.tap(find.text(item.name));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('待洗'));
      expect(find.text('待洗'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '用这件创建搭配'),
      );
      expect(button.onPressed, isNotNull);
      await tester.tap(find.byTooltip('编辑单品'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('100% 棉'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('100% 棉'), findsOneWidget);
      expect(find.text('M'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'record multi-select toolbar fits small screens and larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe(_items),
        tags: _TestTags(_tags),
        shell: true,
      );
      await tester.longPress(find.text('白衬衫'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordSelectionBar), findsOneWidget);
      expect(find.text('移除背景'), findsNothing);
      await tester.tap(find.text('图片处理'));
      await tester.pumpAndSettle();
      expect(find.text('移除背景'), findsOneWidget);
      expect(find.text('旋转 / 翻转'), findsOneWidget);
      await tester.tap(find.text('旋转 / 翻转'));
      await tester.pumpAndSettle();
      expect(find.text('批量图片编辑'), findsOneWidget);
      expect(find.text('90°'), findsOneWidget);
      expect(find.text('水平翻转'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(find.byType(RecordSelectionBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'long press wardrobe cards selects across cards, moves categories and confirms batch deletion',
    (tester) async {
      final items = _TestWardrobe(_items);
      await _pumpWardrobe(
        tester,
        items: items,
        tags: _TestTags(_tags),
        shell: true,
      );
      await tester.longPress(find.text('白衬衫'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordSelectionBar), findsOneWidget);
      expect(find.text('已选 1 项'), findsOneWidget);
      await tester.tap(
        find.ancestor(
          of: find.text('直筒裤'),
          matching: find.byType(SelectableRecord),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已选 2 项'), findsOneWidget);
      expect(find.byType(ItemDetailScreen), findsNothing);
      await tester.tap(find.text('移动分类'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is SelectionToggle && widget.label == '选择下装',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('移动'));
      await tester.pumpAndSettle();
      expect(
        items.state.value!.every(
          (item) => item.tagIds.length == 1 && item.tagIds.single == 'bottoms',
        ),
        true,
      );
      await tester.longPress(find.text('白衬衫'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选当前分类'));
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除 2 件衣物？'), findsOneWidget);
      expect(items.state.value!.length, 2);
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(items.state.value, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'outfit long press selects without opening detail and can cancel or batch delete',
    (tester) async {
      final outfits = _TestOutfits([
        for (var i = 0; i < 2; i++)
          Outfit(
            id: 'look$i',
            name: '搭配$i',
            occasion: '',
            season: '',
            tags: [],
            entries: const [OutfitEntry(name: '衬衫')],
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
      ]);
      await _pumpWardrobe(tester, shell: true, outfits: outfits);
      await tester.tap(find.text('搭配').last);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('搭配0'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.ancestor(
          of: find.text('搭配1'),
          matching: find.byType(SelectableRecord),
        ),
      );
      await tester.tap(
        find.ancestor(
          of: find.text('搭配1'),
          matching: find.byType(SelectableRecord),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已选 2 项'), findsOneWidget);
      expect(find.byType(OutfitDetailScreen), findsNothing);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除 2 套搭配？'), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(outfits.state.value!.length, 2);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(outfits.state.value, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'outfit tag dialog can close with focused keyboard without framework errors',
    (tester) async {
      await _pumpWardrobe(tester, shell: true);
      await tester.tap(find.text('搭配').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加分类'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '通勤');
      await tester.pump();
      await tester.tap(find.text('创建分类').last);
      await tester.pumpAndSettle();
      expect(find.text('通勤'), findsOneWidget);
      await tester.tap(find.text('通勤'));
      await tester.pumpAndSettle();
      final add = find.byTooltip('添加细分标签');
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('新增二级分类'), findsOneWidget);
      expect(find.text('所属分类：通勤'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('category-name-input')),
        '周五',
      );
      await tester.pump();
      await tester.tap(find.text('创建分类'));
      await tester.pumpAndSettle();
      final gap =
          tester.getTopLeft(add).dy - tester.getBottomLeft(find.text('周五')).dy;
      expect(gap, inExclusiveRange(0, 32));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('signed-out startup shows authentication without cloud access', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authSessionProvider.overrideWith(SignedOut.new)],
        child: const DiexuApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(TextFormField), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'short wardrobe keeps its single CTA scrollable without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 380);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpWardrobe(tester, shell: true);
      expect(find.text('把第一件衣服放进衣橱'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('添加第一件衣物'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加第一件衣物'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('录入单品'));
      await tester.pumpAndSettle();
      expect(find.byType(ItemFormScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('first item saves then restores FAB; returning preserves data', (
    tester,
  ) async {
    final items = _TestWardrobe();
    await _pumpWardrobe(tester, items: items);
    await tester.tap(find.text('添加第一件衣物'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('录入单品'));
    await tester.pumpAndSettle();
    final name = find.byKey(const ValueKey('item-name-input'));
    await tester.enterText(name, '第一件衬衫');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('保存单品'),
      250,
      scrollable: find
          .descendant(of: find.byType(Form), matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, '保存单品'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存单品'));
    await tester.pumpAndSettle();
    expect(find.byType(ItemFormScreen), findsNothing);
    expect(find.text('第一件衬衫'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('录入单品'));
    await tester.pumpAndSettle();
    expect(find.byType(ItemFormScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(items.state.value, hasLength(1));
    items.replace([]);
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('添加第一件衣物'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('classification filters parents, children and empty results', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pumpWardrobe(
      tester,
      items: _TestWardrobe(_items),
      tags: _TestTags([
        ..._tags,
        const WardrobeTag(id: 'coats', name: '外套', sortOrder: 2),
      ]),
    );
    await tester.tap(find.text('上装'));
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsOneWidget);
    expect(find.text('直筒裤'), findsNothing);
    await tester.tap(find.text('衬衫').first);
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsOneWidget);
    await tester.tap(find.text('下装'));
    await tester.pumpAndSettle();
    expect(find.text('直筒裤'), findsOneWidget);
    expect(find.text('白衬衫'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('外套'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ReorderableListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('外套'));
    await tester.pumpAndSettle();
    expect(find.text('这个分类还没有衣物'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'category editing keeps pills aligned and pins delete to the corner',
    (tester) async {
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe(_items),
        tags: _TestTags(_tags),
      );
      await tester.tap(find.text('上装'));
      await tester.pumpAndSettle();
      final secondary = find.byType(SecondaryCategoryBar);
      Finder pill(String label, {Finder? within}) {
        final text = find.text(label);
        return find
            .ancestor(
              of: within == null
                  ? text
                  : find.descendant(of: within, matching: text),
              matching: find.byWidgetPredicate(
                (widget) => widget is Material && widget.shape is StadiumBorder,
              ),
            )
            .first;
      }

      final all = pill('全部', within: secondary);
      final child = pill('衬衫', within: secondary);
      final primary = pill('上装');
      final childSize = tester.getSize(child);
      final primarySize = tester.getSize(primary);
      expect(tester.getSize(all), childSize);

      await tester.longPress(
        find.descendant(of: secondary, matching: find.text('衬衫')),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(all), childSize);
      expect(tester.getSize(child), childSize);
      expect(tester.getSize(primary), primarySize);
      expect(find.byTooltip('删除分类 全部'), findsNothing);
      for (final (label, category) in [('上装', primary), ('衬衫', child)]) {
        final delete = find.byTooltip('删除分类 $label');
        final icon = find.descendant(
          of: delete,
          matching: find.byIcon(Icons.close_rounded),
        );
        final bounds = tester.getRect(category);
        final center = tester.getCenter(icon);
        expect((center.dx - bounds.right).abs(), lessThan(6));
        expect((center.dy - bounds.top).abs(), lessThan(6));
      }
      await tester.tap(find.byTooltip('删除分类 衬衫'));
      await tester.pumpAndSettle();
      expect(find.text('删除标签？'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sorting changes visible order and keeps the item count', (
    tester,
  ) async {
    final older = _items.first;
    final newer = WardrobeItem(
      id: 'newer',
      name: 'A 外套',
      tagIds: ['bottoms'],
      createdAt: DateTime(2026, 2),
      updatedAt: DateTime(2026, 2),
    );
    await _pumpWardrobe(
      tester,
      items: _TestWardrobe([older, newer]),
      tags: _TestTags(_tags),
    );
    List<String> visibleNames() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(GridView),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data!)
        .where((name) => [older.name, newer.name].contains(name))
        .toList();
    expect(find.text('共 2 件'), findsOneWidget);
    expect(visibleNames(), [newer.name, older.name]);
    await tester.tap(find.text('最近添加'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('最早添加'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    expect(visibleNames(), [older.name, newer.name]);
    await tester.tap(find.text('最早添加'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('名称排序'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    expect(visibleNames(), [newer.name, older.name]);
    await tester.tap(find.text('下装').first);
    await tester.pumpAndSettle();
    expect(find.text('共 1 件'), findsOneWidget);
    expect(find.text(older.name), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('collection fits narrow and wide screens with larger text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final width in [320.0, 390.0, 1024.0]) {
      tester.view.physicalSize = Size(width, 844);
      await _pumpWardrobe(
        tester,
        items: _TestWardrobe(_items),
        tags: _TestTags(_tags),
        shell: true,
      );
      expect(find.text('白衬衫'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('上装'));
      await tester.pumpAndSettle();
      expect(find.text('共 1 件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('add classification still saves a primary tag', (tester) async {
    final tags = _TestTags();
    await _pumpWardrobe(tester, tags: tags);
    await tester.tap(find.byTooltip('添加分类'));
    await tester.pumpAndSettle();
    expect(find.text('新增一级分类'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('category-name-input')),
      '外套',
    );
    await tester.pump();
    await tester.tap(find.text('创建分类'));
    await tester.pumpAndSettle();
    expect(tags.state.value!.single.name, '外套');
    expect(tags.state.value!.single.parentId, isNull);
    expect(find.text('外套'), findsOneWidget);
    await tester.tap(find.text('外套'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加细分标签'));
    await tester.pumpAndSettle();
    expect(find.text('新增二级分类'), findsOneWidget);
    expect(find.text('所属分类：外套'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('category-name-input')),
      '风衣',
    );
    await tester.pump();
    await tester.tap(find.text('创建分类'));
    await tester.pumpAndSettle();
    expect(tags.state.value!.last.parentId, tags.state.value!.first.id);
    final addTop = tester.getTopLeft(find.byTooltip('添加细分标签')).dy;
    final childBottom = tester.getBottomLeft(find.text('风衣')).dy;
    expect(addTop, greaterThan(childBottom));
    expect(addTop - childBottom, lessThan(32));

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search and item detail navigation remain intact', (
    tester,
  ) async {
    await _pumpWardrobe(tester, items: _TestWardrobe(_items));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.byType(SearchResultsScreen), findsOneWidget);
    await tester.enterText(find.byType(TextField), '白衬衫');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('白衬衫')),
      findsOneWidget,
    );
    expect(find.text('直筒裤'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
    await tester.pumpAndSettle();
    await tester.tap(find.text('白衬衫'));
    await tester.pumpAndSettle();
    expect(find.byType(ItemDetailScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WardrobeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('wardrobe utilization follows primary and secondary tags', (
    tester,
  ) async {
    final date = DateTime(2026);
    await _pumpWardrobe(
      tester,
      items: _TestWardrobe(_items),
      tags: _TestTags(_tags),
      outfits: _TestOutfits([
        Outfit(
          id: 'shirt-outfit',
          name: '衬衫搭配',
          occasion: '',
          season: '',
          tags: [],
          entries: const [OutfitEntry(itemId: 'shirt', name: '白衬衫')],
          createdAt: date,
          updatedAt: date,
        ),
      ]),
    );
    final primary = find.byType(CategoryBar);
    final headerTop = tester.getTopLeft(primary).dy;
    expect(find.text('50%'), findsOneWidget);
    await tester.tap(find.text('上装'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SecondaryCategoryBar),
        matching: find.text('衬衫'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('细分单品'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.text('下装'));
    await tester.pumpAndSettle();
    expect(find.text('0%'), findsOneWidget);
    expect(tester.getTopLeft(primary).dy, headerTop);
    await tester.tap(find.descendant(of: primary, matching: find.text('全部')));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collection headers stay aligned when switching tabs and tags', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _pumpWardrobe(tester, shell: true, tags: _TestTags(_tags));
    final primary = find.byType(CategoryBar);
    final secondary = find.byType(SecondaryCategoryBar);
    final headerTop = tester.getTopLeft(primary).dy;
    expect(find.text('全部单品  0'), findsOneWidget);
    final sortPosition = tester.getTopLeft(find.text('最近添加'));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(WardrobeScreen)),
    );
    final outfitTags = container.read(outfitTagsProvider.notifier);
    await outfitTags.save(
      const WardrobeTag(id: 'casual', name: '休闲', sortOrder: 0),
    );
    await outfitTags.save(
      const WardrobeTag(
        id: 'weekend',
        name: '周末',
        parentId: 'casual',
        sortOrder: 0,
      ),
    );

    expect(find.text('WARDROBE'), findsOneWidget);
    await tester.tap(find.text('上装'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(primary).dy, headerTop);
    final secondaryPosition = tester.getTopLeft(secondary);
    await tester.tap(find.text('衬衫'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(primary).dy, headerTop);

    await tester.tap(find.text('搭配').last);
    await tester.pumpAndSettle();
    expect(find.text('OUTFITS'), findsOneWidget);
    expect(find.text('全部搭配  0'), findsOneWidget);
    expect(tester.getTopLeft(find.text('最近添加')), sortPosition);
    await tester.tap(find.text('最近添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最早添加'));
    await tester.pumpAndSettle();
    expect(find.text('最早添加'), findsOneWidget);

    expect(tester.getTopLeft(primary).dy, headerTop);
    await tester.tap(find.text('休闲'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(secondary), secondaryPosition);
    await tester.tap(find.text('周末'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(primary).dy, headerTop);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'new outfit inherits the active category and appears after saving',
    (tester) async {
      final outfits = _TestOutfits();
      await _pumpWardrobe(
        tester,
        shell: true,
        items: _TestWardrobe(_items),
        outfits: outfits,
      );
      final tags = ProviderScope.containerOf(
        tester.element(find.byType(WardrobeScreen)),
      ).read(outfitTagsProvider.notifier);
      await tags.save(
        const WardrobeTag(id: 'autumn', name: '秋季', sortOrder: 0),
      );
      await tags.save(
        const WardrobeTag(
          id: 'late-autumn',
          parentId: 'autumn',
          name: '深秋',
          sortOrder: 0,
        ),
      );
      await tester.tap(find.text('搭配').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('秋季'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新搭配'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutfitFormScreen>(find.byType(OutfitFormScreen))
            .initialTagId,
        'autumn',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('深秋'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新搭配'));
      await tester.pumpAndSettle();
      expect(find.text('秋季 / 深秋'), findsOneWidget);
      expect(find.text('修改分类'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '深秋通勤');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('添加'));
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('白衬衫'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('保存搭配'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(OutfitFormScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('保存搭配'));
      await tester.pumpAndSettle();
      expect(find.byType(OutfitFormScreen), findsNothing);
      expect(find.text('深秋通勤'), findsOneWidget);
      expect(outfits.state.value?.single.tags, ['late-autumn']);
    },
  );

  testWidgets('outfits assistant opens without automatically saving', (
    tester,
  ) async {
    final outfits = _TestOutfits();
    await _pumpWardrobe(tester, shell: true, outfits: outfits);
    expect(find.text('搭配利用率'), findsOneWidget);
    expect(
      tester.getCenter(find.text('衣橱助手')).dx,
      lessThan(tester.getCenter(find.text('搭配利用率')).dx),
    );
    await tester.tap(find.text('衣橱助手'));
    await tester.pumpAndSettle();
    expect(find.text('新对话'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('搭配').last);
    await tester.pumpAndSettle();
    expect(find.text('创建第一套搭配'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    await tester.tap(find.text('去衣橱助手'));
    await tester.pumpAndSettle();
    expect(find.text('新对话'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
    expect(outfits.state.value, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建第一套搭配'));
    await tester.pumpAndSettle();
    expect(find.byType(OutfitFormScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'outfit empty, populated and assistant fit small screens and larger text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final outfit = Outfit(
        id: 'test',
        name: '周一的通勤搭配',
        occasion: '',
        season: '',
        tags: [],
        entries: const [OutfitEntry(name: '白衬衫')],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      for (final width in [320.0, 1024.0]) {
        tester.view.physicalSize = Size(width, 600);
        for (final initial in [
          <Outfit>[],
          [outfit],
        ]) {
          await _pumpWardrobe(
            tester,
            shell: true,
            outfits: _TestOutfits(initial),
          );
          await tester.tap(find.text('搭配').last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (initial.isNotEmpty) {
            expect(find.text(outfit.name), findsOneWidget);
            expect(find.byType(FloatingActionButton), findsOneWidget);
          }
          await tester.tap(find.text('虚拟试衣间'));
          await tester.pumpAndSettle();
          expect(find.text('选择一套搭配'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(
            find.text('去衣橱助手'),
            initial.isEmpty ? findsOneWidget : findsNothing,
          );
          await tester.tap(find.text('衣橱').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text('衣橱助手'));
          await tester.pumpAndSettle();
          expect(find.text('新对话'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pageBack();
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );

  testWidgets(
    'personal page opens real settings and keeps sync diagnostics out of the overview',
    (tester) async {
      await _pumpWardrobe(tester, shell: true);
      await tester.tap(find.text('个人').last);
      await tester.pumpAndSettle();
      expect(find.text('好友与搭配社区'), findsNothing);
      expect(find.text('离线可用'), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      container
          .read(syncStatusProvider.notifier)
          .update(
            'items',
            const SyncStatus(pending: 2, error: 'storage configuration error'),
          );
      await tester.pumpAndSettle();
      expect(find.text('2 项修改待同步'), findsOneWidget);
      expect(find.text('storage configuration error'), findsNothing);
      await tester.tap(find.text('2 项修改待同步'));
      await tester.pumpAndSettle();
      expect(find.text('storage configuration error'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      for (final title in ['隐私与数据', '使用帮助', '关于翻翻', '账号与安全']) {
        await tester.ensureVisible(find.text(title));
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        if (title == '隐私与数据') expect(find.text('仅在此设备保存'), findsOneWidget);
        if (title == '账号与安全') expect(find.text('未登录'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'sync conflicts require confirmation and deleted records cannot be forced back',
    (tester) async {
      await _pumpWardrobe(tester, shell: true);
      await tester.tap(find.text('个人').last);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      container
          .read(syncStatusProvider.notifier)
          .update(
            'items',
            const SyncStatus(
              pending: 2,
              error: '有冲突待处理',
              issues: [
                SyncIssue(
                  mutation: 'one',
                  label: '白衬衫',
                  message: '其他设备已更新',
                  conflict: true,
                  deleted: false,
                ),
                SyncIssue(
                  mutation: 'two',
                  label: '旧裤子',
                  message: '已在其他设备删除',
                  conflict: true,
                  deleted: true,
                ),
              ],
            ),
          );
      await tester.pumpAndSettle();
      await tester.tap(find.text('云同步'));
      await tester.pumpAndSettle();
      expect(find.text('保留本机版本'), findsOneWidget);
      expect(find.text('使用云端结果'), findsNWidgets(2));
      await tester.ensureVisible(find.text('保留本机版本'));
      await tester.tap(find.text('保留本机版本'));
      await tester.pumpAndSettle();
      expect(find.text('保留本机版本？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(syncStatusProvider)['items']!.pending, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('profile edit protects unsaved changes and saves edited fields', (
    tester,
  ) async {
    await _pumpWardrobe(tester, shell: true);
    await tester.tap(find.text('个人').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑资料 ›'));
    await tester.pumpAndSettle();
    expect(find.textContaining('diexu_local'), findsNothing);
    final save = find.widgetWithText(TextButton, '保存');
    expect(tester.widget<TextButton>(save).onPressed, isNull);
    await tester.enterText(find.byType(TextFormField).first, '新的昵称');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃本次修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('新的昵称'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('新的昵称'), findsOneWidget);
    expect(find.text('编辑资料 ›'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'profile labels stay outside fields with larger text and keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpWardrobe(tester, shell: true);
      await tester.tap(find.text('个人').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑资料 ›'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('昵称')).dy,
        lessThan(tester.getTopLeft(find.byType(TextFormField).first).dy),
      );
      expect(
        tester.getBottomLeft(find.text('个性签名')).dy,
        lessThan(tester.getTopLeft(find.byType(TextFormField).last).dy),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextFormField).last);
      await tester.enterText(find.byType(TextFormField).last, '新的签名');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.text('编辑资料 ›'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'personal page remains usable on narrow screens with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpWardrobe(tester, shell: true);
      await tester.tap(find.text('个人').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('关于翻翻'),
        160,
        scrollable: find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.drag(
        find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(ListView),
            )
            .first,
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于翻翻'));
      await tester.pumpAndSettle();
      expect(find.text('当前版本'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'detail layout keeps minute precision and handles long values with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const DetailHeading(
                    title: '一件名字比较长的蓝色冲锋衣套装',
                    category: '套装 · 户外',
                    kind: '单品档案',
                  ),
                  const DetailFacts(
                    values: [
                      ('品牌', '名字较长的品牌'),
                      ('颜色', '灰蓝色'),
                      ('购入价格', 'CNY 1234.50'),
                    ],
                  ),
                  DetailRecordTime(
                    created: DateTime(2026, 11, 12, 10, 44, 9),
                    updated: DateTime(2026, 11, 12, 16, 41, 27),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('更新于 2026.11.12 16:41'), 150);
      await tester.pumpAndSettle();
      expect(find.text('录入于 2026.11.12 10:44'), findsOneWidget);
      expect(find.text('更新于 2026.11.12 16:41'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'outfit detail distinguishes linked, missing and manual entries and confirms deletion',
    (tester) async {
      final outfit = Outfit(
        id: 'detail',
        name: '周末搭配',
        occasion: '',
        season: '',
        tags: [],
        entries: const [
          OutfitEntry(itemId: 'shirt', name: '旧名称'),
          OutfitEntry(itemId: 'missing', name: '旧单品'),
          OutfitEntry(name: '手动单品'),
        ],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final outfits = _TestOutfits([outfit]);
      final wardrobe = _TestWardrobe(_items);
      await _pumpWardrobe(
        tester,
        shell: true,
        outfits: outfits,
        items: wardrobe,
      );
      await tester.tap(find.text('搭配').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('周末搭配'));
      await tester.pumpAndSettle();
      expect(find.text('白衬衫'), findsOneWidget);
      expect(find.text('已从衣橱移除'), findsOneWidget);
      expect(find.text('未录入衣橱'), findsOneWidget);
      await tester.tap(find.text('白衬衫'));
      await tester.pumpAndSettle();
      expect(find.byType(ItemDetailScreen), findsOneWidget);
      expect(find.text('暂无说明'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除搭配'));
      await tester.pumpAndSettle();
      expect(outfits.state.value!.length, 1);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(OutfitDetailScreen), findsOneWidget);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除搭配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(outfits.state.value, isEmpty);
      expect(wardrobe.state.value!.length, 2);
      expect(find.byType(OutfitDetailScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('navigation switches tabs and preserves wardrobe selection', (
    tester,
  ) async {
    await _pumpWardrobe(
      tester,
      shell: true,
      items: _TestWardrobe(_items),
      tags: _TestTags(_tags),
    );
    await tester.tap(find.text('上装'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搭配'));
    await tester.pumpAndSettle();
    expect(shellTabIndex.value, 1);
    expect(find.text('虚拟试衣间'), findsOneWidget);
    await tester.tap(find.text('个人').last);
    await tester.pumpAndSettle();
    expect(shellTabIndex.value, 2);
    await tester.tap(find.text('衣橱').last);
    await tester.pumpAndSettle();
    expect(shellTabIndex.value, 0);
    expect(find.text('白衬衫'), findsOneWidget);
    expect(find.text('直筒裤'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('long-press reorders tags and leaves edit mode on tab switch', (
    tester,
  ) async {
    final tags = _TestTags(_tags);
    await _pumpWardrobe(tester, tags: tags, shell: true);
    final start = tester.getCenter(find.text('上装'));

    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byTooltip('删除分类 上装'), findsOneWidget);
    expect(find.byTooltip('删除分类 下装'), findsOneWidget);
    final end = tester.getCenter(find.text('下装'));
    await gesture.moveTo(end + const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tags.reorderCount, 1);
    expect(find.byIcon(Icons.close_rounded), findsWidgets);
    await tester.longPress(find.text('上装').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('搭配'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('衣橱').last);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.byTooltip('添加分类'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tag error in an empty wardrobe retains the recording entry', (
    tester,
  ) async {
    final tags = _TestTags();
    await _pumpWardrobe(tester, tags: tags);
    tags.fail();
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('录入单品'));
    await tester.pumpAndSettle();
    expect(find.byType(ItemFormScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('error state retains recording entry', (tester) async {
    final items = _TestWardrobe();
    await _pumpWardrobe(tester, items: items);
    items.fail();
    await tester.pumpAndSettle();
    expect(find.text('衣橱加载失败'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shared empty state supports unbounded sliver height', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.search_off,
                  title: '没有找到单品',
                  message: '试试更换关键词或标签。',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
