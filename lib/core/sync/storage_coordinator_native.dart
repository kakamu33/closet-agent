import 'sync_collection.dart';

class StorageCoordinator {
  StorageCoordinator(this.scope);
  final String scope;
  static final _locks = <String, SerialExecutor>{};
  Future<T> local<T>(Future<T> Function() action) =>
      (_locks[scope] ??= SerialExecutor()).run(action);
  Future<T> sync<T>(String collection, Future<T> Function() action) =>
      (_locks['$scope/sync/$collection'] ??= SerialExecutor()).run(action);
}
