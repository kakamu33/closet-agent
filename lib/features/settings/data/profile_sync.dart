import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/sync/sync_collection.dart';
import '../../../core/sync/sync_commands.dart';
import '../domain/user_profile.dart';
import 'cloud_profile_repository.dart';

final profileSyncProvider = Provider<SyncCollection<UserProfile>>((ref) {
  final db = ref.watch(databaseProvider);
  final user = ref.watch(authSessionProvider).value;
  final auth = ref.watch(authRepositoryProvider);
  final media = ref.watch(cloudMediaStoreProvider);
  final cloud = ref.watch(cloudBaseWardrobeRepositoryProvider);
  final remote = CloudProfileRepository(ref.watch(cloudBaseClientProvider));
  Future<String> token() async {
    if (!ref.mounted ||
        user == null ||
        (await auth.currentUser())?.id != user.id) {
      throw const CloudBaseException('请登录后同步个人资料');
    }
    final value = await auth.currentAccessToken();
    if (!ref.mounted ||
        value == null ||
        (await auth.currentUser())?.id != user.id) {
      throw const CloudBaseException('账号已切换或登录失效');
    }
    return value;
  }

  Future<List<UserProfile>> readLocal() async {
    final profile = await db.profile();
    final journal = await db.readSyncState('profile');
    final version =
        ((journal?['versions'] as Map?)?[user?.id] as num?)?.toInt() ?? 0;
    return [
      UserProfile(
        id: user?.id ?? profile.id,
        nickname: profile.nickname,
        signature: profile.signature,
        avatarPath: profile.avatarPath,
        syncVersion: version,
        stylingPreferences: profile.stylingPreferences,
      ),
    ];
  }

  Future<RemoteSnapshot<UserProfile>> snapshot() async {
    final access = await token();
    await cloud.ensureProfile(user: user!, accessToken: access);
    await token();
    return remote.snapshot(access);
  }

  final collection = SyncCollection<UserProfile>(
    name: 'profile',
    journal: db,
    executor: SerialExecutor(),
    supersedes: supersedesCommand,
    readLocal: readLocal,
    recoverLocal: () async {
      final local = (await readLocal()).single;
      // Preserve pre-sync customized data as an explicit pending edit; a cloud
      // version conflict requires the user's choice instead of overwriting it.
      if (local.nickname == UserProfile.defaults.nickname &&
          local.signature == UserProfile.defaults.signature &&
          local.avatarPath == null &&
          local.stylingPreferences.isEmpty) {
        return [];
      }
      return [
        {'op': 'save', 'value': local.toSyncMap()},
      ];
    },
    applyLocal: (command) => db.saveProfile(
      UserProfile.fromMap(Map<String, Object?>.from(command['value'] as Map)),
    ),
    replaceLocal: (rows) async {
      if (rows.length != 1) throw const CloudBaseException('云端个人资料缺失');
      await db.saveProfile(rows.single);
    },
    applyRemote: (_) async {},
    commitRemote: (command) async {
      final access = await token();
      // Probe protocol before uploading the avatar; no unversioned fallback.
      await remote.snapshot(access);
      final value = Map<String, Object?>.from(command['value'] as Map);
      final avatar = value['avatar_path'] as String?;
      if (avatar != null) {
        value['avatar_path'] = await media.upload(avatar, user!.id, access);
      }
      await token();
      return remote.commit({...command, 'value': value}, access);
    },
    fetchRemote: () async => (await snapshot()).values,
    fetchSnapshot: snapshot,
    onStatus: (status) => scheduleMicrotask(() {
      if (ref.mounted) {
        ref.read(syncStatusProvider.notifier).update('profile', status);
      }
    }),
  );
  ref.onDispose(collection.dispose);
  return collection;
});
