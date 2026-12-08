import 'package:flutter_test/flutter_test.dart';
import 'package:diexu/core/media/image_draft.dart';

void main() {
  test(
    'cancel removes only newly created files, preserving original shared images',
    () {
      final deleted = <String>[];
      final draft = ImageDraft(
        delete: (path) async {
          deleted.add(path);
        },
      );
      draft.track('new-cutout');
      draft.close();
      expect(deleted, ['new-cutout']);
      expect(deleted, isNot(contains('existing-original')));
    },
  );
  test('save retains committed photos and cleans unused temporary files', () {
    final deleted = <String>[];
    final draft = ImageDraft(
      delete: (path) async {
        deleted.add(path);
      },
    );
    draft.track('selected');
    draft.track('unused');
    draft.commit(['selected', 'existing-original']);
    draft.close();
    expect(deleted, ['unused']);
  });
  test('photo operation completing after closing editor is cleaned up', () {
    final deleted = <String>[];
    final draft = ImageDraft(
      delete: (path) async {
        deleted.add(path);
      },
    );
    draft.close();
    draft.track('late-result');
    expect(deleted, ['late-result']);
  });
}
