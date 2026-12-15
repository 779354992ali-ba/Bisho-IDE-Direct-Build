class ReleaseReadiness {
  const ReleaseReadiness({
    required this.testsPassed,
    required this.analyzerPassed,
    required this.compatibilityChecked,
    required this.signatureVerified,
    this.apkSha256,
  });

  final bool testsPassed;
  final bool analyzerPassed;
  final bool compatibilityChecked;
  final bool signatureVerified;
  final String? apkSha256;

  bool get readyForApkBuild =>
      testsPassed && analyzerPassed && compatibilityChecked;

  bool get readyForDistribution =>
      readyForApkBuild && signatureVerified &&
      apkSha256 != null && apkSha256!.length == 64;

  List<String> blockers({bool distribution = false}) {
    final errors = <String>[];
    if (!testsPassed) errors.add('tests have not passed');
    if (!analyzerPassed) errors.add('analyzer has not passed');
    if (!compatibilityChecked) errors.add('compatibility has not been checked');
    if (distribution) {
      if (!signatureVerified) errors.add('APK signature is not verified');
      if (apkSha256 == null || apkSha256!.length != 64) {
        errors.add('valid APK SHA-256 is missing');
      }
    }
    return List.unmodifiable(errors);
  }
}
