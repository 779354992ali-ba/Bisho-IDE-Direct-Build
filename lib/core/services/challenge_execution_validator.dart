import 'daily_challenge_engine.dart';

class ChallengeTestCase {
  const ChallengeTestCase({required this.name, required this.input, required this.expectedOutput});
  final String name;
  final String input;
  final String expectedOutput;
}

class ChallengeRunResult {
  const ChallengeRunResult({required this.exitCode, required this.stdout, this.stderr = ''});
  final int exitCode;
  final String stdout, stderr;
  bool get succeeded => exitCode == 0;
}

typedef ChallengeCodeRunner = Future<ChallengeRunResult> Function({
  required String language,
  required String source,
  required String input,
});

class ChallengeValidationResult {
  const ChallengeValidationResult({
    required this.passed, required this.passedCases, required this.totalCases,
    this.failedCaseName, this.message = '',
  });
  final bool passed;
  final int passedCases, totalCases;
  final String? failedCaseName;
  final String message;
}

/// Executes submitted source through the app's existing language execution
/// service. It deliberately contains no fallback text/pattern-only validator.
class ChallengeExecutionValidator {
  const ChallengeExecutionValidator();

  Future<ChallengeValidationResult> validate({
    required DailyChallenge challenge,
    required String source,
    required List<ChallengeTestCase> cases,
    required ChallengeCodeRunner runner,
  }) async {
    if (challenge.id.trim().isEmpty || challenge.language.trim().isEmpty ||
        challenge.points < 0 || source.trim().isEmpty || cases.isEmpty) {
      return const ChallengeValidationResult(
        passed: false, passedCases: 0, totalCases: 0,
        message: 'الحل أو إعدادات الاختبار غير مكتملة.',
      );
    }
    var passed = 0;
    for (final testCase in cases) {
      final result = await runner(
        language: challenge.language,
        source: source,
        input: testCase.input,
      );
      if (!result.succeeded) {
        return ChallengeValidationResult(
          passed: false, passedCases: passed, totalCases: cases.length,
          failedCaseName: testCase.name,
          message: result.stderr.trim().isEmpty ? 'فشل تشغيل الحل.' : result.stderr.trim(),
        );
      }
      if (_normalize(result.stdout) != _normalize(testCase.expectedOutput)) {
        return ChallengeValidationResult(
          passed: false, passedCases: passed, totalCases: cases.length,
          failedCaseName: testCase.name,
          message: 'الناتج لا يطابق النتيجة المتوقعة.',
        );
      }
      passed++;
    }
    return ChallengeValidationResult(
      passed: true, passedCases: passed, totalCases: cases.length,
      message: 'اجتاز الحل جميع حالات الاختبار.',
    );
  }

  String _normalize(String value) => value.replaceAll('\r\n', '\n').trim();
}
