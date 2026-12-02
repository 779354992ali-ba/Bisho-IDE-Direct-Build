import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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

  Future<Map<Object?, Object?>> inspect() async {
    return await _channel.invokeMapMethod<Object?, Object?>('inspect') ??
        const <Object?, Object?>{};
  }

  Future<void> ensureEnvironment({
    void Function(String message, int received, int total)? onProgress,
  }) async {
    final state = await inspect();
    final currentRuntimes = state['installed'];
    final pythonReady = currentRuntimes is Map && currentRuntimes['python'] == true;
    if (state['rootfsInstalled'] == true && pythonReady) return;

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
      // Do not report provisioning as complete until Python and pip actually run
      // inside the active rootfs (including the additive path for existing users).
      final verifiedState = await inspect();
      final verifiedRuntimes = verifiedState['installed'];
      if (verifiedState['rootfsInstalled'] != true ||
          verifiedRuntimes is! Map ||
          verifiedRuntimes['python'] != true) {
        throw StateError(
          'تم الحفاظ على بيئة Alpine الحالية، لكن اختبار Python وpip لم ينجح. '
          'لم يتم استبدال ملفات البيئة الموجودة.',
        );
      }
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
      if (await archive.exists()) await archive.delete();
    }
  }

  Future<Map<Object?, Object?>> manage(String runtimeId, String action) async {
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

  Future<Map<Object?, Object?>> executePython(String source) async {
    if (utf8.encode(source).length > 512 * 1024) {
      throw const LanguageRuntimeException(
        'ملف Python أكبر من الحد المسموح للتشغيل (512 KB).',
      );
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'executePython',
      {'source': source},
    );
    if (result == null) {
      throw const LanguageRuntimeException('لم يصل رد من محرك Python.');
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

  Future<Map<Object?, Object?>> startPythonWebProject({
    required Map<String, Uint8List> files,
    required String entrypoint,
  }) async {
    if (files.isEmpty || files.length > 400) {
      throw const LanguageRuntimeException(
        'يجب أن يحتوي مشروع Python على 1 إلى 400 ملف.',
      );
    }
    var totalBytes = 0;
    for (final entry in files.entries) {
      final path = entry.key;
      if (path.isEmpty || path.startsWith('/') || path.contains('\\\\') ||
          path.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const LanguageRuntimeException('يوجد مسار ملف غير آمن في المشروع.');
      }
      if (entry.value.lengthInBytes > 4 * 1024 * 1024) {
        throw LanguageRuntimeException('الملف $path يتجاوز 4 MB.');
      }
      totalBytes += entry.value.lengthInBytes;
      if (totalBytes > 16 * 1024 * 1024) {
        throw const LanguageRuntimeException(
          'حجم ملفات المعاينة يتجاوز 16 MB.',
        );
      }
    }
    if (!files.containsKey(entrypoint)) {
      throw const LanguageRuntimeException('ملف البداية غير موجود في المشروع.');
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'startPythonWebProject',
      <String, Object>{
        'files': files,
        'entrypoint': entrypoint,
      },
    );
    if (result == null) {
      throw const LanguageRuntimeException('لم يصل رد من خادم مشروع Python.');
    }
    if (result['success'] != true) {
      throw LanguageRuntimeException(
        result['message']?.toString() ?? 'تعذر تشغيل مشروع Python.',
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
