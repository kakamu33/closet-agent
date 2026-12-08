import '../cloudbase/cloudbase_client.dart';
import 'sync_collection.dart';

class CloudSyncProtocol {
  CloudSyncProtocol(this.client);
  bool _ready = false;
  bool _itemDetails = false;
  void requireItemDetails() {
    if (!_itemDetails) {
      throw const CloudBaseException(
        '新增属性和原图备份尚未同步：请先在云端执行数据库迁移 005_item_details.sql，修改已保留在本机',
      );
    }
  }

  final CloudBaseClient client;
  Future<void> ensureAvailable(String collection, String token) async {
    if (!_ready || (collection == 'items' && !_itemDetails)) {
      await snapshot(collection, token, (row) => row);
    }
  }

  Future<RemoteSnapshot<T>> snapshot<T>(
    String collection,
    String token,
    T Function(Json) decode,
  ) async {
    final result = await client.requestObject(
      'POST',
      '/v1/rdb/rest/rpc/closet_sync_snapshot',
      accessToken: token,
      body: {'p_collection': collection},
    );
    if (result['rows'] is! List ||
        result['versions'] is! Map ||
        result['deleted'] is! List) {
      throw const CloudBaseException('同步协议不兼容，请先部署数据库迁移 003');
    }
    _ready = true;
    if (collection == 'items') _itemDetails = result['item_details'] == 1;
    return RemoteSnapshot<T>(
      (result['rows'] as List)
          .map((row) => decode(Map<String, Object?>.from(row as Map)))
          .toList(),
      (result['versions'] as Map).map(
        (key, value) => MapEntry(key as String, (value as num).toInt()),
      ),
      deleted: (result['deleted'] as List).cast<String>().toSet(),
    );
  }

  Future<Map<String, int>> commit(
    String collection,
    Json command,
    String token,
  ) async {
    final result = await client.requestObject(
      'POST',
      '/v1/rdb/rest/rpc/closet_sync_apply',
      accessToken: token,
      body: {'p_collection': collection, 'p_command': command},
    );
    if (result['status'] == 'conflict') {
      throw SyncConflictException(
        result['deleted'] == true ? '这条记录已在其他设备删除' : '其他设备已更新这条记录，请选择保留哪个版本',
        deleted: result['deleted'] == true,
      );
    }
    if (result['status'] != 'ok' || result['versions'] is! Map) {
      throw const CloudBaseException('云端未确认本次修改，已保留在待同步队列');
    }
    return (result['versions'] as Map).map(
      (key, value) => MapEntry(key as String, (value as num).toInt()),
    );
  }
}
