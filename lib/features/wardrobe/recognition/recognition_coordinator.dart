import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../batch/batch_import_controller.dart';
import 'recognition_controller.dart';

/// Application lifecycle coordination, independent of shell/navigation widgets.
final recognitionCoordinatorProvider = Provider<void>((ref) {
  final db = ref.watch(databaseProvider);
  if (ref.watch(authSessionProvider).value == null) return;
  var alive = true;
  ref.onDispose(() => alive = false);
  final applying = <String>{};
  bool active() => alive && identical(db, ref.read(databaseProvider));
  ref.listen(batchImportProvider, (_, next) {
    for (final row in next.value ?? []) {
      if (!row.submitted && !row.committing) {
        unawaited(
          ref
              .read(recognitionProvider.notifier)
              .ensure('batch', row.item, row.touchedFields)
              .catchError((Object _) {}),
        );
      }
    }
  }, fireImmediately: true);
  ref.listen(recognitionProvider, (_, next) {
    for (final job in (next.value ?? <String, Map<String, Object?>>{}).values) {
      if (job['scope'] != 'batch' || job['status'] != 'succeeded') continue;
      final id = job['id'] as String;
      if (!applying.add(id)) continue;
      unawaited(
        () async {
          try {
            await ref.read(batchImportProvider.notifier).applyRecognition(job);
            if (active()) {
              await ref
                  .read(recognitionProvider.notifier)
                  .applied('batch', job['item_id'] as String, id);
            }
          } finally {
            applying.remove(id);
          }
        }().catchError((Object _) {}),
      );
    }
  }, fireImmediately: true);
});
