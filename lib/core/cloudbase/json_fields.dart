import 'dart:convert';
import 'cloudbase_client.dart';

/// Existing deployments contain both TEXT-encoded JSON and JSONB columns.
List<Object?> jsonArray(Object? value) {
  if (value == null || value == '') return const [];
  try {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is List) return decoded;
  } on FormatException {
    throw const CloudBaseException('云端 JSON 字段格式不正确');
  }
  throw const CloudBaseException('云端列表字段格式不正确');
}

List<String> jsonStringArray(Object? value) {
  final array = jsonArray(value);
  if (array.any((element) => element is! String)) {
    throw const CloudBaseException('云端列表包含无效内容');
  }
  return array.cast<String>();
}
