import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/testing/device_test_center_screen.dart';

void main() {
  test('device check results preserve identity and update status', () {
    const initial = DeviceCheckResult(
      id: 'storage',
      title: 'مساحة التخزين',
      category: 'الملفات',
      status: DeviceCheckStatus.pending,
      details: 'لم يبدأ',
    );
    final passed = initial.copyWith(
      status: DeviceCheckStatus.passed,
      details: 'نجح',
      duration: const Duration(milliseconds: 12),
    );

    expect(passed.id, 'storage');
    expect(passed.title, initial.title);
    expect(passed.status, DeviceCheckStatus.passed);
    expect(passed.details, 'نجح');
    expect(passed.duration.inMilliseconds, 12);
  });

  test('instrumentation and permission-dependent checks are disclosed', () {
    expect(
      DeviceTestRunner.externalChecks.any((item) => item.contains('Instrumentation')),
      isTrue,
    );
    expect(
      DeviceTestRunner.externalChecks.any((item) => item.contains('SAF')),
      isTrue,
    );
  });
}
