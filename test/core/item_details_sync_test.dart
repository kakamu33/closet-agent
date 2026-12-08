import 'dart:convert';
import 'dart:typed_data';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/item_details.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'batch_import_test.dart' show DraftDatabase;
import 'profile_sync_test.dart' show ProfileAuth, ProfileAccount;
import 'cloud_media_test.dart' show MemoryImages;

class ItemDb extends DraftDatabase {
  ItemDb() : super('10001');
  List<WardrobeItem> rows = [];
  @override
  Future<List<WardrobeItem>> items() async => [...rows];
  @override
  Future<void> replaceItems(List<WardrobeItem> values) async {
    rows = [...values];
  }

  @override
  Future<void> saveItem(WardrobeItem item) async {
    rows = [...rows.where((v) => v.id != item.id), item];
  }

  @override
  Future<void> acknowledgeVersions(
    String collection,
    Map<String, int> versions,
  ) async {
    rows = rows
        .map(
          (r) => WardrobeItem.fromMap({
            ...r.toMap(),
            'sync_version': versions[r.id] ?? r.syncVersion,
          }),
        )
        .toList();
  }
}

class DistinctImages extends MemoryImages {
  @override
  Future<Uint8List> readBytes(String path) async => Uint8List.fromList([
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    path.contains('edited') ? 1 : 2,
  ]);
}

void main() {
  test(
    'real item sync uploads edit plus original, restores on a fresh device, and blocks pre-005 data loss',
    () async {
      dotenv.testLoad(
        fileInput:
            'CLOUDBASE_ENV_ID=test\nCLOUDBASE_MEDIA_BUCKET=closet-private',
      );
      final rows = <String, Map<String, Object?>>{}, versions = <String, int>{};
      var upgraded = false;
      var uploads = 0;
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          Object result;
          if (request.url.path.contains('/v1/storages/object/')) {
            uploads++;
            result = {};
          } else if (request.url.path.endsWith('user_profiles')) {
            result = [];
          } else {
            final body = jsonDecode(request.body) as Map;
            expect(body['p_collection'], 'items');
            if (request.url.path.endsWith('closet_sync_snapshot')) {
              result = {
                'rows': rows.values.toList(),
                'versions': versions,
                'deleted': [],
                if (upgraded) 'item_details': 1,
              };
            } else {
              final command = body['p_command'] as Map;
              final row = Map<String, Object?>.from(command['value'] as Map);
              final id = row['id']! as String;
              expect(command['_base'][id], versions[id] ?? 0);
              versions[id] = (versions[id] ?? 0) + 1;
              rows[id] = {...row, 'sync_version': versions[id]};
              result = {'status': 'ok', 'versions': versions};
            }
          }
          return http.Response(
            jsonEncode(result),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(client.close);
      Future<ProviderContainer> device() async {
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(ItemDb()),
            imageStoreProvider.overrideWithValue(DistinctImages()),
            cloudBaseClientProvider.overrideWithValue(client),
            authRepositoryProvider.overrideWithValue(ProfileAuth()),
            authSessionProvider.overrideWith(ProfileAccount.new),
          ],
        );
        addTearDown(c.dispose);
        await c.read(authSessionProvider.future);
        await c.read(wardrobeItemsProvider.future);
        return c;
      }

      final a = await device();
      final now = DateTime(2026);
      await a
          .read(wardrobeItemsProvider.notifier)
          .save(
            WardrobeItem(
              id: 'item',
              name: '衣服',
              createdAt: now,
              updatedAt: now,
              imagePaths: ['edited.png'],
              details: const ItemDetails({
                'status': 'ready',
                'size': 'M',
                'originals': {'edited.png': 'original.png'},
              }),
            ),
          );
      await a.read(wardrobeItemsProvider.notifier).refresh();
      expect(rows, isEmpty);
      expect(uploads, 0);
      expect(a.read(syncStatusProvider)['items']!.pending, 1);
      expect(a.read(syncStatusProvider)['items']!.error, contains('005'));
      upgraded = true;
      await a.read(wardrobeItemsProvider.notifier).refresh();
      expect(rows.length, 1);
      expect(uploads, 2);
      final b = await device();
      await b.read(wardrobeItemsProvider.notifier).refresh();
      final item = (await b.read(wardrobeItemsProvider.future)).single;
      expect(item.details.size, 'M');
      final controller = b.read(wardrobeItemsProvider.notifier);
      await controller.updateAttribute(item, 'color', '蓝色');
      await controller.refresh();
      final modified = (await b.read(wardrobeItemsProvider.future)).single;
      expect(modified.color, '蓝色');
      expect(modified.details.size, 'M');
      await controller.updateAttribute(modified, 'price', {
        'amount': '39.5',
        'currency': 'USD',
      });
      await controller.refresh();
      final priced = (await b.read(wardrobeItemsProvider.future)).single;
      expect(priced.price, 39.5);
      expect(priced.currency, 'USD');
      await expectLater(
        controller.updateAttribute(modified, 'price', {
          'amount': '50',
          'currency': 'CNY',
        }),
        throwsStateError,
      );

      await expectLater(
        controller.updateAttribute(item, 'color', '红色'),
        throwsStateError,
      );

      final original = item.details.originals[item.imagePath]!;
      expect(item.imagePath, startsWith('storage://closet-private/10001/'));
      expect(original, startsWith('storage://closet-private/10001/'));
      expect(original, isNot(item.imagePath));
      await b
          .read(wardrobeItemsProvider.notifier)
          .replacePhotos(
            modified,
            modified.copyWith(
              imagePaths: [original],
              details: modified.details.copyWith(originals: {}),
            ),
          );
      await b.read(wardrobeItemsProvider.notifier).refresh();
      await a.read(wardrobeItemsProvider.notifier).refresh();
      expect((await a.read(wardrobeItemsProvider.future)).single.color, '蓝色');
      expect(
        (await a.read(wardrobeItemsProvider.future)).single.imagePath,
        original,
      );
    },
  );
}
