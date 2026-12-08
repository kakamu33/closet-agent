import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/auth/data/auth_store.dart';
import 'package:diexu/features/auth/data/cloudbase_auth_repository.dart';

class MemoryAuthStore extends AuthStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  const sessionKey = 'diexu.cloudbase.auth.session.v1';
  late MemoryAuthStore store;
  void seed({bool expired = false}) {
    store.values[sessionKey] = jsonEncode({
      'access_token': 'old-access',
      'refresh_token': 'refresh',
      'expires_at': DateTime.now()
          .toUtc()
          .add(Duration(hours: expired ? -1 : 1))
          .toIso8601String(),
      'user': {
        'id': 'alice',
        'username': 'alice',
        'nickname': 'Alice',
        'email': 'a@example.test',
        'email_verified': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    });
  }

  setUp(() {
    dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test');
    store = MemoryAuthStore();
  });

  test('valid cached session and token do not require network', () async {
    seed();
    var requests = 0;
    final auth = CloudBaseAuthRepository(
      store: store,
      client: CloudBaseClient(
        httpClient: MockClient((_) async {
          requests++;
          throw http.ClientException('offline');
        }),
      ),
    );
    expect((await auth.currentUser())!.id, 'alice');
    expect(await auth.currentAccessToken(), 'old-access');
    expect(requests, 0);
  });

  test(
    'transient refresh error retains session and offline identity',
    () async {
      seed(expired: true);
      final auth = CloudBaseAuthRepository(
        store: store,
        client: CloudBaseClient(
          httpClient: MockClient(
            (_) async => http.Response('{"message":"unavailable"}', 503),
          ),
        ),
      );
      await expectLater(
        auth.currentAccessToken(),
        throwsA(isA<CloudBaseException>()),
      );
      expect(store.values[sessionKey], isNotNull);
      expect((await auth.currentUser())!.id, 'alice');
    },
  );

  test('concurrent expired requests refresh once', () async {
    seed(expired: true);
    var requests = 0;
    final response = Completer<http.Response>();
    final auth = CloudBaseAuthRepository(
      store: store,
      client: CloudBaseClient(
        httpClient: MockClient((_) {
          requests++;
          return response.future;
        }),
      ),
    );
    final first = auth.currentAccessToken();
    final second = auth.currentAccessToken();
    await Future<void>.delayed(Duration.zero);
    response.complete(
      http.Response(
        '{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600}',
        200,
      ),
    );
    expect(await Future.wait([first, second]), ['new-access', 'new-access']);
    expect(requests, 1);
  });

  test(
    'logout while refresh is in flight cannot recreate old session',
    () async {
      seed(expired: true);
      final response = Completer<http.Response>();
      final auth = CloudBaseAuthRepository(
        store: store,
        client: CloudBaseClient(httpClient: MockClient((_) => response.future)),
      );
      final token = auth.currentAccessToken();
      await Future<void>.delayed(Duration.zero);
      await auth.logout();
      response.complete(
        http.Response(
          '{"access_token":"late","refresh_token":"late","expires_in":3600}',
          200,
        ),
      );
      expect(await token, isNull);
      expect(store.values[sessionKey], isNull);
    },
  );

  test(
    'a late login cannot restore a session after another client logs out',
    () async {
      final response = Completer<http.Response>(), started = Completer<void>();
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/signin')) {
            started.complete();
            return response.future;
          }
          return http.Response(
            '[{"user_id":"alice","username":"alice","nickname":"Alice","email":"a@example.test"}]',
            200,
          );
        }),
      );
      final auth = CloudBaseAuthRepository(store: store, client: client);
      final other = CloudBaseAuthRepository(store: store, client: client);
      final pending = auth.login(identifier: 'alice', password: 'test');
      final assertion = expectLater(pending, throwsA(isA<Exception>()));
      await started.future;
      await other.logout();
      response.complete(
        http.Response(
          '{"sub":"alice","access_token":"late","refresh_token":"late-refresh","expires_in":3600}',
          200,
        ),
      );
      await assertion;
      expect(store.values[sessionKey], isNull);
    },
  );
  test(
    'refresh from an independent client cannot overwrite a newer account session',
    () async {
      seed(expired: true);
      final response = Completer<http.Response>(), started = Completer<void>();
      final auth = CloudBaseAuthRepository(
        store: store,
        client: CloudBaseClient(
          httpClient: MockClient((_) async {
            started.complete();
            return response.future;
          }),
        ),
      );
      final pending = auth.currentAccessToken();
      await started.future;
      final newer = jsonDecode(store.values[sessionKey]!) as Map;
      newer['access_token'] = 'B-access';
      newer['refresh_token'] = 'B-refresh';
      (newer['user'] as Map)['id'] = 'bob';
      store.values[sessionKey] = jsonEncode(newer);
      response.complete(
        http.Response(
          '{"access_token":"late-A","refresh_token":"late-A-refresh","expires_in":3600}',
          200,
        ),
      );
      expect(await pending, isNull);
      expect((await auth.currentUser())!.id, 'bob');
      expect(
        (jsonDecode(store.values[sessionKey]!) as Map)['access_token'],
        'B-access',
      );
    },
  );

  test('finishing deletion of A does not log out a newer B session', () async {
    seed();
    final response = Completer<http.Response>(), started = Completer<void>();
    final auth = CloudBaseAuthRepository(
      store: store,
      client: CloudBaseClient(
        httpClient: MockClient((_) async {
          started.complete();
          return response.future;
        }),
      ),
    );
    final pending = auth.deleteAccount();
    await started.future;
    final newer = jsonDecode(store.values[sessionKey]!) as Map;
    newer['access_token'] = 'B-access';
    newer['refresh_token'] = 'B-refresh';
    (newer['user'] as Map)['id'] = 'bob';
    store.values[sessionKey] = jsonEncode(newer);
    response.complete(http.Response('{"success":true}', 200));
    await pending;
    expect((await auth.currentUser())!.id, 'bob');
  });

  test('failed account deletion preserves credentials for retry', () async {
    seed();
    final auth = CloudBaseAuthRepository(
      store: store,
      client: CloudBaseClient(
        httpClient: MockClient(
          (_) async => http.Response('{"message":"failed"}', 500),
        ),
      ),
    );
    await expectLater(auth.deleteAccount(), throwsException);
    expect(store.values[sessionKey], isNotNull);
  });
}
