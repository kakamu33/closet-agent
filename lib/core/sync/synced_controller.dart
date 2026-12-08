import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'sync_collection.dart';

abstract class SyncedController<T> extends AsyncNotifier<List<T>> {
  Provider<SyncCollection<T>> get collectionProvider;
  late SyncCollection<T> collection;
  int _generation = 0;

  @override
  Future<List<T>> build() async {
    collection = ref.watch(collectionProvider);
    final source = collection;
    final generation = ++_generation;
    final timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (ref.mounted) unawaited(refresh());
    });
    ref.onDispose(timer.cancel);
    final local = await source.load();
    Timer.run(() {
      if (ref.mounted && generation == _generation) unawaited(refresh());
    });
    return local;
  }

  Future<void> refresh() async {
    final generation = ++_generation;
    try {
      final values = await collection.synchronize();
      if (ref.mounted && generation == _generation) state = AsyncData(values);
    } catch (error, stack) {
      if (ref.mounted && generation == _generation && !state.hasValue) {
        state = AsyncError(error, stack);
      }
    }
  }

  Future<void> saveCommand(
    Json Function(List<T> current) buildCommand, {
    String? mutationId,
  }) async {
    // Capture before the first await; a provider rebuild can reuse this notifier.
    final source = collection;
    final current = await future;
    if (!ref.mounted || source.disposed || !identical(collection, source)) {
      throw StateError('账号已切换，本次修改未保存');
    }
    await _commit(
      buildCommand(current),
      source: source,
      mutationId: mutationId,
    );
  }

  Future<void> _commit(
    Json command, {
    required SyncCollection<T> source,
    String? mutationId,
  }) async {
    final target = source;
    if (!ref.mounted || target.disposed || !identical(collection, target)) {
      throw StateError('账号已切换，本次修改未保存');
    }
    final generation = ++_generation;
    final values = await target.mutate(command, mutationId: mutationId);
    if (ref.mounted &&
        identical(collection, target) &&
        generation == _generation) {
      state = AsyncData(values);
      unawaited(refresh());
    }
  }
}
