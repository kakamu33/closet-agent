import 'dart:async';

/// Owns only files created by this edit session. Existing images may be shared
/// by outfits and canvas layouts, so editing must never delete them eagerly.
class ImageDraft {
  ImageDraft({required this.delete});
  final Future<void> Function(String) delete;
  final Set<String> _created = {};
  bool _closed = false;

  void track(String path) {
    if (_closed) {
      unawaited(_remove(path));
    } else {
      _created.add(path);
    }
  }

  // A write-ahead journal may already reference these files even if the local
  // cache write fails. Retain them once save starts; later GC can reclaim orphans.
  void preserve(Iterable<String> retained) => _created.removeAll(retained);

  void commit(Iterable<String> retained) {
    preserve(retained);
    close();
  }

  void close() {
    _closed = true;
    for (final path in _created) {
      unawaited(_remove(path));
    }
    _created.clear();
  }

  Future<void> _remove(String path) async {
    try {
      await delete(path);
    } catch (_) {
      /* Cleanup must not corrupt a saved edit. */
    }
  }
}
