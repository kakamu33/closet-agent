import 'package:diexu/features/wardrobe/domain/item_details.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:diexu/core/database/app_database_native.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_canvas_layout.dart';
import 'package:diexu/features/outfits/domain/outfit.dart';

void main() {
  late Directory directory;
  late AppDatabase db;
  final now = DateTime.utc(2026);
  WardrobeItem item(String id, [String name = 'shirt']) =>
      WardrobeItem(id: id, name: name, createdAt: now, updatedAt: now);
  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('closet-db-test');
    await databaseFactory.setDatabasesPath(directory.path);
    db = AppDatabase(userId: 'alice');
  });
  tearDown(() async {
    await (await db.instance).close();
    await directory.delete(recursive: true);
  });

  test(
    'optional item details and original media survive save, reopen and replacement',
    () async {
      final details = ItemDetails({
        'size': 'M',
        'material': '棉',
        'warmth': '轻薄',
        'status': 'laundry',
        'seasons': ['夏季'],
        'originals': {'edited.png': 'original.png'},
        'future_field': 'preserved',
      });
      await db.saveItem(item('facts').copyWith(details: details));
      await (await db.instance).close();
      db = AppDatabase(userId: 'alice');
      final saved = (await db.items()).single;
      expect(saved.details.values, details.values);
      await db.replaceItems([saved.copyWith(name: 'renamed')]);
      expect((await db.items()).single.details.values, details.values);
    },
  );
  test(
    'editing and refreshing items preserves layout and outfit link',
    () async {
      await db.saveItem(item('a'));
      await db.saveCanvasLayout(
        WardrobeCanvasLayout(itemId: 'a', x: 12, y: 34, updatedAt: now),
      );
      await db.saveOutfit(
        Outfit(
          id: 'outfit',
          name: 'look',
          occasion: '',
          season: '',
          tags: [],
          entries: [const OutfitEntry(itemId: 'a', name: 'shirt')],
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.saveItem(item('a', 'updated'));
      expect((await db.canvasLayouts()).single.x, 12);
      await db.replaceItems([item('a', 'remote')]);
      expect((await db.canvasLayouts()).single.y, 34);
      expect((await db.outfits()).single.entries.single.itemId, 'a');
      await db.replaceItems([]);
      expect(await db.canvasLayouts(), isEmpty);
      expect((await db.outfits()).single.entries.single.itemId, isNull);
    },
  );

  test('accounts use separate files and empty tags stay empty', () async {
    await db.saveItem(item('a'));
    await db.replaceTags([]);
    expect(await db.tags(), isEmpty);
    final bob = AppDatabase(userId: 'bob');
    expect(await bob.items(), isEmpty);
    await (await bob.instance).close();
    expect((await db.items()).single.id, 'a');
  });

  test('journal persists across database instances', () async {
    await db.writeSyncState('items', {
      'pending': [
        {'op': 'delete', 'id': 'a'},
      ],
    });
    await (await db.instance).close();
    db = AppDatabase(userId: 'alice');
    expect((await db.readSyncState('items'))!['pending'], hasLength(1));
  });
  test(
    'legacy cache is claimed once and cannot migrate into a second account',
    () async {
      final legacy = AppDatabase();
      await legacy.saveItem(item('legacy'));
      await (await legacy.instance).close();
      await db.importLegacyData(confirmed: true);
      expect((await db.items()).single.id, 'legacy');
      final bob = AppDatabase(userId: 'bob');
      await bob.importLegacyData(confirmed: true);
      expect(await bob.items(), isEmpty);
      await (await bob.instance).close();
    },
  );
}
