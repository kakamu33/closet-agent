import 'dart:convert';
import 'package:diexu/core/providers.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/settings/data/profile_sync.dart';
import 'package:diexu/features/settings/domain/user_profile.dart';
import 'package:diexu/features/auth/domain/auth_repository.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'batch_import_test.dart' show DraftDatabase;
import 'cloud_media_test.dart' show MemoryImages;

class ProfileDb extends DraftDatabase {
  ProfileDb(super.owner);
  UserProfile local = UserProfile.defaults;
  @override
  Future<UserProfile> profile() async => local;
  @override
  Future<void> saveProfile(UserProfile profile) async =>
      local = UserProfile.fromMap(profile.toMap());
}

class ProfileAuth implements AuthRepository {
  String owner = '10001';
  @override
  Future<AuthUser?> currentUser() async => AuthUser(
    id: owner,
    username: 'alice',
    nickname: '注册昵称',
    email: 'a@example.test',
    emailVerified: true,
    createdAt: DateTime(2026),
  );
  @override
  Future<String?> currentAccessToken() async => 'token-$owner';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ProfileAccount extends AuthSessionController {
  @override
  Future<AuthUser?> build() => ref.watch(authRepositoryProvider).currentUser();
}

class ProfileServer {
  final profiles = <String, Map<String, Object?>>{
    '10001': {
      'id': '10001',
      'nickname': '云端昵称',
      'signature': '',
      'avatar_path': null,
      'sync_version': 1,
    },
    '10002': {
      'id': '10002',
      'nickname': '其他账号',
      'signature': '',
      'avatar_path': null,
      'sync_version': 1,
    },
  };
  final receipts = <String, Map<String, Object?>>{};
  bool offline = false;
  http.Response response(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  Future<http.Response> handle(http.Request request) async {
    if (offline) throw http.ClientException('offline');
    final owner = request.headers['Authorization']!.substring(
      'Bearer token-'.length,
    );
    if (request.url.path == '/v1/rdb/rest/user_profiles') return response([]);
    if (request.url.path.startsWith('/v1/storages/object/')) {
      return response({});
    }
    final row = profiles[owner]!;
    if (request.url.path.endsWith('closet_profile_snapshot')) {
      return response({
        'rows': [row],
        'versions': {owner: row['sync_version']},
        'deleted': [],
      });
    }
    expect(request.url.path.endsWith('closet_profile_apply'), true);
    final cmd = (jsonDecode(request.body) as Map)['p_command'] as Map;
    final mutation = '$owner/${cmd['_mutation']}';
    if (receipts.containsKey(mutation)) return response(receipts[mutation]!);
    if (cmd['_base'][owner] != row['sync_version']) {
      return response({'status': 'conflict'});
    }
    expect(cmd['value']['id'], owner);
    profiles[owner] = {
      ...Map<String, Object?>.from(cmd['value'] as Map),
      'sync_version': (row['sync_version'] as int) + 1,
    };
    return response(
      receipts[mutation] = {
        'status': 'ok',
        'versions': {owner: profiles[owner]!['sync_version']},
      },
    );
  }
}

void main() {
  setUp(
    () => dotenv.testLoad(
      fileInput: 'CLOUDBASE_ENV_ID=test\nCLOUDBASE_MEDIA_BUCKET=closet-private',
    ),
  );
  Future<ProviderContainer> device(
    ProfileServer server,
    ProfileDb db, {
    ProfileAuth? auth,
  }) async {
    final client = CloudBaseClient(httpClient: MockClient(server.handle));
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cloudBaseClientProvider.overrideWithValue(client),
        authRepositoryProvider.overrideWithValue(auth ?? ProfileAuth()),
        authSessionProvider.overrideWith(ProfileAccount.new),
        imageStoreProvider.overrideWithValue(MemoryImages()),
      ],
    );
    addTearDown(() {
      container.dispose();
      client.close();
    });
    await container.read(authSessionProvider.future);
    return container;
  }

  test(
    'nickname, signature and avatar propagate to a fresh device; subsequent changes refresh',
    () async {
      final server = ProfileServer();
      final a = await device(server, ProfileDb('10001'));
      final keep = a.listen(userProfileProvider, (_, _) {});
      addTearDown(keep.close);
      await a.read(userProfileProvider.future);
      await a.read(userProfileProvider.notifier).refresh();
      final original = await a.read(userProfileProvider.future);
      expect(original.nickname, '云端昵称');
      expect(original.syncVersion, 1);
      await a
          .read(userProfileProvider.notifier)
          .save(
            UserProfile(
              id: original.id,
              nickname: '33',
              signature: '喜欢通勤',
              avatarPath: 'local.jpg',
              syncVersion: original.syncVersion,
            ),
          );
      await a.read(userProfileProvider.notifier).refresh();
      expect(server.profiles['10001']!['nickname'], '33');
      expect(
        server.profiles['10001']!['avatar_path'],
        startsWith('storage://closet-private/10001/'),
      );
      final b = await device(server, ProfileDb('10001'));
      final other = b.listen(userProfileProvider, (_, _) {});
      addTearDown(other.close);
      await b.read(userProfileProvider.future);
      await b.read(userProfileProvider.notifier).refresh();
      expect((await b.read(userProfileProvider.future)).nickname, '33');
      expect((await b.read(userProfileProvider.future)).signature, '喜欢通勤');
      final current = await b.read(userProfileProvider.future);
      await b
          .read(userProfileProvider.notifier)
          .save(
            UserProfile(
              id: current.id,
              nickname: '34',
              signature: '',
              syncVersion: current.syncVersion,
            ),
          );
      await b.read(userProfileProvider.notifier).refresh();
      await a.read(userProfileProvider.notifier).refresh();
      expect((await a.read(userProfileProvider.future)).nickname, '34');
      expect((await a.read(userProfileProvider.future)).avatarPath, isNull);
    },
  );
  test(
    'offline edits persist and cannot overwrite concurrent profile changes without confirmation',
    () async {
      final server = ProfileServer();
      final db = ProfileDb('10001');
      final a = await device(server, db);
      final keep = a.listen(userProfileProvider, (_, _) {});
      addTearDown(keep.close);
      await a.read(userProfileProvider.future);
      await a.read(userProfileProvider.notifier).refresh();
      final original = await a.read(userProfileProvider.future);
      server.offline = true;
      await a
          .read(userProfileProvider.notifier)
          .save(
            UserProfile(
              id: original.id,
              nickname: '本机33',
              signature: '',
              syncVersion: original.syncVersion,
            ),
          );
      await a.read(userProfileProvider.notifier).refresh();
      expect((db.states['profile']!['pending'] as List).length, 1);
      server.profiles['10001'] = {
        ...server.profiles['10001']!,
        'nickname': '远端34',
        'sync_version': 2,
      };
      server.offline = false;
      await a.read(userProfileProvider.notifier).refresh();
      expect(server.profiles['10001']!['nickname'], '远端34');
      final pending = (db.states['profile']!['pending'] as List).single as Map;
      expect(pending['_conflict'], true);
      await a
          .read(profileSyncProvider)
          .resolve(pending['_mutation'] as String, useLocal: true);
      expect(server.profiles['10001']!['nickname'], '本机33');
      expect((db.states['profile']!['pending'] as List), isEmpty);
    },
  );
  test(
    'account mismatch keeps pending profile private and never writes another account',
    () async {
      final server = ProfileServer();
      final auth = ProfileAuth();
      final db = ProfileDb('10001');
      final a = await device(server, db, auth: auth);
      final keep = a.listen(userProfileProvider, (_, _) {});
      addTearDown(keep.close);
      await a.read(userProfileProvider.future);
      await a.read(userProfileProvider.notifier).refresh();
      final original = await a.read(userProfileProvider.future);
      auth.owner = '10002';
      await a
          .read(userProfileProvider.notifier)
          .save(
            UserProfile(
              id: original.id,
              nickname: '私有资料',
              signature: '',
              syncVersion: original.syncVersion,
            ),
          );
      await a.read(userProfileProvider.notifier).refresh();
      expect(server.profiles['10002']!['nickname'], '其他账号');
      expect((db.states['profile']!['pending'] as List).length, 1);
    },
  );
}
