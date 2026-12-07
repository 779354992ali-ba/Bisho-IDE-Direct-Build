import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/run_error_advisor.dart';

void main() {
  test('explains SAF permission failures and preserves the diagnostic', () {
    final message = RunErrorAdvisor.describe(
      Exception('Permission denied while reading document'),
    );
    expect(message, contains('أعد اختيار مجلد المشروع'));
    expect(message, contains('Permission denied'));
  });

  test('explains missing files and preserves the diagnostic', () {
    final message = RunErrorAdvisor.describe(
      Exception('No such file or directory'),
    );
    expect(message, contains('تعذر العثور'));
    expect(message, contains('No such file'));
  });

  test('preserves unknown diagnostics in an actionable message', () {
    final message = RunErrorAdvisor.describe(
      Exception('unexpected provider error'),
    );
    expect(message, contains('unexpected provider error'));
    expect(message, contains('نقطة البداية'));
  });
}
