import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../../features/assistant/application/conversation_controller.dart';

/// Delay non-visible collections, but always resume their durable outboxes.
final backgroundMaintenanceProvider = Provider<void>((ref) {
  final db = ref.watch(databaseProvider);
  var alive = true;
  ref.onDispose(() => alive = false);
  bool active() => alive && identical(db, ref.read(databaseProvider));
  final timers = [
    Timer(const Duration(seconds: 1), () {
      if (active()) ref.listen(outfitsProvider, (_, _) {});
    }),
    Timer(const Duration(milliseconds: 1500), () {
      if (active()) ref.listen(userProfileProvider, (_, _) {});
    }),
    Timer(const Duration(seconds: 2), () {
      if (active()) ref.listen(conversationsProvider, (_, _) {});
    }),
  ];
  ref.onDispose(() {
    for (final timer in timers) {
      timer.cancel();
    }
  });
});
