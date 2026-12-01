import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_runtime_service.dart';

void main() {
  test('LanguageRuntimeException keeps stage, category and report', () {
    const error = LanguageRuntimeException(
      'فشل',
      stage: 'install',
      category: 'PERMISSION',
      report: 'full diagnostic log',
    );
    expect(error.toString(), 'فشل');
    expect(error.stage, 'install');
    expect(error.category, 'PERMISSION');
    expect(error.report, 'full diagnostic log');
  });
}
