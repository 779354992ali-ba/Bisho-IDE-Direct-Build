import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/engine_health_report.dart';
import 'package:bisho_ide/core/services/local_build_environment.dart';

void main() {
  group('EngineHealthReport', () {
    test('does not report ready before a verified Debug build', () {
      final environment = LocalBuildEnvironment.fromMap({
        'deviceAbi': 'arm64-v8a',
        'androidVersion': 30,
        'availableBytes': 16 * 1024 * 1024 * 1024,
        'engineInstalled': true,
        'alpineRootfsInstalled': true,
        'deviceSupported': true,
        'runtimeVerified': false,
        'debugBuildVerified': false,
        'releaseBuildVerified': false,
        'requiredStorageBytes': 2 * 1024 * 1024 * 1024,
        'canBuildLocally': false,
      });

      final report = EngineHealthReport.fromEnvironment(environment);
      expect(report.failed, 0);
      expect(report.warnings, greaterThan(0));
      expect(report.isReady, isFalse);
    });

    test('Debug proof is sufficient without Alpine or Release proof', () {
      final environment = LocalBuildEnvironment.fromMap({
        'deviceAbi': 'arm64-v8a',
        'androidVersion': 30,
        'availableBytes': 8 * 1024 * 1024 * 1024,
        'engineInstalled': true,
        'alpineRootfsInstalled': false,
        'deviceSupported': true,
        'runtimeVerified': false,
        'debugBuildVerified': true,
        'releaseBuildVerified': false,
        'requiredStorageBytes': 2 * 1024 * 1024 * 1024,
        'canBuildLocally': true,
      });

      final report = EngineHealthReport.fromEnvironment(environment);
      expect(environment.canBuildLocally, isTrue);
      expect(report.checks.any((check) =>
          check.title == 'Alpine لمترجمات اللغات' &&
          check.state == EngineCheckState.warning), isTrue);
      expect(report.checks.any((check) =>
          check.title == 'إثبات Release/AOT' &&
          check.state == EngineCheckState.warning), isTrue);
      expect(report.isReady, isTrue);
      expect(report.headline, contains('جاهز'));
    });

    test('reports ready when every verification is present', () {
      final environment = LocalBuildEnvironment.fromMap({
        'deviceAbi': 'arm64-v8a',
        'androidVersion': 30,
        'availableBytes': 16 * 1024 * 1024 * 1024,
        'engineInstalled': true,
        'alpineRootfsInstalled': true,
        'deviceSupported': true,
        'runtimeVerified': true,
        'debugBuildVerified': true,
        'releaseBuildVerified': true,
        'requiredStorageBytes': 2 * 1024 * 1024 * 1024,
        'canBuildLocally': true,
      });

      final report = EngineHealthReport.fromEnvironment(environment);
      expect(report.failed, 0);
      expect(report.warnings, 0);
      expect(report.isReady, isTrue);
    });

    test('known insufficient storage remains a blocking failure', () {
      final environment = LocalBuildEnvironment.fromMap({
        'deviceAbi': 'arm64-v8a',
        'engineInstalled': true,
        'alpineRootfsInstalled': false,
        'deviceSupported': true,
        'runtimeVerified': false,
        'debugBuildVerified': true,
        'releaseBuildVerified': false,
        'availableBytes': 1,
        'requiredStorageBytes': 2,
        'canBuildLocally': false,
      });

      final report = EngineHealthReport.fromEnvironment(environment);
      expect(report.checks.any((check) =>
          check.title == 'مساحة التخزين' &&
          check.state == EngineCheckState.failed), isTrue);
      expect(report.isReady, isFalse);
    });

    test('fails health report for a non-ARM64 device', () {
      final environment = LocalBuildEnvironment.fromMap({
        'deviceAbi': 'armeabi-v7a',
        'engineInstalled': true,
        'deviceSupported': false,
        'runtimeVerified': true,
        'debugBuildVerified': true,
        'releaseBuildVerified': true,
        'availableBytes': 8 * 1024 * 1024 * 1024,
        'requiredStorageBytes': 2 * 1024 * 1024 * 1024,
        'canBuildLocally': false,
      });

      final report = EngineHealthReport.fromEnvironment(environment);
      expect(report.failed, greaterThan(0));
      expect(report.isReady, isFalse);
    });
  });
}
