import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_runtime_challenge_runner.dart';

void main() {
  test('maps supported learning languages to installed runtime IDs', () {
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('Dart'), 'dart');
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('Flutter'), 'dart');
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('JavaScript'), 'node');
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('C++'), 'clang');
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('C#'), 'dotnet');
    expect(LanguageRuntimeChallengeRunner.runtimeIdFor('unknown'), isNull);
  });

  test('executes using the real runtime adapter contract and returns output', () async {
    String? calledRuntime;
    String? calledFile;
    final runner = LanguageRuntimeChallengeRunner(
      execute: ({required runtimeId, required source, required fileName}) async {
        calledRuntime = runtimeId;
        calledFile = fileName;
        expect(source, contains('print(solve("x"))'));
        return {'success': true, 'exitCode': 0, 'output': '5\n'};
      },
    );

    final result = await runner.call(
      language: 'Python',
      source: 'def solve(value): return 5',
      input: 'x',
    );

    expect(calledRuntime, 'python');
    expect(calledFile, 'main.py');
    expect(result.exitCode, 0);
    expect(result.stdout, '5\n');
    expect(result.succeeded, isTrue);
  });

  test('passes input safely to Dart solve function using Unicode code points', () async {
    String? stagedSource;
    final runner = LanguageRuntimeChallengeRunner(
      execute: ({required runtimeId, required source, required fileName}) async {
        stagedSource = source;
        return {'success': true, 'exitCode': 0, 'output': 'مرحبا'};
      },
    );
    final result = await runner.call(
      language: 'Dart',
      source: 'String solve(String input) => input;',
      input: 'A',
    );
    expect(result.succeeded, isTrue);
    expect(stagedSource, contains('String.fromCharCodes([65])'));
    expect(stagedSource, contains('print(solve('));
  });

  test('fails closed when a runtime reports an error or is unavailable', () async {
    final failed = LanguageRuntimeChallengeRunner(
      execute: ({required runtimeId, required source, required fileName}) async =>
          {'success': false, 'exitCode': 127, 'output': 'runtime missing'},
    );
    final failedResult = await failed.call(
      language: 'Dart', source: 'void main() {}', input: '',
    );
    expect(failedResult.succeeded, isFalse);
    expect(failedResult.stderr, 'runtime missing');

    final unavailable = LanguageRuntimeChallengeRunner();
    final unsupported = await unavailable.call(
      language: 'UnknownLang', source: 'x', input: '',
    );
    expect(unsupported.succeeded, isFalse);
    expect(unsupported.stderr, contains('مشغل'));
  });
}
