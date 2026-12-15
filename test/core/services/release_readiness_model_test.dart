import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/release_readiness_model.dart';

void main() {
  test('allows build only after development gates pass', () {
    const readiness = ReleaseReadiness(
      testsPassed: true,
      analyzerPassed: true,
      compatibilityChecked: true,
      signatureVerified: false,
    );
    expect(readiness.readyForApkBuild, isTrue);
    expect(readiness.readyForDistribution, isFalse);
    expect(readiness.blockers(distribution: true),
        contains('APK signature is not verified'));
  });

  test('requires a real SHA-256 for distribution', () {
    const readiness = ReleaseReadiness(
      testsPassed: true,
      analyzerPassed: true,
      compatibilityChecked: true,
      signatureVerified: true,
      apkSha256: 'short',
    );
    expect(readiness.readyForDistribution, isFalse);
  });
}
