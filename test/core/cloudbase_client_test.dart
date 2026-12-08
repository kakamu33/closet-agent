import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';

void main() {
  setUp(() => dotenv.testLoad(fileInput: 'CLOUDBASE_ENV_ID=test'));
  test('network errors use a recoverable common exception', () async {
    final client = CloudBaseClient(
      httpClient: MockClient(
        (_) async => throw http.ClientException('offline'),
      ),
    );
    await expectLater(
      client.request('GET', '/test'),
      throwsA(isA<CloudBaseException>()),
    );
    client.close();
  });
  test('function business error is not mistaken for HTTP success', () async {
    final client = CloudBaseClient(
      httpClient: MockClient(
        (_) async => http.Response(
          '{"statusCode":403,"headers":{},"body":"{\\"error\\":\\"denied\\"}"}',
          200,
        ),
      ),
    );
    await expectLater(
      client.request('POST', '/v1/functions/test'),
      throwsA(
        isA<CloudBaseException>().having((e) => e.statusCode, 'status', 403),
      ),
    );
  });
  test(
    'pagination continues when gateway caps pages below requested limit',
    () async {
      final offsets = <String?>[];
      final client = CloudBaseClient(
        httpClient: MockClient((request) async {
          offsets.add(request.url.queryParameters['offset']);
          return http.Response(
            offsets.length < 3 ? '[{"id":${offsets.length}}]' : '[]',
            200,
          );
        }),
      );
      expect(
        await client.fetchAll('/items', accessToken: 'test'),
        hasLength(2),
      );
      expect(offsets, ['0', '1', '2']);
    },
  );
}
