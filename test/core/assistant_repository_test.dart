import 'dart:async';
import 'dart:convert';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';
import 'package:diexu/features/assistant/data/assistant_repository.dart';
import 'package:diexu/features/assistant/domain/assistant_turn.dart';
import 'package:diexu/features/auth/domain/auth_repository.dart';
import 'package:diexu/features/auth/domain/auth_user.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class TestAuth implements AuthRepository {
  String owner = 'a';
  @override
  Future<AuthUser?> currentUser() async => AuthUser(
    id: owner,
    username: owner,
    nickname: owner,
    email: '',
    emailVerified: true,
    createdAt: DateTime(2026),
  );
  @override
  Future<String?> currentAccessToken() async => 'user-token';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'sends count/session and keeps independent proposal IDs and request correlation',
    () async {
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body['sessionId'], 'session-a');
          expect(body['outfitCount'], 3);
          return http.Response(
            jsonEncode({
              'protocol': 2,
              'requestId': 'request-a',
              'message': '三套',
              'proposals': [
                for (final i in [1, 2, 3])
                  {
                    'id': 'p-$i',
                    'title': '方案$i',
                    'reason': '',
                    'items': [
                      {'id': 'shirt'},
                    ],
                  },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(client.close);
      final reply = await AssistantRepository(client: client, auth: TestAuth())
          .send(
            ownerId: 'a',
            message: '通勤',
            history: [],
            sessionId: 'session-a',
            outfitCount: 3,
          );
      expect(reply.proposals.map((p) => p.id), ['p-1', 'p-2', 'p-3']);
      final restored = AssistantTurn.fromMap(reply.toMap());
      expect(restored.requestId, 'request-a');
      expect(
        restored.withProposals([
          restored.proposals.first.withStatus('rejected'),
        ]).requestId,
        'request-a',
      );
    },
  );

  setUp(() => dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test'));
  test(
    'long history stores independently from bounded model context and includes refusal feedback',
    () {
      final turns = [
        for (var i = 0; i < 80; i++)
          AssistantTurn(
            role: i.isEven ? 'user' : 'assistant',
            text: '第$i轮 ${'内容' * 1500}',
          ),
      ];
      turns.add(
        const AssistantTurn(
          role: 'assistant',
          text: '推荐',
          proposals: [
            OutfitProposal(
              id: 'p',
              title: '搭配',
              reason: '',
              itemIds: ['a'],
              status: 'rejected',
              feedback: '风格不喜欢',
            ),
          ],
        ),
      );
      final context = assistantContextWindow(turns);
      expect(context.length, lessThanOrEqualTo(40));
      expect(jsonEncode(context).length, lessThanOrEqualTo(60000));
      expect(context.first['role'], 'user');
      expect(
        jsonDecode(context.last['content']!)['proposals'][0]['feedback'],
        '风格不喜欢',
      );
      expect(turns.length, 81);
    },
  );
  test(
    'sends full earlier requests and proposal IDs as context using user token',
    () async {
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer user-token');
          final body = jsonDecode(request.body) as Map;
          expect(body['accessToken'], 'user-token');
          expect(body['message'], '换裤子');
          expect(body['history'][0]['content'], '通勤');
          expect(
            jsonDecode(
              body['history'][1]['content'],
            )['proposals'][0]['item_ids'],
            ['shirt'],
          );
          return http.Response(
            jsonEncode({'protocol': 2, 'message': '调整好了', 'proposals': []}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(client.close);
      final reply = await AssistantRepository(client: client, auth: TestAuth())
          .send(
            ownerId: 'a',
            message: '换裤子',
            history: [
              const AssistantTurn(role: 'user', text: '通勤'),
              const AssistantTurn(
                role: 'assistant',
                text: '推荐',
                proposals: [
                  OutfitProposal(
                    id: 'p',
                    title: '通勤',
                    reason: '',
                    itemIds: ['shirt'],
                  ),
                ],
              ),
            ],
          );
      expect(reply.text, '调整好了');
    },
  );
  test(
    'discard delayed reply when account switches during model request',
    () async {
      final auth = TestAuth();
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final client = CloudBaseClient(
        httpClient: MockClient((_) {
          started.complete();
          return response.future;
        }),
      );
      addTearDown(client.close);
      final request = AssistantRepository(
        client: client,
        auth: auth,
      ).send(ownerId: 'a', message: '通勤', history: []);
      final assertion = expectLater(
        request,
        throwsA(isA<CloudBaseException>()),
      );
      await started.future;
      auth.owner = 'b';
      response.complete(
        http.Response('{"protocol":2,"message":"private","proposals":[]}', 200),
      );
      await assertion;
    },
  );
  test(
    'old cloud function cannot silently drop conversation context',
    () async {
      final client = CloudBaseClient(
        httpClient: MockClient(
          (_) async => http.Response('{"message":"old","proposals":[]}', 200),
        ),
      );
      addTearDown(client.close);
      await expectLater(
        AssistantRepository(
          client: client,
          auth: TestAuth(),
        ).send(ownerId: 'a', message: '通勤', history: []),
        throwsA(
          isA<CloudBaseException>().having(
            (e) => e.message,
            'message',
            contains('新版'),
          ),
        ),
      );
    },
  );
}
