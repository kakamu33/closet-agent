import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Web Locks coordinate localStorage read/modify/write across tabs and workers.
/// Never fall back to an instance-only mutex: unsupported browsers must fail safe.
class StorageCoordinator {
  StorageCoordinator(this.scope);
  final String scope;
  Future<T> _run<T>(String name, Future<T> Function() action) async {
    late T result;
    Object? failure;
    StackTrace? trace;
    await web.window.navigator.locks
        .request(
          name,
          ((web.Lock? _) {
            return (() async {
              try {
                result = await action();
              } catch (error, stack) {
                failure = error;
                trace = stack;
              }
              return null;
            })().toJS;
          }).toJS,
        )
        .toDart;
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return result;
  }

  Future<T> local<T>(Future<T> Function() action) =>
      _run('diexu/local/$scope', action);
  Future<T> sync<T>(String collection, Future<T> Function() action) =>
      _run('diexu/sync/$scope/$collection', action);
}
