import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/core/services/local_feature_store.dart';
import 'package:bisho_ide/core/services/project_template_marketplace.dart';
import 'package:bisho_ide/core/services/reusable_component_library.dart';
import 'package:bisho_ide/core/services/daily_challenge_engine.dart';
import 'package:bisho_ide/core/services/challenge_execution_validator.dart';
import 'package:bisho_ide/core/services/challenge_completion_service.dart';
import 'package:bisho_ide/core/services/learning_achievements.dart';
import 'package:bisho_ide/core/services/language_runtime_challenge_runner.dart';
import 'package:bisho_ide/core/services/automatic_backup_coordinator.dart';
import 'package:bisho_ide/core/services/automatic_backup_policy.dart';

class _FakeBackupAdapter implements AutomaticBackupAdapter {
  bool changed = true;
  int freeBytes = 1024 * 1024;
  DateTime? last;
  final events = <String>[];

  @override
  Future<bool> get projectChanged async => changed;
  @override
  Future<int> get availableBytes async => freeBytes;
  @override
  Future<DateTime?> get lastBackupAt async => last;
  @override
  Future<void> createVerifiedSnapshot() async => events.add('snapshot-verified');
  @override
  Future<void> pruneOldSnapshots(int retentionCount) async {
    events.add('prune-$retentionCount');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('persists templates and reusable components locally', () async {
    final store = LocalFeatureStore();
    const template = ProjectTemplate(
      id: 'offline-login', title: 'Login', description: 'Offline starter',
      category: 'auth', version: 1, files: {'lib/main.dart': 'void main() {}'},
    );
    const component = ReusableComponent(
      id: 'action-button', name: 'Action Button', kind: 'button',
      tree: {'type': 'button', 'properties': {'text': 'Go'}},
    );
    await store.writeTemplate(template);
    await store.writeComponent(component);
    expect((await store.readTemplates()).single.id, template.id);
    expect((await store.readComponents()).single.id, component.id);
    await store.removeTemplate(template.id);
    await store.removeComponent(component.id);
    expect(await store.readTemplates(), isEmpty);
    expect(await store.readComponents(), isEmpty);
  });

  test('runs challenge cases and awards persistent points only once', () async {
    final store = LocalFeatureStore();
    final service = ChallengeCompletionService(store: store);
    const challenge = DailyChallenge(
      id: 'sum-v1', title: 'Sum', prompt: 'Return sum',
      language: 'Dart', points: 25, validatorId: 'runtime-tests',
    );
    const cases = [
      ChallengeTestCase(name: 'positive', input: '2 3', expectedOutput: '5'),
      ChallengeTestCase(name: 'zero', input: '0 0', expectedOutput: '0'),
    ];
    Future<ChallengeRunResult> runner({
      required String language, required String source, required String input,
    }) async => ChallengeRunResult(
      exitCode: 0, stdout: input == '2 3' ? '5\n' : '0',
    );

    final now = DateTime(2026, 12, 15, 9);
    final first = await service.submit(
      challenge: challenge, source: 'solution', cases: cases, runner: runner, now: now,
    );
    expect(first.validation.passed, isTrue);
    expect(first.progress.totalPoints, 25);
    final again = await service.submit(
      challenge: challenge, source: 'solution', cases: cases, runner: runner, now: now,
    );
    expect(again.progress.totalPoints, 25);
    expect((await store.readChallengeProgress()).totalPoints, 25);
  });

  test('submits daily challenges through the installed language runtime bridge', () async {
    final store = LocalFeatureStore();
    final service = ChallengeCompletionService(
      store: store,
      runtimeRunner: LanguageRuntimeChallengeRunner(
        execute: ({required runtimeId, required source, required fileName}) async {
          expect(runtimeId, 'python');
          expect(fileName, 'main.py');
          return {'success': true, 'exitCode': 0, 'output': '42\n'};
        },
      ),
    );
    const challenge = DailyChallenge(
      id: 'runtime-bridge', title: 'Runtime bridge', prompt: 'Return 42',
      language: 'Python', points: 15, validatorId: 'runtime-tests',
    );
    final result = await service.submitWithInstalledRuntime(
      challenge: challenge,
      source: 'def solve(input_text): return 42',
      cases: const [ChallengeTestCase(name: 'answer', input: '', expectedOutput: '42')],
      now: DateTime(2026, 12, 15),
    );
    expect(result.validation.passed, isTrue);
    expect(result.progress.totalPoints, 15);
  });

  test('does not award points when any runtime test fails', () async {
    final service = ChallengeCompletionService(store: LocalFeatureStore());
    const challenge = DailyChallenge(
      id: 'wrong-v1', title: 'Wrong', prompt: 'Test', language: 'Python',
      points: 10, validatorId: 'runtime-tests',
    );
    final result = await service.submit(
      challenge: challenge, source: 'bad solution',
      cases: const [ChallengeTestCase(name: 'case-1', input: '', expectedOutput: 'right')],
      runner: ({required language, required source, required input}) async =>
        const ChallengeRunResult(exitCode: 0, stdout: 'wrong'),
      now: DateTime(2026, 12, 15),
    );
    expect(result.validation.passed, isFalse);
    expect(result.progress.totalPoints, 0);
  });

  test('issues certificates only after the configured learning milestone', () {
    final engine = const DailyChallengeEngine();
    var progress = DailyChallengeProgress();
    for (var day = 0; day < 10; day++) {
      progress = engine.submit(
        challenge: DailyChallenge(
          id: 'challenge-$day', title: 'Challenge', prompt: 'Complete',
          language: 'Dart', points: 10, validatorId: 'runtime',
        ),
        now: DateTime(2026, 12, 1 + day),
        validationPassed: true,
        progress: progress,
      );
    }
    const achievements = LearningAchievementEngine();
    final certificate = achievements.issueCertificate(
      progress: progress, issuedAt: DateTime(2026, 12, 15),
    );
    expect(achievements.earned(progress).map((item) => item.id), contains('hundred-points'));
    expect(certificate, isNotNull);
    expect(certificate!.exportJson(), contains('bisho-learning-certificate'));
    expect(achievements.issueCertificate(
      progress: DailyChallengeProgress(), issuedAt: DateTime(2026, 12, 15),
    ), isNull);
  });

  test('automatic backup verifies a new snapshot before pruning', () async {
    final adapter = _FakeBackupAdapter();
    final result = await const AutomaticBackupCoordinator().run(
      settings: const AutomaticBackupSettings(
        minimumFreeBytes: 100, retentionCount: 7,
      ),
      now: DateTime(2026, 12, 15),
      adapter: adapter,
    );
    expect(result.created, isTrue);
    expect(adapter.events, ['snapshot-verified', 'prune-7']);
  });

  test('does not prune when snapshot creation fails', () async {
    final adapter = _FakeBackupAdapter();
    final failing = _FailingBackupAdapter();
    await expectLater(
      const AutomaticBackupCoordinator().run(
        settings: const AutomaticBackupSettings(),
        now: DateTime(2026, 12, 15),
        adapter: failing,
      ),
      throwsStateError,
    );
    expect(failing.events, ['snapshot-failed']);
    expect(adapter.events, isEmpty);
  });
}

class _FailingBackupAdapter extends _FakeBackupAdapter {
  @override
  Future<void> createVerifiedSnapshot() async {
    events.add('snapshot-failed');
    throw StateError('snapshot failed');
  }
}
