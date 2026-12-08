import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/dependencies.dart';
import '../domain/auth_repository.dart';
import '../../../core/database/app_database.dart';
import '../../wardrobe/application/wardrobe_controllers.dart';
import '../../outfits/application/outfit_controllers.dart';
import '../domain/auth_user.dart';
import '../../settings/domain/user_profile.dart';

final authSessionProvider =
    AsyncNotifierProvider<AuthSessionController, AuthUser?>(
      AuthSessionController.new,
    );

class AuthSessionController extends AsyncNotifier<AuthUser?> {
  int _operation = 0;
  Future<void> _checkOperation(int operation, AuthUser user) async {
    if (!ref.mounted) throw const AuthException('账号操作已取消');
    final current = await ref.read(authRepositoryProvider).currentUser();
    if (!ref.mounted || operation != _operation || current?.id != user.id) {
      throw const AuthException('账号操作已取消');
    }
  }

  @override
  Future<AuthUser?> build() async {
    final repository = ref.watch(authRepositoryProvider);
    if (repository is AuthSessionEvents) {
      final subscription = (repository as AuthSessionEvents).sessionChanges
          .listen((_) => ref.invalidateSelf());
      ref.onDispose(subscription.cancel);
    }
    final user = await repository.currentUser();
    // Unclaimed legacy data must never be silently assigned to signed-out.
    if (user != null) await AppDatabase(userId: user.id).importLegacyData();
    return user;
  }

  Future<AuthUser> register({
    required String username,
    required String nickname,
    required String email,
    required String password,
    required String verificationId,
    required String verificationCode,
  }) async {
    final operation = ++_operation;
    final user = await ref
        .read(authRepositoryProvider)
        .register(
          username: username,
          nickname: nickname,
          email: email,
          password: password,
          verificationId: verificationId,
          verificationCode: verificationCode,
        );
    await _checkOperation(operation, user);
    await AppDatabase(userId: user.id).saveProfile(
      UserProfile(
        id: user.id,
        nickname: user.nickname,
        signature: UserProfile.defaults.signature,
      ),
    );
    await _checkOperation(operation, user);
    state = AsyncData(user);
    // Defaults are an explicit account-creation action, never a side effect of
    // reading an empty remote collection. Retrying uses user-scoped stable IDs.
    await _checkOperation(operation, user);
    await ref.read(wardrobeTagsProvider.notifier).seedDefaults(user.id);
    await _checkOperation(operation, user);
    await ref.read(outfitTagsProvider.notifier).seedDefaults(user.id);
    return user;
  }

  Future<AuthUser> login({
    required String identifier,
    required String password,
  }) async {
    final operation = ++_operation;
    final user = await ref
        .read(authRepositoryProvider)
        .login(identifier: identifier, password: password);
    await _checkOperation(operation, user);
    state = AsyncData(user);
    return user;
  }

  Future<void> logout() async {
    final operation = ++_operation;
    await ref.read(authRepositoryProvider).logout();
    // Account-scoped data and pending writes survive logout.
    if (ref.mounted && operation == _operation) state = const AsyncData(null);
  }

  Future<void> deleteAccount() async {
    final operation = ++_operation;
    final database = ref.read(databaseProvider);
    await ref.read(authRepositoryProvider).deleteAccount();
    if (ref.mounted && operation == _operation) state = const AsyncData(null);
    await database.runLocal(database.clearLocalData);
  }
}
