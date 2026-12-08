import '../../../core/sync/cloud_sync_protocol.dart';
import '../../../core/sync/sync_collection.dart';

import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/cloudbase/json_fields.dart';
import '../../../core/time_utils.dart';
import '../../auth/domain/auth_user.dart';
import '../../wardrobe/domain/wardrobe_tag.dart';
import '../domain/outfit.dart';

/// 通过 PostgREST 访问 CloudBase 的私人搭配表。
///
/// 每个请求都携带登录用户的 access token；数据库 RLS 会再次校验
/// `user_id`，客户端不能借此读取或写入其他用户的数据。
class CloudBaseOutfitRepository {
  CloudBaseOutfitRepository({CloudBaseClient? client})
    : _client = client ?? CloudBaseClient();

  final CloudBaseClient _client;

  /// 确保当前登录用户在 `user_profiles` 表中有对应记录。
  ///
  /// `outfits`/`outfit_tags` 的 RLS 策略依赖 `user_profiles` 中存在对应
  /// `user_id` 的记录才能通过校验；若跳过这一步直接写入，会因为
  /// `new row violates row-level security policy` 而失败。与
  /// [CloudBaseWardrobeRepository.ensureProfile] 保持一致。
  Future<void> ensureProfile({
    required AuthUser user,
    required String accessToken,
  }) async {
    if (user.email.trim().isEmpty) {
      throw const CloudBaseException('当前会话缺少邮箱信息，请使用邮箱重新登录');
    }
    await _client.request(
      'POST',
      '/v1/rdb/rest/user_profiles',
      accessToken: accessToken,
      body: {
        'user_id': user.id,
        'username': user.username,
        'email': user.email,
        'nickname': user.nickname,
        'email_verified': user.emailVerified,
      },
      extraHeaders: const {
        'Prefer': 'resolution=ignore-duplicates,return=minimal',
      },
    );
  }

  Future<RemoteSnapshot<Outfit>> snapshotOutfits(String token) =>
      CloudSyncProtocol(_client).snapshot('outfits', token, _outfitFromCloud);
  Future<List<Outfit>> fetchOutfits({required String accessToken}) async =>
      (await snapshotOutfits(accessToken)).values;

  Future<RemoteSnapshot<WardrobeTag>> snapshotTags(String token) =>
      CloudSyncProtocol(
        _client,
      ).snapshot('outfit_tags', token, WardrobeTag.fromMap);
  Future<List<WardrobeTag>> fetchTags({required String accessToken}) async =>
      (await snapshotTags(accessToken)).values;

  Outfit _outfitFromCloud(Map<String, Object?> value) {
    final createdAt = parseTimestamp(value['created_at']);
    if (createdAt == null) {
      throw const CloudBaseException('云端搭配缺少必要字段');
    }
    final coverPaths = _stringList(value['cover_paths_json']);
    return Outfit(
      id: _requiredString(value, 'id'),
      syncVersion: (value['sync_version'] as num?)?.toInt() ?? 0,
      name: _requiredString(value, 'name'),
      // 旧字段仅为兼容历史本地数据保留；云端搭配统一通过标签分类。
      occasion: '',
      season: '',
      tags: _stringList(value['tags_json']),
      entries: _entriesFromJson(value['entries_json']),
      coverPaths: coverPaths,
      notes: value['notes'] as String?,
      createdAt: createdAt,
      updatedAt: parseTimestamp(value['updated_at']) ?? createdAt,
    );
  }

  List<OutfitEntry> _entriesFromJson(Object? value) {
    final decoded = jsonArray(value);
    return decoded.map((item) {
      if (item is! Map) throw const CloudBaseException('云端搭配明细格式不正确');
      final map = Map<String, Object?>.from(item);
      return OutfitEntry(
        itemId: map['item_id'] as String?,
        name: map['name'] as String? ?? '',
        imagePath: map['image_path'] as String?,
      );
    }).toList();
  }

  String _requiredString(Map<String, Object?> value, String key) {
    final result = value[key];
    if (result is! String || result.isEmpty) {
      throw CloudBaseException('云端搭配缺少 $key');
    }
    return result;
  }

  List<String> _stringList(Object? value) => jsonStringArray(value);
}
