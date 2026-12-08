import 'dart:convert';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'batch_import_test.dart' show DraftDatabase;
import 'profile_sync_test.dart' show ProfileAuth, ProfileAccount;

class TagDb extends DraftDatabase {
  TagDb(super.owner);
  List<WardrobeTag> clothing = [], looks = [];
  @override
  Future<List<WardrobeTag>> tags() async => [...clothing];
  @override
  Future<List<WardrobeTag>> outfitTags() async => [...looks];
  @override
  Future<void> replaceTags(List<WardrobeTag> tags) async =>
      clothing = [...tags];
  @override
  Future<void> replaceOutfitTags(List<WardrobeTag> tags) async =>
      looks = [...tags];
  @override
  Future<void> saveTag(WardrobeTag tag) async =>
      clothing = [...clothing.where((row) => row.id != tag.id), tag];
  @override
  Future<void> saveOutfitTag(WardrobeTag tag) async =>
      looks = [...looks.where((row) => row.id != tag.id), tag];
  @override
  Future<void> deleteTag(String id) async => clothing = clothing
      .where((row) => row.id != id && row.parentId != id)
      .toList();
  @override
  Future<void> deleteOutfitTag(String id) async =>
      looks = looks.where((row) => row.id != id && row.parentId != id).toList();
  @override
  Future<void> acknowledgeVersions(
    String collection,
    Map<String, int> versions,
  ) async {
    List<WardrobeTag> patch(List<WardrobeTag> tags) => tags
        .map(
          (tag) => WardrobeTag.fromMap({
            ...tag.toMap(),
            'sync_version': versions[tag.id] ?? tag.syncVersion,
          }),
        )
        .toList();
    if (collection == 'wardrobe_tags') {
      clothing = patch(clothing);
    } else {
      looks = patch(looks);
    }
  }
}

void main() {
  for (final outfits in [false, true]) {
    test(
      '${outfits ? 'outfit' : 'wardrobe'} category create, rename and delete synchronize across fresh devices',
      () async {
        dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test');
        final rows = <String, Map<String, Object?>>{},
            versions = <String, int>{};
        final deleted = <String>{};
        final expectedCollection = outfits ? 'outfit_tags' : 'wardrobe_tags';
        final client = CloudBaseClient(
          httpClient: MockClient((request) async {
            final payload = jsonDecode(request.body) as Map;
            Object result;
            if (request.url.path.endsWith('user_profiles')) {
              result = [];
            } else {
              expect(payload['p_collection'], expectedCollection);
              if (request.url.path.endsWith('closet_sync_snapshot')) {
                result = {
                  'rows': rows.values.toList(),
                  'versions': versions,
                  'deleted': deleted.toList(),
                };
              } else {
                final command = payload['p_command'] as Map;
                if (command['op'] == 'save') {
                  for (final raw in command['values'] as List) {
                    final row = Map<String, Object?>.from(raw as Map);
                    final id = row['id'] as String;
                    expect(command['_base'][id], versions[id] ?? 0);
                    versions[id] = (versions[id] ?? 0) + 1;
                    rows[id] = {...row, 'sync_version': versions[id]};
                  }
                } else {
                  for (final id in command['ids'] as List) {
                    rows.remove(id);
                    deleted.add(id as String);
                    versions[id] = (versions[id] ?? 0) + 1;
                  }
                }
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
              databaseProvider.overrideWithValue(TagDb('10001')),
              cloudBaseClientProvider.overrideWithValue(client),
              authRepositoryProvider.overrideWithValue(ProfileAuth()),
              authSessionProvider.overrideWith(ProfileAccount.new),
            ],
          );
          addTearDown(c.dispose);
          await c.read(authSessionProvider.future);
          return c;
        }

        final provider = outfits ? outfitTagsProvider : wardrobeTagsProvider;
        final a = await device(), b = await device();
        await a.read(provider.future);
        await b.read(provider.future);
        final controller = a.read(provider.notifier);
        await controller.save(
          const WardrobeTag(
            id: '00000000-0000-4000-8000-000000000001',
            name: '上装',
            sortOrder: 0,
          ),
        );
        await controller.refresh();
        await b.read(provider.notifier).refresh();
        final tag = (await a.read(provider.future)).single;
        expect((await b.read(provider.future)).single.name, '上装');
        expect(tag.syncVersion, 1);
        await controller.save(
          WardrobeTag(
            id: tag.id,
            name: '外套',
            sortOrder: 0,
            syncVersion: tag.syncVersion,
          ),
        );
        await controller.refresh();
        await b.read(provider.notifier).refresh();
        expect((await b.read(provider.future)).single.name, '外套');
        await controller.remove(tag.id);
        await controller.refresh();
        await b.read(provider.notifier).refresh();
        expect(await b.read(provider.future), isEmpty);
        expect(
          (await a
              .read(databaseProvider)
              .readSyncState(expectedCollection))!['pending'],
          isEmpty,
        );
      },
    );
  }
}
