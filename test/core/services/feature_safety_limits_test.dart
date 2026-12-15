import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/challenge_execution_validator.dart';
import 'package:bisho_ide/core/services/daily_challenge_engine.dart';
import 'package:bisho_ide/core/services/project_archive_share_service.dart';
import 'package:bisho_ide/core/services/project_template_marketplace.dart';

void main() {
  test('template compatibility respects semantic minimum versions', () {
    const marketplace = ProjectTemplateMarketplace();
    const template = ProjectTemplate(
      id: 'versioned-template', title: 'Versioned', description: '',
      category: 'test', version: 1, minimumAppVersion: '1.2.0',
      files: {'README.md': 'hello'},
    );
    marketplace.validate(template);
    expect(marketplace.isCompatible(template, '1.2.0'), isTrue);
    expect(marketplace.isCompatible(template, '1.3.0'), isTrue);
    expect(marketplace.isCompatible(template, '1.1.99'), isFalse);
    expect(marketplace.isCompatible(template, 'invalid'), isFalse);
  });

  test('challenge ledger rejects impossible calendar dates', () {
    const source = '{"format":"bisho-challenge-progress","schemaVersion":1,"completions":[{"challengeId":"x","dayKey":"2026-99-99","pointsAwarded":10,"completedAt":"2026-12-15T00:00:00.000"}]}';
    expect(() => DailyChallengeProgress.decode(source), throwsFormatException);
  });

  test('challenge runner timeout fails closed without points validation', () async {
    const validator = ChallengeExecutionValidator(timeout: Duration(milliseconds: 1));
    const challenge = DailyChallenge(
      id: 'timeout', title: 'Timeout', prompt: 'Wait',
      language: 'Dart', points: 50, validatorId: 'runtime',
    );
    final result = await validator.validate(
      challenge: challenge,
      source: 'void main() {}',
      cases: const [ChallengeTestCase(name: 'slow', input: '', expectedOutput: '')],
      runner: ({required language, required source, required input}) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return const ChallengeRunResult(exitCode: 0, stdout: '');
      },
    );
    expect(result.passed, isFalse);
    expect(result.message, contains('مهلة'));
  });

  test('ZIP share service rejects invalid archives before opening Android share sheet', () async {
    const service = ProjectArchiveShareService();
    await expectLater(
      service.shareZip(bytes: Uint8List(0), fileName: 'project.zip'),
      throwsFormatException,
    );
    await expectLater(
      service.shareZip(bytes: Uint8List.fromList([1, 2]), fileName: '../project.zip'),
      throwsFormatException,
    );
  });
}
