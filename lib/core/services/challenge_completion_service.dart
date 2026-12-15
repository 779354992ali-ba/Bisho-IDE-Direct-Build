import 'challenge_execution_validator.dart';
import 'daily_challenge_engine.dart';
import 'local_feature_store.dart';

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
  });

  final LocalFeatureStore store;
  final ChallengeExecutionValidator validator;
  final DailyChallengeEngine engine;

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
