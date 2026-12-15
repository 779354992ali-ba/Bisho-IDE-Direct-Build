import 'challenge_execution_validator.dart';
import 'language_runtime_service.dart';

typedef LanguageChallengeExecutor = Future<Map<Object?, Object?>> Function({
  required String runtimeId,
  required String source,
  required String fileName,
});

/// Connects challenge verification to the same installed PRoot runtimes used
/// by the IDE. No regex/mock fallback is used for awarding points.
class LanguageRuntimeChallengeRunner {
  LanguageRuntimeChallengeRunner({LanguageChallengeExecutor? execute})
      : _execute = execute ?? _defaultExecutor;

  final LanguageChallengeExecutor _execute;

  static Future<Map<Object?, Object?>> _defaultExecutor({
    required String runtimeId,
    required String source,
    required String fileName,
  }) => LanguageRuntimeService().executeLanguage(
        runtimeId: runtimeId,
        source: source,
        fileName: fileName,
      );

  static const Map<String, ({String id, String extension})> _runtimes = {
    'dart': (id: 'dart', extension: 'dart'),
    'flutter': (id: 'dart', extension: 'dart'),
    'python': (id: 'python', extension: 'py'),
    'javascript': (id: 'node', extension: 'js'),
    'node': (id: 'node', extension: 'js'),
    'java': (id: 'java', extension: 'java'),
    'kotlin': (id: 'kotlin', extension: 'kt'),
    'php': (id: 'php', extension: 'php'),
    'ruby': (id: 'ruby', extension: 'rb'),
    'go': (id: 'go', extension: 'go'),
    'rust': (id: 'rust', extension: 'rs'),
    'c': (id: 'clang', extension: 'c'),
    'c++': (id: 'clang', extension: 'cpp'),
    'lua': (id: 'lua', extension: 'lua'),
    'perl': (id: 'perl', extension: 'pl'),
    'bash': (id: 'bash', extension: 'sh'),
    'sql': (id: 'sql', extension: 'sql'),
    'r': (id: 'r', extension: 'r'),
    'typescript': (id: 'typescript', extension: 'ts'),
    'powershell': (id: 'powershell', extension: 'ps1'),
    'elixir': (id: 'elixir', extension: 'exs'),
    'haskell': (id: 'haskell', extension: 'hs'),
    'c#': (id: 'dotnet', extension: 'cs'),
    'csharp': (id: 'dotnet', extension: 'cs'),
  };

  static String? runtimeIdFor(String language) =>
      _runtimes[language.trim().toLowerCase()]?.id;

  Future<ChallengeRunResult> call({
    required String language,
    required String source,
    required String input,
  }) async {
    final runtime = _runtimes[language.trim().toLowerCase()];
    if (runtime == null) {
      return const ChallengeRunResult(
        exitCode: -1,
        stdout: '',
        stderr: 'لا يوجد مشغل مثبت ومعتمد لهذه اللغة.',
      );
    }
    try {
      final result = await _execute(
        runtimeId: runtime.id,
        source: source,
        fileName: 'main.${runtime.extension}',
      );
      final output = (result['output'] ?? result['stdout'] ?? '').toString();
      final succeeded = result['success'] == true;
      final rawExitCode = result['exitCode'];
      final exitCode = rawExitCode is num
          ? rawExitCode.toInt()
          : (succeeded ? 0 : -1);
      return ChallengeRunResult(
        exitCode: succeeded && exitCode == 0 ? 0 : (exitCode == 0 ? -1 : exitCode),
        stdout: output,
        stderr: succeeded ? '' : (result['error'] ?? result['stderr'] ?? output).toString(),
      );
    } catch (error) {
      return ChallengeRunResult(
        exitCode: -1,
        stdout: '',
        stderr: error.toString(),
      );
    }
  }
}
