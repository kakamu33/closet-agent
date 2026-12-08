import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/auth/application/auth_controller.dart';
import '../features/auth/data/cloudbase_auth_repository.dart';
import '../features/auth/domain/auth_repository.dart';
import '../features/outfits/data/cloudbase_outfit_repository.dart';
import '../features/wardrobe/data/cloudbase_wardrobe_repository.dart';
import '../features/wardrobe/data/image_store.dart';
import '../features/wardrobe/data/background_removal_service.dart';
import 'cloudbase/cloudbase_client.dart';
import 'database/app_database.dart';

final cloudBaseClientProvider = Provider<CloudBaseClient>((ref) {
  final client = CloudBaseClient();
  ref.onDispose(client.close);
  return client;
});
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => CloudBaseAuthRepository(client: ref.watch(cloudBaseClientProvider)),
);
final databaseProvider = Provider<AppDatabase>((ref) {
  final userId = ref.watch(authSessionProvider.select((s) => s.value?.id));
  return AppDatabase(userId: userId ?? 'signed-out');
});
final imageStoreProvider = Provider<ImageStore>((ref) => const ImageStore());
final cloudBaseWardrobeRepositoryProvider =
    Provider<CloudBaseWardrobeRepository>(
      (ref) => CloudBaseWardrobeRepository(
        client: ref.watch(cloudBaseClientProvider),
      ),
    );
final cloudBaseOutfitRepositoryProvider = Provider<CloudBaseOutfitRepository>(
  (ref) =>
      CloudBaseOutfitRepository(client: ref.watch(cloudBaseClientProvider)),
);
final backgroundRemovalServiceProvider = Provider<BackgroundRemovalService>((
  ref,
) {
  final client = CloudBaseClient(requestTimeout: const Duration(seconds: 40));
  ref.onDispose(client.close);
  return BackgroundRemovalService(
    client: client,
    token: () => ref.read(authRepositoryProvider).currentAccessToken(),
    userId: () async =>
        (await ref.read(authRepositoryProvider).currentUser())?.id,
  );
});
