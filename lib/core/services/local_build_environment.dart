import 'package:flutter/services.dart';

class StorageUsage {
  const StorageUsage({required this.label, required this.bytes});

  final String label;
  final int bytes;

  String get sizeLabel {
    if (bytes <= 0) return '0 MB';
    final gib = bytes / (1024 * 1024 * 1024);
    if (gib >= 0.1) return '${gib.toStringAsFixed(2)} GB';
    final mib = bytes / (1024 * 1024);
    return '${mib.toStringAsFixed(0)} MB';
  }

  factory StorageUsage.fromMap(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    final raw = map['bytes'];
    final bytes = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '') ?? 0;
    return StorageUsage(label: map['label']?.toString() ?? 'غير معروف', bytes: bytes);
  }
}

/// Device and toolchain diagnostics for the on-device Flutter build feature.
///
/// A local Debug build is ready after the Flutter toolchain is installed,
/// supported on this device, and has passed the real device-side Debug APK
/// probe. The separate Alpine language-runtime environment and Release/AOT
/// proof are optional capabilities and must not block Debug builds.
class LocalBuildEnvironment {
  const LocalBuildEnvironment({
    required this.deviceAbi,
    required this.androidVersion,
    required this.availableBytes,
    required this.storageBreakdown,
    required this.engineInstalled,
    required this.alpineRootfsInstalled,
    required this.deviceSupported,
    required this.runtimeVerified,
    required this.debugBuildVerified,
    this.debugVerificationFailure = '',
    required this.releaseBuildVerified,
    required this.requiredStorageBytes,
    required this.missingRequirements,
    required this.canBuildLocally,
    required this.message,
  });

  final String deviceAbi;
  final int androidVersion;
  final int availableBytes;
  final List<StorageUsage> storageBreakdown;
  final bool engineInstalled;
  /// Status of the separate Alpine language-runtime environment only.
  final bool alpineRootfsInstalled;
  final bool deviceSupported;
  /// Kept for diagnostics; currently represents the Release verification proof.
  final bool runtimeVerified;
  final bool debugBuildVerified;
  /// Native reason why the persisted Debug proof is not accepted, if any.
  final String debugVerificationFailure;
  final bool releaseBuildVerified;
  final int requiredStorageBytes;
  final List<String> missingRequirements;
  final bool canBuildLocally;
  final String message;

  static int _readInt(Object? value, {int fallback = 0}) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  factory LocalBuildEnvironment.fromMap(Map<Object?, Object?> map) {
    final engineInstalled = map['engineInstalled'] == true;
    final alpineRootfsInstalled = map['alpineRootfsInstalled'] == true;
    final deviceSupported = map['deviceSupported'] == true;
    final runtimeVerified = map['runtimeVerified'] == true;
    final debugBuildVerified = map['debugBuildVerified'] == true;
    final releaseBuildVerified = map['releaseBuildVerified'] == true;
    // Match native Debug readiness. Alpine belongs to the independent language
    // runtime installer, while runtimeVerified is the separate Release proof.
    // Neither is a prerequisite for a verified local Flutter Debug build.
    final canBuildLocally = map['canBuildLocally'] == true &&
        engineInstalled &&
        deviceSupported &&
        debugBuildVerified;
    return LocalBuildEnvironment(
      deviceAbi: map['deviceAbi']?.toString() ?? 'غير معروف',
      androidVersion: _readInt(map['androidVersion']),
      availableBytes: _readInt(map['availableBytes']),
      storageBreakdown: (map['storageBreakdown'] is List
              ? map['storageBreakdown'] as List
              : const <Object?>[])
          .map(StorageUsage.fromMap)
          .toList(growable: false),
      engineInstalled: engineInstalled,
      alpineRootfsInstalled: alpineRootfsInstalled,
      deviceSupported: deviceSupported,
      runtimeVerified: runtimeVerified,
      debugBuildVerified: debugBuildVerified,
      debugVerificationFailure: map['debugVerificationFailure']?.toString() ?? '',
      releaseBuildVerified: releaseBuildVerified,
      requiredStorageBytes: _readInt(map['requiredStorageBytes']),
      missingRequirements: (map['missingRequirements'] is List
              ? map['missingRequirements'] as List
              : const <Object?>[])
          .map((item) => item.toString())
          .toList(growable: false),
      canBuildLocally: canBuildLocally,
      message: map['message']?.toString() ?? 'تعذر تحديد حالة بيئة البناء.',
    );
  }

  /// The engine itself is verified for on-device Debug builds, independent of\n  /// temporary storage capacity and whether a project has been selected.\n  bool get debugEngineVerified =>\n      engineInstalled && deviceSupported && debugBuildVerified;\n\n  String get availableStorageLabel => _formatBytes(availableBytes);

  String get requiredStorageLabel => _formatBytes(requiredStorageBytes);

  bool get hasKnownStorage => availableBytes > 0 && requiredStorageBytes > 0;

  bool get hasSufficientStorage =>
      hasKnownStorage && availableBytes >= requiredStorageBytes;

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return 'غير متاح';
    final gib = bytes / (1024 * 1024 * 1024);
    return '${gib.toStringAsFixed(1)} GB';
  }
}

class LocalBuildEnvironmentService {
  static const MethodChannel _channel =
      MethodChannel('com.bisho.ide/local_build');

  Future<LocalBuildEnvironment> inspect() async {
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'inspectEnvironment',
      );
      if (result == null) {
        throw PlatformException(
          code: 'EMPTY_RESULT',
          message: 'لم تُرجع خدمة Android معلومات بيئة البناء.',
        );
      }
      return LocalBuildEnvironment.fromMap(result);
    } on PlatformException catch (error) {
      return _unavailable(
        'فشل فحص محرك البناء المحلي: ${error.message ?? error.code}',
      );
    } on MissingPluginException {
      return _unavailable(
        'خدمة البناء المحلية غير مدمجة في هذه النسخة من التطبيق.',
      );
    }
  }

  Future<Map<Object?, Object?>> probeEngine() async {
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>('probeEngine');
      return result ??
          <Object?, Object?>{
            'success': false,
            'message': 'لم تُرجع خدمة المحرك نتيجة الاختبار.',
          };
    } on PlatformException catch (error) {
      return <Object?, Object?>{
        'success': false,
        'message': error.message ?? error.code,
      };
    } on MissingPluginException {
      return <Object?, Object?>{
        'success': false,
        'message': 'خدمة فحص المحرك غير مدمجة في هذه النسخة.',
      };
    } catch (error) {
      return <Object?, Object?>{
        'success': false,
        'message': 'تعذر فحص المحرك: $error',
      };
    }
  }

  LocalBuildEnvironment _unavailable(String message) {
    return LocalBuildEnvironment(
      deviceAbi: 'غير معروف',
      androidVersion: 0,
      availableBytes: 0,
      storageBreakdown: const [],
      engineInstalled: false,
      alpineRootfsInstalled: false,
      deviceSupported: false,
      runtimeVerified: false,
      debugBuildVerified: false,
      releaseBuildVerified: false,
      requiredStorageBytes: 1024 * 1024 * 1024,
      missingRequirements: const [],
      canBuildLocally: false,
      message: message,
    );
  }
}
