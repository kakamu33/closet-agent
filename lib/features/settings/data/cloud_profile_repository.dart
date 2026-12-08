import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/sync/sync_collection.dart';
import '../domain/user_profile.dart';

class CloudProfileRepository {
  CloudProfileRepository(this.client);
  final CloudBaseClient client;
  bool _preferencesReady = false;
  Future<Map<String, Object?>> _request(
    String name,
    String token,
    Json body,
  ) async {
    try {
      return await client.requestObject(
        'POST',
        '/v1/rdb/rest/rpc/$name',
        accessToken: token,
        body: body,
      );
    } on CloudBaseException catch (error) {
      if (error.statusCode == 404) {
        throw const CloudBaseException('个人资料同步尚未部署，请执行数据库升级004');
      }
      rethrow;
    }
  }

  Future<RemoteSnapshot<UserProfile>> snapshot(String token) async {
    final data = await _request('closet_profile_snapshot', token, {});
    _preferencesReady = data['preferences_ready'] == true;
    if (data['rows'] is! List || data['versions'] is! Map) {
      throw const CloudBaseException('个人资料同步未配置，请先执行数据库升级004');
    }
    return RemoteSnapshot(
      (data['rows'] as List)
          .map(
            (row) => UserProfile.fromMap(Map<String, Object?>.from(row as Map)),
          )
          .toList(),
      (data['versions'] as Map).map(
        (key, value) => MapEntry(key as String, (value as num).toInt()),
      ),
    );
  }

  Future<Map<String, int>> commit(Json command, String token) async {
    final raw = (command['value'] as Map?)?['styling_preferences_json'];
    if (!_preferencesReady && raw != null && raw != '{}') {
      throw const CloudBaseException('穿搭偏好已保留在本机，请执行数据库升级009以启用云同步');
    }
    final data = await _request('closet_profile_apply', token, {
      'p_command': command,
    });
    if (data['status'] == 'conflict') {
      throw const SyncConflictException('其他设备已更新个人资料，请选择保留本机还是云端资料');
    }
    if (data['status'] != 'ok' || data['versions'] is! Map) {
      throw const CloudBaseException('云端尚未确认个人资料，修改已保留在本机');
    }
    return (data['versions'] as Map).map(
      (key, value) => MapEntry(key as String, (value as num).toInt()),
    );
  }
}
