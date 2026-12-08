import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/dependencies.dart';
import '../../../core/database/app_database.dart';
import '../domain/wardrobe_canvas_layout.dart';
import '../domain/wardrobe_canvas_region.dart';

final wardrobeCanvasRegionsProvider =
    AsyncNotifierProvider<
      WardrobeCanvasRegionsController,
      List<WardrobeCanvasRegion>
    >(WardrobeCanvasRegionsController.new);
final wardrobeCanvasLayoutsProvider =
    AsyncNotifierProvider<
      WardrobeCanvasLayoutsController,
      List<WardrobeCanvasLayout>
    >(WardrobeCanvasLayoutsController.new);
final wardrobeCanvasShowNamesProvider =
    AsyncNotifierProvider<WardrobeCanvasShowNamesController, bool>(
      WardrobeCanvasShowNamesController.new,
    );

class WardrobeCanvasRegionsController
    extends AsyncNotifier<List<WardrobeCanvasRegion>> {
  AppDatabase get _db => ref.read(databaseProvider);

  @override
  Future<List<WardrobeCanvasRegion>> build() =>
      ref.watch(databaseProvider).canvasRegions();

  Future<void> save(WardrobeCanvasRegion region) async {
    final database = _db;
    await database.saveCanvasRegion(region);
    if (!ref.mounted || !identical(database, _db)) return;
    final current = state is AsyncData<List<WardrobeCanvasRegion>>
        ? (state as AsyncData<List<WardrobeCanvasRegion>>).value
        : const <WardrobeCanvasRegion>[];
    state = AsyncData([
      ...current.where((entry) => entry.id != region.id),
      region,
    ]);
  }

  Future<void> remove(String id) async {
    final database = _db;
    await database.deleteCanvasRegion(id);
    if (!ref.mounted || !identical(database, _db)) return;
    final current = state is AsyncData<List<WardrobeCanvasRegion>>
        ? (state as AsyncData<List<WardrobeCanvasRegion>>).value
        : const <WardrobeCanvasRegion>[];
    state = AsyncData(current.where((entry) => entry.id != id).toList());
  }
}

class WardrobeCanvasShowNamesController extends AsyncNotifier<bool> {
  AppDatabase get _db => ref.read(databaseProvider);

  @override
  Future<bool> build() => ref.watch(databaseProvider).canvasShowNames();

  Future<void> save(bool showNames) async {
    final database = _db;
    await database.saveCanvasShowNames(showNames);
    if (!ref.mounted || !identical(database, _db)) return;
    state = AsyncData(showNames);
  }
}

class WardrobeCanvasLayoutsController
    extends AsyncNotifier<List<WardrobeCanvasLayout>> {
  AppDatabase get _db => ref.read(databaseProvider);

  @override
  Future<List<WardrobeCanvasLayout>> build() =>
      ref.watch(databaseProvider).canvasLayouts();

  Future<void> save(WardrobeCanvasLayout layout) async {
    final database = _db;
    await database.saveCanvasLayout(layout);
    if (!ref.mounted || !identical(database, _db)) return;
    final current = state is AsyncData<List<WardrobeCanvasLayout>>
        ? (state as AsyncData<List<WardrobeCanvasLayout>>).value
        : const <WardrobeCanvasLayout>[];
    state = AsyncData([
      ...current.where((entry) => entry.itemId != layout.itemId),
      layout,
    ]);
  }
}
