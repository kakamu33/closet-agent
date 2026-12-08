import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';

const defaultBatchColors = [
  '黑色',
  '白色',
  '灰色',
  '蓝色',
  '米白色',
  '棕色',
  '绿色',
  '红色',
  '粉色',
  '黄色',
  '紫色',
  '多色',
];

final batchColorPaletteProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  final db = ref.watch(databaseProvider);
  final saved = await db.readSyncState('batch_colors');
  return {
    ...defaultBatchColors,
    ...((saved?['colors'] as List?)?.cast<String>() ?? <String>[]),
  }.toList();
});
