import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../dependencies.dart';
import '../cloudbase/cloudbase_client.dart';
import '../media/cloud_media_store.dart';
import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/domain/auth_user.dart';
import '../../features/outfits/domain/outfit.dart';
import '../../features/wardrobe/domain/wardrobe_item.dart';
import '../../features/wardrobe/domain/wardrobe_tag.dart';
import 'sync_collection.dart';
import 'sync_commands.dart';
import 'cloud_sync_protocol.dart';
import 'reference_integrity.dart';

final cloudMediaStoreProvider = Provider<CloudMediaStore>(
  (ref) => CloudMediaStore(
    client: ref.watch(cloudBaseClientProvider),
    local: ref.watch(imageStoreProvider),
    ownerId: ref.watch(authSessionProvider.select((s) => s.value?.id)),
  ),
);

final syncStatusProvider =
    NotifierProvider<SyncStatusController, Map<String, SyncStatus>>(
      SyncStatusController.new,
    );

class SyncStatusController extends Notifier<Map<String, SyncStatus>> {
  @override
  Map<String, SyncStatus> build() {
    ref.watch(authSessionProvider.select((s) => s.value?.id));
    return {};
  }

  void update(String name, SyncStatus status) =>
      state = {...state, name: status};
}

// Separate collection locks avoid blocking unrelated edits on a slow upload.
void _report(Ref ref, String name, SyncStatus status) {
  scheduleMicrotask(() {
    if (ref.mounted) ref.read(syncStatusProvider.notifier).update(name, status);
  });
}

class _Session {
  const _Session(this.user, this.token);
  final AuthUser user;
  final String token;
}

Future<_Session> Function() _sessionFor(Ref ref) {
  final user = ref.watch(authSessionProvider).value;
  final auth = ref.watch(authRepositoryProvider);
  return () async {
    if (!ref.mounted ||
        user == null ||
        (await auth.currentUser())?.id != user.id) {
      throw const CloudBaseException('请登录后同步');
    }
    final token = await auth.currentAccessToken();
    if (token == null ||
        !ref.mounted ||
        (await auth.currentUser())?.id != user.id) {
      throw const CloudBaseException('登录状态已失效，请重新登录');
    }
    return _Session(user, token);
  };
}

final wardrobeSyncProvider = Provider<SyncCollection<WardrobeItem>>((ref) {
  final db = ref.watch(databaseProvider);
  final cloud = ref.watch(cloudBaseWardrobeRepositoryProvider);
  final media = ref.watch(cloudMediaStoreProvider);
  final session = _sessionFor(ref);
  final protocol = CloudSyncProtocol(ref.watch(cloudBaseClientProvider));
  final collection = SyncCollection<WardrobeItem>(
    name: 'items',
    journal: db,
    supersedes: supersedesCommand,
    normalize: (command) => normalizeReferences(db, 'items', command),
    onDeleted: (ids) => rememberDeleted(db, 'items', ids),
    onAcknowledged: (versions) => db.acknowledgeVersions('items', versions),
    executor: SerialExecutor(),
    readLocal: db.items,
    recoverLocal: () async => [
      for (final item in (await db.items()).where(
        (item) => item.syncVersion == 0,
      ))
        {'op': 'save', 'value': item.toMap()},
    ],
    replaceLocal: db.replaceItems,
    onStatus: (s) => _report(ref, 'items', s),
    applyLocal: (command) async {
      if (command['op'] == 'delete') {
        await db.deleteItem(command['id']! as String);
      } else {
        await db.saveItem(
          WardrobeItem.fromMap(
            Map<String, Object?>.from(command['value'] as Map),
          ),
        );
      }
    },
    applyRemote: (_) async {},
    commitRemote: (command) async {
      final s = await session();
      await protocol.ensureAvailable('items', s.token);
      if (command['op'] == 'delete') {
        return protocol.commit('items', command, s.token);
      } else {
        final item = WardrobeItem.fromMap(
          Map<String, Object?>.from(command['value'] as Map),
        );
        if (item.details.values.isNotEmpty) protocol.requireItemDetails();
        final paths = <String>[];
        for (final path in item.imagePaths) {
          paths.add(await media.upload(path, s.user.id, s.token));
        }
        final originals = <String, String>{};
        for (var i = 0; i < item.imagePaths.length; i++) {
          final original = item.details.originals[item.imagePaths[i]];
          if (original != null) {
            originals[paths[i]] = await media.upload(
              original,
              s.user.id,
              s.token,
            );
          }
        }
        await cloud.ensureProfile(user: s.user, accessToken: s.token);
        await session();
        final uploaded = item
            .copyWith(
              imagePaths: paths,
              details: item.details.originals.isEmpty
                  ? item.details
                  : item.details.copyWith(originals: originals),
            )
            .toMap();
        return protocol.commit('items', {
          ...command,
          'value': uploaded,
        }, s.token);
      }
    },
    fetchRemote: () async =>
        cloud.fetchItems(accessToken: (await session()).token),
    fetchSnapshot: () async => cloud.snapshotItems((await session()).token),
  );
  ref.onDispose(collection.dispose);
  return collection;
});

final outfitSyncProvider = Provider<SyncCollection<Outfit>>((ref) {
  final db = ref.watch(databaseProvider);
  final cloud = ref.watch(cloudBaseOutfitRepositoryProvider);
  final media = ref.watch(cloudMediaStoreProvider);
  final session = _sessionFor(ref);
  final protocol = CloudSyncProtocol(ref.watch(cloudBaseClientProvider));
  final collection = SyncCollection<Outfit>(
    name: 'outfits',
    journal: db,
    supersedes: supersedesCommand,
    normalize: (command) => normalizeReferences(db, 'outfits', command),
    onDeleted: (ids) => rememberDeleted(db, 'outfits', ids),
    onAcknowledged: (versions) => db.acknowledgeVersions('outfits', versions),
    executor: SerialExecutor(),
    readLocal: () => db.outfits(),
    recoverLocal: () async => [
      for (final outfit in (await db.outfits()).where(
        (outfit) => outfit.syncVersion == 0,
      ))
        {'op': 'save', 'value': outfit.toMap()},
    ],
    replaceLocal: db.replaceOutfits,
    onStatus: (s) => _report(ref, 'outfits', s),
    applyLocal: (command) async {
      if (command['op'] == 'delete') {
        await db.deleteOutfit(command['id']! as String);
      } else {
        await db.saveOutfit(
          Outfit.fromMap(Map<String, Object?>.from(command['value'] as Map)),
        );
      }
    },
    applyRemote: (_) async {},
    commitRemote: (command) async {
      final s = await session();
      await protocol.ensureAvailable('outfits', s.token);
      if (command['op'] == 'delete') {
        return protocol.commit('outfits', command, s.token);
      } else {
        final value = Map<String, Object?>.from(command['value'] as Map);
        final outfit = Outfit.fromMap(value);
        final photos = <String>[];
        for (final path in outfit.photos) {
          photos.add(await media.upload(path, s.user.id, s.token));
        }
        final entries = <Map<String, Object?>>[];
        for (final entry in outfit.entries) {
          entries.add({
            'item_id': entry.itemId,
            'name': entry.name,
            'image_path': entry.imagePath == null
                ? null
                : await media.upload(entry.imagePath!, s.user.id, s.token),
          });
        }
        await cloud.ensureProfile(user: s.user, accessToken: s.token);
        await session();
        return protocol.commit('outfits', {
          ...command,
          'value': {...value, 'photos': photos, 'entries': entries},
        }, s.token);
      }
    },
    fetchRemote: () async =>
        cloud.fetchOutfits(accessToken: (await session()).token),
    fetchSnapshot: () async => cloud.snapshotOutfits((await session()).token),
  );
  ref.onDispose(collection.dispose);
  return collection;
});

final wardrobeTagSyncProvider = Provider<SyncCollection<WardrobeTag>>(
  (ref) => _tags(ref, false),
);
final outfitTagSyncProvider = Provider<SyncCollection<WardrobeTag>>(
  (ref) => _tags(ref, true),
);

SyncCollection<WardrobeTag> _tags(Ref ref, bool outfits) {
  final db = ref.watch(databaseProvider);
  final wardrobe = ref.watch(cloudBaseWardrobeRepositoryProvider);
  final outfit = ref.watch(cloudBaseOutfitRepositoryProvider);
  final session = _sessionFor(ref);
  final client = ref.watch(cloudBaseClientProvider);
  final protocol = CloudSyncProtocol(client);
  final name = outfits ? 'outfit_tags' : 'wardrobe_tags';
  List<WardrobeTag> values(Json command) => (command['values'] as List)
      .map((v) => WardrobeTag.fromMap(Map<String, Object?>.from(v as Map)))
      .toList();
  final collection = SyncCollection<WardrobeTag>(
    name: name,
    journal: db,
    supersedes: supersedesCommand,
    normalize: (command) => normalizeReferences(db, name, command),
    onDeleted: (ids) => rememberDeleted(db, name, ids),
    onAcknowledged: (versions) => db.acknowledgeVersions(name, versions),
    executor: SerialExecutor(),
    readLocal: outfits ? db.outfitTags : db.tags,
    recoverLocal: () async => [
      for (final tag in (await (outfits ? db.outfitTags() : db.tags())).where(
        (tag) => tag.syncVersion == 0,
      ))
        {
          'op': 'save',
          'values': [tag.toMap()],
        },
    ],
    replaceLocal: outfits ? db.replaceOutfitTags : db.replaceTags,
    onStatus: (s) => _report(ref, name, s),
    applyLocal: (command) async {
      if (command['op'] == 'delete') {
        for (final id in (command['ids'] as List).cast<String>()) {
          if (outfits) {
            await db.deleteOutfitTag(id);
          } else {
            await db.deleteTag(id);
          }
        }
      } else if (command['op'] == 'reorder') {
        if (outfits) {
          await db.reorderOutfitTags(values(command));
        } else {
          await db.reorderTags(values(command));
        }
      } else {
        for (final tag in values(command)) {
          if (outfits) {
            await db.saveOutfitTag(tag);
          } else {
            await db.saveTag(tag);
          }
        }
      }
    },
    applyRemote: (_) async {},
    commitRemote: (command) async {
      final s = await session();
      await protocol.ensureAvailable(name, s.token);
      await wardrobe.ensureProfile(user: s.user, accessToken: s.token);
      await session();
      return protocol.commit(name, command, s.token);
    },
    fetchSnapshot: () async {
      final s = await session();
      return outfits
          ? outfit.snapshotTags(s.token)
          : wardrobe.snapshotTags(s.token);
    },
    fetchRemote: () async {
      final s = await session();
      return outfits
          ? outfit.fetchTags(accessToken: s.token)
          : wardrobe.fetchTags(accessToken: s.token);
    },
  );
  ref.onDispose(collection.dispose);
  return collection;
}
