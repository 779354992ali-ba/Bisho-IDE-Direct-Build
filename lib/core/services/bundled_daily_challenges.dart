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
      prompt: 'اكتب دالة solve(input) تستقبل عددين صحيحين مفصولين بمسافة وتعيد مجموعهما كنص.', language: 'Dart',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2 3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4 9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-even-odd', title: 'زوجي أم فردي',
      prompt: 'اكتب دالة solve(input) تعيد even إذا كان العدد زوجياً وodd إذا كان فردياً.', language: 'Dart',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-factorial', title: 'المضروب',
      prompt: 'اكتب دالة solve(input) تحسب مضروب العدد من 0 إلى 12 باستخدام حلقة وتعيد الناتج.', language: 'Dart',
      points: 30, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'dart-reverse', title: 'اعكس النص',
      prompt: 'اكتب دالة solve(input) تعيد النص المستلم معكوس الأحرف.', language: 'Dart',
      points: 25, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-sum-two', title: 'مجموع عددين',
      prompt: 'اكتب دالة solve(input) تستقبل عددين صحيحين مفصولين بمسافة وتعيد مجموعهما كنص.', language: 'Python',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2 3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4 9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-even-odd', title: 'زوجي أم فردي',
      prompt: 'اكتب دالة solve(input) تعيد even إذا كان العدد زوجياً وodd إذا كان فردياً.', language: 'Python',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-factorial', title: 'المضروب',
      prompt: 'اكتب دالة solve(input) تحسب مضروب العدد من 0 إلى 12 باستخدام حلقة وتعيد الناتج.', language: 'Python',
      points: 30, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'python-reverse', title: 'اعكس النص',
      prompt: 'اكتب دالة solve(input) تعيد النص المستلم معكوس الأحرف.', language: 'Python',
      points: 25, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-sum-two', title: 'مجموع عددين',
      prompt: 'اكتب دالة solve(input) تستقبل عددين صحيحين مفصولين بسطر جديد وتعيد مجموعهما كنص.', language: 'JavaScript',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'موجبان', input: '2\n3\n', expectedOutput: '5'),
      ChallengeTestCase(name: 'عدد سالب', input: '-4\n9\n', expectedOutput: '5'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-even-odd', title: 'زوجي أم فردي',
      prompt: 'اكتب دالة solve(input) تعيد even إذا كان العدد زوجياً وodd إذا كان فردياً.', language: 'JavaScript',
      points: 20, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'زوجي', input: '8\n', expectedOutput: 'even'),
      ChallengeTestCase(name: 'فردي', input: '13\n', expectedOutput: 'odd'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-factorial', title: 'المضروب',
      prompt: 'اكتب دالة solve(input) تحسب مضروب العدد من 0 إلى 12 باستخدام حلقة وتعيد الناتج.', language: 'JavaScript',
      points: 30, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'صفر', input: '0\n', expectedOutput: '1'),
      ChallengeTestCase(name: 'خمسة', input: '5\n', expectedOutput: '120'),
    ],
  ),
  ExecutableDailyChallenge(
    challenge: DailyChallenge(id: 'javascript-reverse', title: 'اعكس النص',
      prompt: 'اكتب دالة solve(input) تعيد النص المستلم معكوس الأحرف.', language: 'JavaScript',
      points: 25, validatorId: 'solve-function-v1'),
    testCases: [
      ChallengeTestCase(name: 'كلمة', input: 'bisho\n', expectedOutput: 'ohsib'),
      ChallengeTestCase(name: 'حرف واحد', input: 'x\n', expectedOutput: 'x'),
    ],
  ),
];
