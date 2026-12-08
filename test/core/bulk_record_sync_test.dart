import 'dart:convert';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/sync/sync_collection.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:diexu/features/outfits/domain/outfit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'storage_sync_regression_test.dart' show Journal, Server;

const categories = [
  WardrobeTag(id: 'parent', name: '上装', sortOrder: 0),
  WardrobeTag(id: 'child', name: '吊带', parentId: 'parent', sortOrder: 0),
];

class ClothingTags extends WardrobeTagsController {
  @override
  Future<List<WardrobeTag>> build() async => categories;
}

class LookTags extends OutfitTagsController {
  @override
  Future<List<WardrobeTag>> build() async => categories;
}

SyncCollection<T> source<T>(
  String name,
  Journal journal,
  Server server,
  Map<String, Map<String, Object?>> local,
  T Function(Map<String, Object?>) decode,
  bool Function() offline,
) => SyncCollection<T>(
  name: name,
  journal: journal,
  executor: SerialExecutor(),
  readLocal: () async => local.values.map(decode).toList(),
  applyLocal: (command) async {
    if (command['op'] == 'delete') {
      local.remove(command['id']);
    } else {
      final value = Map<String, Object?>.from(command['value'] as Map);
      local[value['id'] as String] = value;
    }
  },
  applyRemote: (_) async {},
  commitRemote: (command) async {
    if (offline()) throw StateError('offline');
    return server.commit(command);
  },
  fetchRemote: () async => server.values.values.map(decode).toList(),
  fetchSnapshot: () async {
    final snapshot = await server.snapshot();
    return RemoteSnapshot(
      snapshot.values.map(decode).toList(),
      snapshot.versions,
      deleted: snapshot.deleted,
    );
  },
  replaceLocal: (values) async {
    local.clear();
    for (final value in values) {
      final map = value is WardrobeItem
          ? value.toMap()
          : (value as Outfit).toMap();
      local[map['id'] as String] = map;
    }
  },
);
void main() {
  for (final looks in [false, true]) {
    test(
      '${looks ? 'outfit' : 'item'} bulk moves and deletes keep fields, queue offline changes and synchronize all rows',
      () async {
        final server = Server();
        final journal = Journal();
        final local = <String, Map<String, Object?>>{};
        var offline = false;
        final now = DateTime(2026);
        for (final id in ['a', 'b', 'untouched']) {
          final row = looks
              ? Outfit(
                  id: id,
                  name: 'name-$id',
                  occasion: '',
                  season: '',
                  tags: [],
                  notes: 'keep',
                  entries: const [OutfitEntry(itemId: 'shirt', name: 'shirt')],
                  createdAt: now,
                  updatedAt: now,
                  syncVersion: 1,
                ).toMap()
              : WardrobeItem(
                  id: id,
                  name: 'name-$id',
                  brand: 'keep-brand',
                  price: 123,
                  color: '蓝色',
                  notes: 'keep',
                  createdAt: now,
                  updatedAt: now,
                  syncVersion: 1,
                ).toMap();
          local[id] = row;
          server.values[id] = row;
          server.versions[id] = 1;
        }
        final itemSource = source(
          'items',
          journal,
          server,
          local,
          WardrobeItem.fromMap,
          () => offline,
        );
        final lookSource = source(
          'outfits',
          journal,
          server,
          local,
          Outfit.fromMap,
          () => offline,
        );
        final c = ProviderContainer(
          overrides: [
            wardrobeSyncProvider.overrideWithValue(itemSource),
            outfitSyncProvider.overrideWithValue(lookSource),
            wardrobeTagsProvider.overrideWith(ClothingTags.new),
            outfitTagsProvider.overrideWith(LookTags.new),
          ],
        );
        addTearDown(c.dispose);
        if (looks) {
          await c.read(outfitsProvider.future);
          final controller = c.read(outfitsProvider.notifier);
          await controller.refresh();
          offline = true;
          await controller.moveMany({'a', 'b'}, ['child']);
          await controller.refresh();
          expect((journal.state['pending'] as List).length, 2);
          expect(server.values['a']!['tags'], isEmpty);
          offline = false;
          await controller.refresh();
          expect(server.values['a']!['tags'], containsAll(['parent', 'child']));
          expect(server.values['a']!['entries'], hasLength(1));
          await controller.removeMany({'a', 'b'});
          await controller.refresh();
        } else {
          await c.read(wardrobeItemsProvider.future);
          final controller = c.read(wardrobeItemsProvider.notifier);
          await controller.refresh();
          offline = true;
          await controller.moveMany({'a', 'b'}, ['child']);
          await controller.refresh();
          expect((journal.state['pending'] as List).length, 2);
          expect(server.values['a']!['tag_ids_json'], '[]');
          offline = false;
          await controller.refresh();
          expect(
            jsonDecode(server.values['a']!['tag_ids_json'] as String),
            containsAll(['parent', 'child']),
          );
          expect(server.values['a']!['price'], 123);
          expect(server.values['a']!['brand'], 'keep-brand');
          await controller.removeMany({'a', 'b'});
          await controller.refresh();
        }
        expect(server.values.keys, {'untouched'});
        expect((journal.state['pending'] as List), isEmpty);
      },
    );
  }
}
