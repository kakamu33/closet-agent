import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/media/batch_photo_processor.dart';
import 'package:diexu/features/wardrobe/domain/wardrobe_item.dart';
import 'package:diexu/features/wardrobe/domain/item_details.dart';

WardrobeItem item(String id, List<String> photos) => WardrobeItem(
  id: id,
  name: id,
  imagePaths: photos,
  details: const ItemDetails({'size': 'M'}),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);
void main() {
  test(
    'all photos prepare before commit, original backup stays stable across edits, unrelated facts survive',
    () async {
      var record = item('a', ['front', 'back']);
      final processor = BatchPhotoProcessor(
        read: (_) async => record,
        process: (p) async => 'edit-$p',
        save: (before, after) async {
          record = replaceItemPhotos(
            record.copyWith(details: record.details.copyWith(material: '棉')),
            before,
            after,
          );
        },
        delete: (_) async {},
        active: () => true,
      );
      final results = await processor.run(
        ['a'],
        allPhotos: true,
        stopped: () => false,
        onResult: (_) {},
      );
      expect(results.single.succeeded, true);
      expect(record.imagePaths, ['edit-front', 'edit-back']);
      expect(record.details.material, '棉');
      expect(record.details.originals, {
        'edit-front': 'front',
        'edit-back': 'back',
      });
      await processor.run(
        ['a'],
        allPhotos: false,
        stopped: () => false,
        onResult: (_) {},
      );
      expect(record.details.originals['edit-edit-front'], 'front');
      expect(record.imagePaths.last, 'edit-back');
    },
  );
  test(
    'a failed photo keeps whole item unchanged, cleans unattached files, and continues other items',
    () async {
      final records = {
        'a': item('a', ['front', 'bad']),
        'b': item('b', ['ok']),
        'empty': item('empty', []),
      };
      final deleted = <String>[];
      final p = BatchPhotoProcessor(
        read: (id) async => records[id],
        process: (path) async {
          if (path == 'bad') throw StateError('provider unavailable');
          return 'new-$path';
        },
        save: (before, after) async {
          records[before.id] = after;
        },
        delete: (path) async {
          deleted.add(path);
        },
        active: () => true,
      );
      final r = await p.run(
        ['a', 'b', 'empty'],
        allPhotos: true,
        stopped: () => false,
        onResult: (_) {},
      );
      expect(r[0].error, isNotNull);
      expect(r[1].succeeded, true);
      expect(r[2].skipped, true);
      expect(records['a']!.imagePaths, ['front', 'bad']);
      expect(deleted, ['new-front']);
      expect(records['b']!.imagePath, 'new-ok');
    },
  );
  test(
    'failed attachment retries prepared output without repeating transform or paid provider call',
    () async {
      var record = item('a', ['front']);
      var calls = 0, saves = 0;
      final p = BatchPhotoProcessor(
        read: (_) async => record,
        process: (path) async {
          calls++;
          return 'new-$path';
        },
        save: (before, after) async {
          if (saves++ == 0) throw StateError('disk temporarily unavailable');
          record = after;
        },
        delete: (_) async => fail('do not delete journal media'),
        active: () => true,
      );
      expect(
        (await p.run(
          ['a'],
          allPhotos: true,
          stopped: () => false,
          onResult: (_) {},
        )).single.error,
        isNotNull,
      );
      expect(
        (await p.run(
          ['a'],
          allPhotos: true,
          stopped: () => false,
          onResult: (_) {},
        )).single.succeeded,
        true,
      );
      expect(calls, 1);
      expect(record.imagePath, 'new-front');
    },
  );
  test(
    'stop completes current item, account switch does not attach another accounts output',
    () async {
      var stop = false, active = true;
      final saved = <String>[], deleted = <String>[];
      final p = BatchPhotoProcessor(
        read: (id) async => item(id, ['photo']),
        process: (path) async {
          stop = true;
          return 'edited';
        },
        save: (before, after) async {
          saved.add(before.id);
        },
        delete: (path) async {
          deleted.add(path);
        },
        active: () => active,
      );
      await p.run(
        ['a', 'b'],
        allPhotos: true,
        stopped: () => stop,
        onResult: (_) {},
      );
      expect(saved, ['a']);
      final other = BatchPhotoProcessor(
        read: (id) async => item(id, ['photo']),
        process: (path) async {
          active = false;
          return 'wrong-owner';
        },
        save: (_, _) async => fail('must not save after account change'),
        delete: (p) async {
          deleted.add(p);
        },
        active: () => active,
      );
      await other.run(
        ['a', 'b'],
        allPhotos: true,
        stopped: () => false,
        onResult: (_) {},
      );
      expect(deleted, ['wrong-owner']);
    },
  );
}
