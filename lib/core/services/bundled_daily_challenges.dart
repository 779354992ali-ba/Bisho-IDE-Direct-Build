import 'challenge_execution_validator.dart';
import 'daily_challenge_engine.dart';

class ExecutableDailyChallenge {
  const ExecutableDailyChallenge({required this.challenge, required this.testCases});
  final DailyChallenge challenge;
  final List<ChallengeTestCase> testCases;
}

/// Offline challenge definitions. The user's solution is still executed by the
/// selected installed language runtime; expected outputs are local test data.
const bundledDailyChallenges = <ExecutableDailyChallenge>[
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-sum-two', title: 'مجموع عددين',
      prompt: 'اقرأ عددين صحيحين من سطر واحد واطبع مجموعهما.', language: 'Dart',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2 3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4 9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-even-odd', title: 'زوجي أم فردي',
      prompt: 'اقرأ عدداً صحيحاً واطبع even أو odd.', language: 'Dart',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-factorial', title: 'المضروب',
      prompt: 'اقرأ n حيث 0 إلى 12 واطبع n! باستخدام حلقة.', language: 'Dart',
      points: 30, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-reverse', title: 'اعكس النص',
      prompt: 'اقرأ سطراً واحداً واطبع أحرفه بترتيب عكسي.', language: 'Dart',
      points: 25, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-sum-two', title: 'مجموع عددين',
      prompt: 'اقرأ عددين صحيحين من سطر واحد واطبع مجموعهما.', language: 'Python',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2 3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4 9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-even-odd', title: 'زوجي أم فردي',
      prompt: 'اقرأ عدداً صحيحاً واطبع even أو odd.', language: 'Python',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-factorial', title: 'المضروب',
      prompt: 'اقرأ n حيث 0 إلى 12 واطبع n! باستخدام حلقة.', language: 'Python',
      points: 30, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-reverse', title: 'اعكس النص',
      prompt: 'اقرأ سطراً واحداً واطبع أحرفه بترتيب عكسي.', language: 'Python',
      points: 25, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-sum-two', title: 'مجموع عددين',
      prompt: 'اقرأ سطرين من الإدخال واطبع مجموع العددين.', language: 'JavaScript',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2\n3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4\n9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-even-odd', title: 'زوجي أم فردي',
      prompt: 'اقرأ عدداً صحيحاً واطبع even أو odd.', language: 'JavaScript',
      points: 20, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-factorial', title: 'المضروب',
      prompt: 'اقرأ n حيث 0 إلى 12 واطبع n! باستخدام حلقة.', language: 'JavaScript',
      points: 30, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-reverse', title: 'اعكس النص',
      prompt: 'اقرأ سطراً واحداً واطبع أحرفه بترتيب عكسي.', language: 'JavaScript',
      points: 25, validatorId: 'stdin-stdout-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
];
