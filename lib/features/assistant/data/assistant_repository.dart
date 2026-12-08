import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/dependencies.dart';
import '../../auth/domain/auth_repository.dart';
import '../domain/assistant_turn.dart';

final assistantRepositoryProvider = Provider.autoDispose<AssistantRepository>((
  ref,
) {
  final client = CloudBaseClient(requestTimeout: const Duration(seconds: 65));
  ref.onDispose(client.close);
  return AssistantRepository(
    client: client,
    auth: ref.watch(authRepositoryProvider),
  );
});

List<Map<String, String>> assistantContextWindow(List<AssistantTurn> history) {
  final rows = history.map((turn) => turn.toContext()).toList();
  while (rows.length > 40 || jsonEncode(rows).length > 60000) {
    rows.removeAt(0);
  }
  while (rows.isNotEmpty && rows.first['role'] != 'user') {
    rows.removeAt(0);
  }
  return rows;
}

class AssistantRepository {
  AssistantRepository({required this.client, required this.auth});
  final CloudBaseClient client;
  final AuthRepository auth;

  Future<AssistantTurn> send({
    required String ownerId,
    required String message,
    required List<AssistantTurn> history,
    String? requiredItemId,
    String? sessionId,
    int? outfitCount,
  }) async {
    Future<void> checkOwner() async {
      if ((await auth.currentUser())?.id != ownerId) {
        throw const CloudBaseException('账号已变化，请重新进入搭配助手');
      }
    }

    await checkOwner();
    final token = await auth.currentAccessToken();
    await checkOwner();
    if (token == null) throw const CloudBaseException('请登录后使用搭配助手');
    final result = await client.requestObject(
      'POST',
      '/v1/functions/wardrobeAgent',
      accessToken: token,
      body: {
        'accessToken': token,
        'message': message,
        'requiredItemId': ?requiredItemId,
        'sessionId': ?sessionId,
        'outfitCount': ?outfitCount,
        'history': assistantContextWindow(history),
      },
    );
    await checkOwner();
    if (result['protocol'] != 2) {
      throw const CloudBaseException('请上传新版 wardrobeAgent 云函数，以启用连续对话');
    }
    try {
      final reply = AssistantTurn(
        role: 'assistant',
        requestId: result['requestId'] as String?,
        text: result['message']! as String,
        proposals: (result['proposals']! as List)
            .map(
              (row) => OutfitProposal.fromJson(
                Map<String, Object?>.from(row as Map),
              ),
            )
            .toList(),
      );
      if (requiredItemId != null &&
          reply.proposals.any((p) => !p.itemIds.contains(requiredItemId))) {
        throw const CloudBaseException('搭配未保留指定单品，请更新 wardrobeAgent 云函数后重试');
      }
      return reply;
    } on CloudBaseException {
      rethrow;
    } catch (_) {
      throw const CloudBaseException('搭配结果格式不正确，请重试');
    }
  }
}
