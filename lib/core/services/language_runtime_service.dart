import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'language_runtime_pack_service.dart';

/// Structured failure from the native runtime host.
class LanguageRuntimeException implements Exception {
  const LanguageRuntimeException(this.message, {
    this.stage = '',
    this.category = '',
    this.report = '',
  });

  final String message;
  final String stage;
  final String category;
  final String report;

  @override
  String toString() => message;
}

class LanguageRuntimeService {
  static const _channel = MethodChannel('com.bisho.ide/language_runtimes');
  static const _rootfsUrl =
      'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/bisho-alpine-python-3.23.8-65ce2f49774d/alpine-python-arm64-rootfs.tar.gz';
  static const _rootfsName = 'alpine-python-arm64-rootfs.tar.gz';
  static const _maxArchiveBytes = 256 * 1024 * 1024;

  HttpClient? _activeClient;
  bool _cancelRequested = false;
  final LanguageRuntimePackService _runtimePackService =
      LanguageRuntimePackService();

  Future<Map<Object?, Object?>> inspect() async {
    return await _channel.invokeMapMethod<Object?, Object?>('inspect') ??
        const <Object?, Object?>{};
  }

  Future<void> ensureEnvironment({
    void Function(String message, int received, int total)? onProgress,
  }) async {
    final state = await inspect();
    if (state['rootfsInstalled'] == true) return;

    final support = await getApplicationSupportDirectory();
    final downloads =
        Directory('${support.path}/bisho-language-runtimes-downloads');
    await downloads.create(recursive: true);
    final archive = File('${downloads.path}/$_rootfsName');
    final partial = File('${downloads.path}/$_rootfsName.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 2;
    _activeClient = client;
    _cancelRequested = false;

    try {
      // The Alpine CDN may redirect both the archive and its checksum.
      // Follow a bounded number of redirects instead of rejecting valid CDN responses.
      onProgress?.call('جلب بصمة Alpine الرسمية...', 0, 0);
      final checksumText = await _getText(client, '$_rootfsUrl.sha256');
      final match = RegExp(
        r'^\s*([0-9a-fA-F]{64})\s+\*?([^\s]+)\s*$',
        multiLine: true,
      ).firstMatch(checksumText);
      if (match == null ||
          match.group(2) != _rootfsName ||
          !_isValidDigest(match.group(1)!)) {
        throw const FormatException(
          'ملف SHA-256 الرسمي غير مكتمل أو لا يطابق أرشيف Alpine المطلوب.',
        );
      }
      final expected = match.group(1)!.toLowerCase();

      onProgress?.call('تنزيل بيئة اللغات ARM64...', 0, 0);
      final request = await client.getUrl(Uri.parse(_rootfsUrl));
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/gzip, application/octet-stream',
      );
      final response = await request.close().timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw TimeoutException('انتهت مهلة الاتصال بخادم Alpine.'),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'تعذر تنزيل Alpine: HTTP ${response.statusCode}',
          uri: request.uri,
        );
      }
      final total = response.contentLength;
      if (total <= 0 || total > _maxArchiveBytes) {
        throw StateError(
          'حجم بيئة اللغات غير معروف أو يتجاوز 256 MB؛ لن يبدأ تنزيل غير محدود.',
        );
      }

      if (await partial.exists()) await partial.delete();
      final sink = partial.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 90),
          onTimeout: (sink) => sink.addError(
            TimeoutException('توقف تدفق البيانات من خادم Alpine.'),
          ),
        )) {
          _throwIfCancelled();
          received += chunk.length;
          if (received > total || received > _maxArchiveBytes) {
            throw StateError('تجاوز تنزيل Alpine الحجم المعلن.');
          }
          sink.add(chunk);
          onProgress?.call('تنزيل بيئة اللغات...', received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      _throwIfCancelled();
      if (received != total || !await partial.exists() ||
          await partial.length() != total) {
        throw StateError('حجم تنزيل Alpine غير مطابق للحجم المعلن.');
      }

      onProgress?.call('التحقق من SHA-256...', received, total);
      final actual = (await sha256.bind(partial.openRead()).first).toString();
      if (actual != expected) {
        throw const FormatException(
          'فشلت مطابقة SHA-256 لأرشيف Alpine؛ تم رفض الملف.',
        );
      }
      _throwIfCancelled();
      if (await archive.exists()) await archive.delete();
      await partial.rename(archive.path);

      onProgress?.call('فك بيئة اللغات والتحقق منها...', received, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'installRootfs',
        {'archivePath': archive.path, 'sha256': expected},
      );
      if (result?['success'] != true) {
        throw StateError(
          result?['message']?.toString() ?? 'فشل تجهيز بيئة محركات اللغات.',
        );
      }
      // Provision only the shared PRoot host. Python itself is installed and
      // verified separately as an isolated Runtime Pack, never through APK here.
      final verifiedState = await inspect();
      if (verifiedState['rootfsInstalled'] != true) {
        throw StateError('لم تكتمل تهيئة بيئة PRoot الأساسية؛ لم يتم تعديل الحزم المثبتة.');
      }
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
      if (await archive.exists()) await archive.delete();
    }
  }

  Future<Map<Object?, Object?>> manage(
    String runtimeId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    if (LanguageRuntimePackService.supportedRuntimeIds.contains(runtimeId)) {
      return _runtimePackService.manage(
        runtimeId,
        action,
        onProgress: onProgress,
      );
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'manage',
      {'runtimeId': runtimeId, 'action': action},
    );
    if (result?['success'] != true) {
      throw LanguageRuntimeException(
        result?['message']?.toString() ?? 'فشلت عملية محرك اللغة.',
        stage: result?['stage']?.toString() ?? '',
        category: result?['category']?.toString() ?? '',
        report: result?['report']?.toString() ?? '',
      );
    }
    return result ?? const <Object?, Object?>{};
  }

  /// Python's proven native execution path is the canonical path for every
  /// language. Runtime-specific differences are limited to command and suffix.
  Future<Map<Object?, Object?>> executePython(
    String source, {
    String fileName = 'main.py',
  }) => executeLanguage(
        source: source,
        runtimeId: 'python',
        fileName: fileName,
      );

  void _validatePythonProjectFiles(
    Map<String, String> files,
    String entryFile,
  ) {
    if (files.isEmpty || files.length > 64) {
      throw const LanguageRuntimeException(
        'مشروع Python يجب أن يحتوي من 1 إلى 64 ملفاً نصياً.',
      );
    }
    var totalBytes = 0;
    for (final entry in files.entries) {
      final path = entry.key;
      if (path.isEmpty ||
          path.startsWith('/') ||
          path.contains('\\') ||
          path.contains(String.fromCharCode(0)) ||
          path.length > 240 ||
          RegExp(r'^[A-Za-z]:').hasMatch(path) ||
          path.split('/').any(
            (part) => part.isEmpty || part == '.' || part == '..' || part.length > 100,
          )) {
        throw const LanguageRuntimeException('مسار ملف مشروع Python غير صالح.');
      }
      totalBytes += utf8.encode(entry.value).length;
      if (totalBytes > 2 * 1024 * 1024) {
        throw const LanguageRuntimeException(
          'ملفات مشروع Python النصية تتجاوز الحد الآمن البالغ 2 MB.',
        );
      }
    }
    if (!files.containsKey(entryFile)) {
      throw const LanguageRuntimeException(
        'ملف البداية غير موجود ضمن ملفات المشروع.',
      );
    }
  }

  /// Execute a bounded multi-file Python workspace using the existing
  /// app-private PRoot host. Only UTF-8 text files are accepted.
  Future<Map<Object?, Object?>> executePythonProject({
    required Map<String, String> files,
    required String entryFile,
  }) async {
    _validatePythonProjectFiles(files, entryFile);
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'executePythonProject',
      {'files': files, 'entryFile': entryFile},
    );
    if (result == null) {
      throw const LanguageRuntimeException(
        'لم يصل رد من محرك تشغيل مشروع Python.',
      );
    }
    return result;
  }

  /// Start a multi-file Flask project using the same staged project tree.
  Future<Map<Object?, Object?>> startPythonProjectWebApp({
    required Map<String, String> files,
    required String entryFile,
  }) async {
    _validatePythonProjectFiles(files, entryFile);
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'startPythonProjectWebApp',
      {'files': files, 'entryFile': entryFile},
    );
    if (result == null) {
      throw const LanguageRuntimeException(
        'لم يصل رد من خادم معاينة مشروع Python.',
      );
    }
    if (result['success'] != true) {
      throw LanguageRuntimeException(
        result['output']?.toString() ?? 'تعذرت معاينة مشروع Python.',
      );
    }
    return result;
  }

  Future<Map<Object?, Object?>> executeRuntime({
    required String runtimeId,
    required String source,
    required String fileName,
  }) => executeLanguage(
        source: source,
        runtimeId: runtimeId,
        fileName: fileName,
      );

  Future<Map<Object?, Object?>> executeLanguage({
    required String runtimeId,
    required String source,
    required String fileName,
  }) async {
    const supported = <String>{
      'python', 'dart', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash', 'dotnet', 'kotlin', 'sql', 'r', 'typescript', 'powershell', 'elixir', 'haskell',
    };
    if (!supported.contains(runtimeId)) {
      throw LanguageRuntimeException('لا يوجد مشغل معتمد للمحرك: $runtimeId');
    }
    final sourceBytes = utf8.encode(source);
    if ((sourceBytes.isEmpty && runtimeId != 'python') ||
        sourceBytes.length > 512 * 1024) {
      throw const LanguageRuntimeException('حجم ملف المصدر غير صالح (الحد الأقصى 512 KB).');
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'executePython',
      {'runtimeId': runtimeId, 'source': source, 'fileName': fileName},
    );
    if (result == null) {
      throw const LanguageRuntimeException('لم يصل رد من محرك اللغة.');
    }
    return result;
  }

  Future<Map<Object?, Object?>> startPythonWebApp(String source) async {
    if (utf8.encode(source).length > 512 * 1024) {
      throw const LanguageRuntimeException(
        'ملف Python أكبر من الحد المسموح للتشغيل (512 KB).',
      );
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'startPythonWebApp',
      {'source': source},
    );
    if (result == null) {
      throw const LanguageRuntimeException('لم يصل رد من خادم Python.');
    }
    if (result['success'] != true) {
      throw LanguageRuntimeException(
        result['message']?.toString() ?? 'تعذر تشغيل واجهة Python.',
      );
    }
    return result;
  }

  Future<void> stopPythonWebApp() async {
    await _channel.invokeMethod<bool>('stopPythonWebApp');
  }

  Future<String> pythonWebAppOutput() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'pythonWebAppOutput',
    );
    return result?['output']?.toString() ?? '';
  }

  Future<Map<Object?, Object?>> diagnose() async {
    return await _channel.invokeMapMethod<Object?, Object?>('diagnose') ??
        const <Object?, Object?>{};
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    _activeClient?.close(force: true);
    await _runtimePackService.cancel();
    await _channel.invokeMethod<void>('cancel');
  }

  void _throwIfCancelled() {
    if (_cancelRequested) {
      throw const HttpException('ألغى المستخدم تنزيل بيئة اللغات.');
    }
  }

  bool _isValidDigest(String value) =>
      value.length == 64 &&
      value.split('').every((char) =>
          '0123456789abcdefABCDEF'.contains(char));

  Future<String> _getText(HttpClient client, String url) async {
    final request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.maxRedirects = 5;
    request.headers.set(HttpHeaders.acceptHeader, 'text/plain');
    final response = await request.close().timeout(
      const Duration(minutes: 2),
      onTimeout: () => throw TimeoutException('انتهت مهلة جلب بصمة Alpine.'),
    );
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'تعذر جلب بصمة Alpine: HTTP ${response.statusCode}',
        uri: request.uri,
      );
    }
    if (response.contentLength > 16 * 1024) {
      throw const FormatException('ملف بصمة Alpine أكبر من المتوقع.');
    }
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk))
        .timeout(const Duration(seconds: 30));
    _throwIfCancelled();
    return utf8.decode(bytes);
  }
}
