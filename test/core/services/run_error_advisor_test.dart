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

  test('explains insufficient storage with a recovery action', () {
    final message = RunErrorAdvisor.describe(
      Exception('No space left on device'),
    );
    expect(message, contains('مساحة التخزين غير كافية'));
  });

  test('formats storage and unsupported diagnostics on a new line', () {
    final storage = RunErrorAdvisor.describe(
      Exception('No space left on device'),
    );
    final unsupported = RunErrorAdvisor.describe(
      UnsupportedError('not supported'),
    );

    expect(storage, contains('\nالتفاصيل:'));
    expect(storage, isNot(contains(r'\nالتفاصيل:')));
    expect(unsupported, contains('\nالتفاصيل:'));
    expect(unsupported, isNot(contains(r'\nالتفاصيل:')));
  });

  test('explains unsupported execution paths', () {
    final message = RunErrorAdvisor.describe(
      UnsupportedError('not supported'),
    );
    expect(message, contains('لا يوجد مسار تشغيل معتمد'));
  });

  test('preserves unknown diagnostics in an actionable message', () {
    final message = RunErrorAdvisor.describe(
      Exception('unexpected provider error'),
    );
    expect(message, contains('unexpected provider error'));
    expect(message, contains('نقطة البداية'));
  });
}
