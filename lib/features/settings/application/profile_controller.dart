import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/dependencies.dart';
import '../../../core/sync/sync_collection.dart';
import '../../auth/application/auth_controller.dart';
import '../data/profile_sync.dart';
import '../domain/user_profile.dart';

final userProfileProvider =
    AsyncNotifierProvider<UserProfileController, UserProfile>(
      UserProfileController.new,
    );

class UserProfileController extends AsyncNotifier<UserProfile> {
  SyncCollection<UserProfile>? _collection;
  int _generation = 0;
  @override
  Future<UserProfile> build() async {
    final db = ref.watch(databaseProvider);
    final user = ref.watch(authSessionProvider).value;
    final generation = ++_generation;
    _collection = null;
    if (user == null) return db.profile();
    final source = ref.watch(profileSyncProvider);
    _collection = source;
    final timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (ref.mounted) unawaited(refresh());
    });
    ref.onDispose(timer.cancel);
    final local = await source.load();
    Timer.run(() {
      if (ref.mounted && generation == _generation) unawaited(refresh());
    });
    return local.single;
  }

  Future<void> refresh() async {
    final source = _collection;
    if (source == null) return;
    final generation = ++_generation;
    final values = await source.synchronize();
    if (ref.mounted &&
        identical(_collection, source) &&
        generation == _generation &&
        values.isNotEmpty) {
      state = AsyncData(values.single);
    }
  }

  Future<void> save(UserProfile profile) async {
    final source = _collection;
    final db = ref.read(databaseProvider);
    final current = await future;
    if (!ref.mounted ||
        !identical(db, ref.read(databaseProvider)) ||
        source != _collection) {
      throw StateError('账号已切换，资料未保存');
    }
    if (source == null) {
      await db.saveProfile(profile);
      if (ref.mounted && identical(db, ref.read(databaseProvider))) {
        state = AsyncData(profile);
      }
      return;
    }
    final value = {...profile.toSyncMap(), 'id': current.id};
    final generation = ++_generation;
    final local = await source.mutate({'op': 'save', 'value': value});
    if (ref.mounted &&
        identical(source, _collection) &&
        generation == _generation) {
      state = AsyncData(local.single);
      unawaited(refresh());
    }
  }
}
