import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/build_studio_model.dart';

void main() {
  test('keeps ordered stage events and reports verified artifact', () {
    final log = BuildStudioLog();
    final at = DateTime.utc(2026, 1, 1);
    log.record(BuildStage.resolving, 'Resolving dependencies', at: at);
    log.record(BuildStage.compiling, 'Compiling', at: at.add(const Duration(seconds: 1)));
    final artifact = const BuildArtifactInfo(
      path: 'build/app-release.apk',
      packageName: 'com.bisho.myapp',
      version: '1.0.410',
      versionCode: 1000410,
      sizeBytes: 1234,
      sha256: 'abc',
      release: true,
    );
    final result = log.complete(artifact);
    expect(result.succeeded, isTrue);
    expect(result.events.map((event) => event.stage),
        [BuildStage.resolving, BuildStage.compiling, BuildStage.completed]);
    expect(result.artifact?.versionCode, 1000410);
  });

  test('represents failure and cancellation without claiming an artifact', () {
    final failed = BuildStudioLog().fail('Gradle failed');
    expect(failed.failed, isTrue);
    expect(failed.artifact, isNull);
    final cancelled = BuildStudioLog().cancel();
    expect(cancelled.stage, BuildStage.cancelled);
    expect(cancelled.succeeded, isFalse);
  });
}
