import 'challenge_execution_validator.dart';
import 'daily_challenge_engine.dart';
import 'local_feature_store.dart';
import 'language_runtime_challenge_runner.dart';

class ChallengeSubmission {
  const ChallengeSubmission({required this.validation, required this.progress});
  final ChallengeValidationResult validation;
  final DailyChallengeProgress progress;
}

class ChallengeCompletionService {
  ChallengeCompletionService({
    required this.store,
    this.validator = const ChallengeExecutionValidator(),
    this.engine = const DailyChallengeEngine(),
    LanguageRuntimeChallengeRunner? runtimeRunner,
  }) : runtimeRunner = runtimeRunner ?? LanguageRuntimeChallengeRunner();

  final LocalFeatureStore store;
  final ChallengeExecutionValidator validator;
  final DailyChallengeEngine engine;
  final LanguageRuntimeChallengeRunner runtimeRunner;

  /// Runs the submitted solution with the installed PRoot language runtime.
  /// Points are persisted only when every hidden test case passes.
  Future<ChallengeSubmission> submitWithInstalledRuntime({
    required DailyChallenge challenge,
    required String source,
    required List<ChallengeTestCase> cases,
    required DateTime now,
  }) => submit(
        challenge: challenge,
        source: source,
        cases: cases,
        runner: runtimeRunner.call,
        now: now,
      );

  Future<ChallengeSubmission> submit({
    required DailyChallenge challenge,
    required String source,
    required List<ChallengeTestCase> cases,
    required ChallengeCodeRunner runner,
    required DateTime now,
  }) async {
    final current = await store.readChallengeProgress();
    if (current.isCompleted(challenge.id, now)) {
      return ChallengeSubmission(
        validation: ChallengeValidationResult(
          passed: true, passedCases: cases.length, totalCases: cases.length,
          message: 'أكملت هذا التحدي اليوم؛ لم تُضف نقاطاً مرة أخرى.',
        ),
        progress: current,
      );
    }
    final validation = await validator.validate(
      challenge: challenge, source: source, cases: cases, runner: runner,
    );
    if (!validation.passed) {
      return ChallengeSubmission(validation: validation, progress: current);
    }
    final next = engine.submit(
      challenge: challenge, now: now, validationPassed: true, progress: current,
    );
    await store.writeChallengeProgress(next);
    return ChallengeSubmission(validation: validation, progress: next);
  }
}
