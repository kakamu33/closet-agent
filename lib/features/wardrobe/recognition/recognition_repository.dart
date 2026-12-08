import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/cloudbase/cloudbase_client.dart';
import '../../auth/domain/auth_repository.dart';

final recognitionRepositoryProvider = Provider<RecognitionRepository>((ref) {
  final client = CloudBaseClient(requestTimeout: const Duration(seconds: 65));
  ref.onDispose(client.close);
  return RecognitionRepository(
    client: client,
    auth: ref.watch(authRepositoryProvider),
  );
});

class RecognitionRepository {
  RecognitionRepository({required this.client, required this.auth});
  final CloudBaseClient client;
  final AuthRepository auth;
  Future<Map<String, Object?>> call(
    String owner,
    String action, [
    Map<String, Object?> payload = const {},
  ]) async {
    Future<void> check() async {
      if ((await auth.currentUser())?.id != owner) {
        throw const CloudBaseException('账号已变化，识别结果不会写入');
      }
    }

    await check();
    final token = await auth.currentAccessToken();
    await check();
    if (token == null) throw const CloudBaseException('请登录后使用衣物识别');
    final result = await client.requestObject(
      'POST',
      '/v1/functions/wardrobeRecognition',
      accessToken: token,
      body: {'accessToken': token, 'action': action, ...payload},
    );
    await check();
    return result;
  }
}
