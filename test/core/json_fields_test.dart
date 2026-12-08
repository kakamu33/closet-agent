import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/cloudbase/json_fields.dart';
import 'package:diexu/core/cloudbase/cloudbase_client.dart';

void main() {
  test('TEXT and JSONB arrays retain the same data', () {
    expect(jsonStringArray('["a","b"]'), ['a', 'b']);
    expect(jsonStringArray(['a', 'b']), ['a', 'b']);
  });
  test('malformed arrays fail instead of silently clearing fields', () {
    expect(
      () => jsonStringArray('not-json'),
      throwsA(isA<CloudBaseException>()),
    );
    expect(() => jsonStringArray(['a', 1]), throwsA(isA<CloudBaseException>()));
  });
}
