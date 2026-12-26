import 'dart:convert';

enum VisualBuildTarget { debugApk, releaseApk, androidAppBundle, flutterProject }

class VisualReleaseConfiguration {
  const VisualReleaseConfiguration({
    this.appName = 'My Visual App',
    this.applicationId = 'com.example.myvisualapp',
    this.versionName = '1.0.0',
    this.versionCode = 1,
    this.target = VisualBuildTarget.debugApk,
    this.keystoreFileName = '',
  });

  final String appName;
  final String applicationId;
  final String versionName;
  final int versionCode;
  final VisualBuildTarget target;
  final String keystoreFileName;

  static final RegExp _applicationId = RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$',
  );
  static final RegExp _version = RegExp(r'^\\d+\\.\\d+\\.\\d+(?:[-+][A-Za-z0-9.-]+)?$');

  List<String> validate({bool requireReleaseSigning = false, bool hasKeystore = false}) {
    final errors = <String>[];
    if (appName.trim().isEmpty) errors.add('اسم التطبيق مطلوب.');
    if (appName.trim().length > 50) errors.add('اسم التطبيق يجب ألا يتجاوز 50 حرفاً.');
    if (!_applicationId.hasMatch(applicationId.trim())) {
      errors.add('معرّف الحزمة غير صالح. استخدم صيغة مثل com.example.myapp.');
    }
    if (!_version.hasMatch(versionName.trim())) errors.add('صيغة Version Name غير صالحة؛ استخدم 1.0.0.');
    if (versionCode < 1) errors.add('Version Code يجب أن يكون عدداً موجباً.');
    if (requireReleaseSigning && !hasKeystore) errors.add('إصدار Release يحتاج ملف Keystore صالحاً أو توقيع Debug التجريبي.');
    return List.unmodifiable(errors);
  }

  Map<String, Object?> toJson() => {
    'appName': appName,
    'applicationId': applicationId,
    'versionName': versionName,
    'versionCode': versionCode,
    'target': target.name,
    'keystoreFileName': keystoreFileName,
  };

  factory VisualReleaseConfiguration.fromJson(Object? raw) {
    if (raw is! Map) return const VisualReleaseConfiguration();
    final targetName = raw['target']?.toString();
    return VisualReleaseConfiguration(
      appName: raw['appName']?.toString() ?? 'My Visual App',
      applicationId: raw['applicationId']?.toString() ?? 'com.example.myvisualapp',
      versionName: raw['versionName']?.toString() ?? '1.0.0',
      versionCode: (raw['versionCode'] as num?)?.toInt() ?? 1,
      target: VisualBuildTarget.values.firstWhere(
        (value) => value.name == targetName,
        orElse: () => VisualBuildTarget.debugApk,
      ),
      keystoreFileName: raw['keystoreFileName']?.toString() ?? '',
    );
  }

  String encode() => jsonEncode(toJson());
}

class VisualReleasePreflightItem {
  const VisualReleasePreflightItem(this.label, this.passed, this.detail);
  final String label;
  final bool passed;
  final String detail;
}

class VisualReleasePreflightReport {
  const VisualReleasePreflightReport(this.items);
  final List<VisualReleasePreflightItem> items;
  bool get isReady => items.every((item) => item.passed);
  int get passedCount => items.where((item) => item.passed).length;
  int get failedCount => items.length - passedCount;
}
