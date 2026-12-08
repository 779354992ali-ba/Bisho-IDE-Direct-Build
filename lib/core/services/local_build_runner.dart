import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'saf_file_service.dart';

class LocalBuildProgress {
  const LocalBuildProgress(this.message, {
    this.isError = false,
    this.progressPercent,
    this.stage = '',
    this.engineInstallProgress = false,
  });
  final String message;
  final bool isError;
  final int? progressPercent;
  final String stage;
  final bool engineInstallProgress;
}

/// Stages a SAF project into app-private storage and delegates execution to
/// the Android-side embedded Linux runtime. No shell command is run by Dart.
class LocalBuildRunner {
  static const _channel = 'com.bisho.ide/local_build';
  static const _events = 'com.bisho.ide/local_build/events';
  LocalBuildRunner();

  // One shared EventChannel subscription source prevents competing native
  // EventSinks when build logs and engine-install progress are observed together.
  static final Stream<LocalBuildProgress> _sharedProgress =
      const EventChannel(_events).receiveBroadcastStream().map((event) {
    final map = Map<Object?, Object?>.from(event as Map);
    final rawPercent = map['progressPercent'];
    return LocalBuildProgress(
      map['message']?.toString() ?? '',
      isError: map['isError'] == true,
      progressPercent: rawPercent is num ? rawPercent.toInt() : null,
      stage: map['stage']?.toString() ?? '',
      engineInstallProgress: map['engineInstallProgress'] == true,
    );
  });

  Stream<LocalBuildProgress> get progress => _sharedProgress;

  Future<String> stageProject(String projectUri, String projectName) async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>(
      'stageProjectFromSaf',
      {'projectUri': projectUri, 'projectName': projectName},
    );
    if (result?['success'] != true) {
      throw StateError(
        result?['message']?.toString() ?? 'تعذر تجهيز ملفات المشروع للبناء المحلي.',
      );
    }
    final path = result?['projectDirectory']?.toString() ?? '';
    if (path.isEmpty || !await Directory(path).exists()) {
      throw StateError('لم يتم إنشاء مجلد المشروع المرحلي بصورة صحيحة.');
    }
    if (!await File('$path/pubspec.yaml').exists()) {
      await removeStagedProject(path);
      throw StateError('المجلد المحدد ليس جذر مشروع Flutter صالحًا.');
    }
    return path;
  }

  Future<void> removeStagedProject(String projectDirectory) async {
    final directory = Directory(projectDirectory);
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  /// Starts a persistent Flutter Web dev server for an already staged project.
  /// This is a Web preview, not an Android APK or a native Android embedding.
  Future<String> startWebPreview(
    String projectDirectory, {
    required String projectUri,
  }) async {
    final result = await const MethodChannel(_channel).invokeMapMethod<Object?, Object?>(
      'startFlutterWebPreview',
      {'projectDirectory': projectDirectory, 'projectUri': projectUri},
    );
    if (result == null || result['success'] != true) {
      throw StateError(
        result?['message']?.toString() ?? 'تعذر تشغيل خادم معاينة Flutter Web.',
      );
    }
    final url = result['url']?.toString() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1') {
      throw StateError('لم يُرجع خادم المعاينة رابط localhost آمنًا ومتوقعًا.');
    }
    return url;
  }

  Future<Map<Object?, Object?>> webPreviewState() async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>('getFlutterWebPreviewState');
    return result ?? <Object?, Object?>{'success': false, 'running': false};
  }

  Future<void> pauseWebPreview() async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>('pauseFlutterWebPreview');
    if (result != null && result['success'] != true) {
      throw StateError(
        result['message']?.toString() ?? 'تعذر تعليق جلسة المعاينة مؤقتًا.',
      );
    }
  }

  Future<void> hotReloadWebPreview({
    required String projectUri,
    required String projectDirectory,
  }) async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>(
      'reloadFlutterWebPreview',
      {'projectUri': projectUri, 'projectDirectory': projectDirectory},
    );
    if (result == null || result['success'] != true) {
      throw StateError(
        result?['message']?.toString() ?? 'تعذر إرسال Hot Reload إلى Flutter.',
      );
    }
  }

  Future<void> stopWebPreview() async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>('stopFlutterWebPreview');
    if (result != null && result['success'] != true) {
      throw StateError(
        result['message']?.toString() ?? 'تعذر إيقاف خادم المعاينة.',
      );
    }
  }

  Future<String> build(String projectDirectory, {String mode = 'debug'}) async {
    if (mode != 'debug' && mode != 'release') {
      throw ArgumentError.value(mode, 'mode', 'وضع البناء يجب أن يكون debug أو release.');
    }
    final result = await const MethodChannel(_channel).invokeMapMethod<Object?, Object?>(
      'runBuild', {'projectDirectory': projectDirectory, 'mode': mode},
    );
    if (result == null || result['success'] != true) {
      throw StateError(result?['message']?.toString() ?? 'فشل تنفيذ البناء المحلي.');
    }
    final artifact = result['artifactPath']?.toString() ?? '';
    if (artifact.isEmpty || !artifact.toLowerCase().endsWith('.apk')) {
      throw StateError('انتهى أمر البناء دون إرجاع مسار APK صالح.');
    }
    final artifactFile = File(artifact);
    if (!await artifactFile.exists() || await artifactFile.length() < 64 * 1024) {
      throw StateError('انتهى أمر البناء دون العثور على APK مكتمل بالحجم المتوقع.');
    }
    return artifact;
  }

  Future<String> saveArtifactToSaf({
    required String artifactPath,
    required String parentUri,
    String fileName = 'app-release.apk',
  }) async {
    final result = await const MethodChannel(_channel).invokeMapMethod<Object?, Object?>(
      'saveArtifactToSaf', {
        'artifactPath': artifactPath,
        'parentUri': parentUri,
        'fileName': SafFileService.validateChildName(fileName),
      },
    );
    if (result?['success'] != true) {
      throw StateError(result?['message']?.toString() ?? 'تعذر حفظ APK في مجلد المشروع.');
    }
    final uri = result?['uri']?.toString() ?? '';
    if (!uri.startsWith('content://')) {
      throw StateError('تم حفظ APK لكن Android لم يُرجع رابط الملف الآمن.');
    }
    return uri;
  }

  Future<Map<Object?, Object?>> installArtifact({
    required String artifactPath,
    required String apkUri,
  }) async {
    final result = await const MethodChannel(_channel).invokeMapMethod<Object?, Object?>(
      'installArtifact',
      {'artifactPath': artifactPath, 'apkUri': apkUri},
    );
    if (result == null || result['success'] != true) {
      if (result?['permissionRequired'] == true) return result!;
      throw StateError(result?['message']?.toString() ?? 'تعذر فتح مثبت APK في Android.');
    }
    return result;
  }

  Future<Map<Object?, Object?>> cleanStorage() async {
    final result = await const MethodChannel(_channel)
        .invokeMapMethod<Object?, Object?>('cleanBuildStorage');
    if (result == null || result['success'] != true) {
      throw StateError(
        result?['message']?.toString() ?? 'تعذر تنظيف مخلفات البناء.',
      );
    }
    return result;
  }

  Future<void> cancel() => const MethodChannel(_channel).invokeMethod<void>('cancelBuild');
}
