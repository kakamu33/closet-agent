import 'package:diexu/core/providers.dart';
import 'package:diexu/features/wardrobe/recognition/recognition_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'batch_import_test.dart' show DraftDatabase;

class NoticeJobs extends RecognitionController {
  NoticeJobs(this.jobs);
  final RecognitionJobs jobs;
  @override
  Future<RecognitionJobs> build() async => jobs;
}

Map<String, Object?> job(String status, {bool shown = false}) => {
  'scope': 'batch',
  'status': status,
  'notice_shown': shown,
};
void main() {
  test(
    'batch notice waits for every item and saved draft, not each remote success',
    () {
      final jobs = {
        'batch/a': job('applied'),
        'batch/b': job('running'),
        'batch/c': job('queued'),
      };
      expect(completedRecognitionScopes(jobs), isEmpty);
      jobs['batch/b'] = job('succeeded');
      jobs['batch/c'] = job('failed');
      expect(completedRecognitionScopes(jobs), isEmpty);
      jobs['batch/b'] = job('applied');
      expect(completedRecognitionScopes(jobs), ['batch']);
      jobs['@batch_notice'] = {'scope': '_notice', 'status': 'registering'};
      expect(completedRecognitionScopes(jobs), isEmpty);
    },
  );
  test(
    'completion is claimed once and persisted, including mixed failures and cancellation',
    () async {
      final db = DraftDatabase('a');
      final controller = NoticeJobs({
        'batch/a': job('applied'),
        'batch/b': job('failed'),
        'batch/c': job('cancelled'),
      });
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recognitionProvider.overrideWith(() => controller),
        ],
      );
      addTearDown(c.dispose);
      await c.read(recognitionProvider.future);
      final notices = await controller.takeCompletionNotices();
      expect(notices, [
        {'scope': 'batch', 'success': 1, 'failed': 1},
      ]);
      expect(await controller.takeCompletionNotices(), isEmpty);
      final persisted = (db.states[RecognitionController.key]!['jobs'] as Map)
          .cast<String, Map<String, Object?>>();
      expect(completedRecognitionScopes(persisted), isEmpty);
    },
  );
  test(
    'single result still notifies before returning to its form; cancelled-only waves stay silent',
    () {
      expect(
        completedRecognitionScopes({
          'single/a': {
            'scope': 'single',
            'status': 'succeeded',
            'notice_shown': false,
          },
        }),
        ['single'],
      );
      expect(
        completedRecognitionScopes({'batch/a': job('cancelled')}),
        isEmpty,
      );
      expect(
        completedRecognitionScopes({'batch/a': job('applied', shown: true)}),
        isEmpty,
      );
    },
  );
}
