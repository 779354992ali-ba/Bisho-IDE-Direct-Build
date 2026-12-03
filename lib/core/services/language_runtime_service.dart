import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

  static const _runtimeCatalogUrl =
      'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-latest/runtime-catalog.json';
  static const _runtimePackIds = <String>{
    'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash', 'dotnet', 'kotlin',
  };
  static const _maxRuntimePackBytes = 2 * 1024 * 1024 * 1024;

  Future<Map<Object?, Object?>> manage(
    String runtimeId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    if (_runtimePackIds.contains(runtimeId)) {
      if (action == 'remove' || action == 'verify') {
        final result = await _channel.invokeMapMethod<Object?, Object?>(
          'manageRuntimePack',
          {'runtimeId': runtimeId, 'action': action},
        );
        if (result?['success'] != true) {
          throw LanguageRuntimeException(
            result?['message']?.toString() ?? 'فشلت عملية حزمة المحرك.',
          );
        }
        return result ?? const <Object?, Object?>{};
      }
      if (action == 'install' || action == 'update') {
        return _downloadAndInstallRuntimePack(
          runtimeId,
          action,
          onProgress: onProgress,
        );
      }
      throw LanguageRuntimeException('عملية حزمة المحرك غير مدعومة.');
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

  Future<Map<Object?, Object?>> _downloadAndInstallRuntimePack(
    String runtimeId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    final support = await getApplicationSupportDirectory();
    final downloads = Directory('${support.path}/bisho-language-runtimes-downloads');
    await downloads.create(recursive: true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 2;
    _activeClient = client;
    _cancelRequested = false;
    File? partial;
    File? archive;
    try {
      onProgress?.call('جلب فهرس حزم المحركات...', 0, 0);
      final catalogText = await _getText(client, _runtimeCatalogUrl);
      final decodedCatalog = jsonDecode(catalogText);
      if (decodedCatalog is! Map<String, dynamic>) {
        throw const FormatException('فهرس حزم المحركات ليس JSON صالحاً.');
      }
      final catalog = decodedCatalog;
      final catalogPlatform = catalog['platform'];
      final runtimeCatalog = catalog['runtimes'];
      if (catalog['schema_version'] != 1 ||
          catalogPlatform is! Map<String, dynamic> ||
          catalogPlatform['os'] != 'android-linux' ||
          catalogPlatform['architecture'] != 'aarch64' ||
          catalog['libc'] != 'musl' ||
          runtimeCatalog is! Map<String, dynamic>) {
        throw const FormatException('فهرس حزم المحركات غير صالح أو غير متوافق.');
      }
      final releaseTag = catalog['release_tag']?.toString() ?? '';
      if (releaseTag.isEmpty || !RegExp(r'^runtime-packs-alpine-3\.23-[a-f0-9]{40}$').hasMatch(releaseTag)) {
        throw const FormatException('وسم إصدار حزم المحركات غير صالح.');
      }
      final runtime = runtimeCatalog[runtimeId];
      if (runtime is! Map<String, dynamic> || runtime['manifest_url'] is! String) {
        throw StateError('لا توجد حزمة منشورة للمحرك $runtimeId.');
      }
      final manifestUrl = Uri.parse(runtime['manifest_url'] as String);
      if (manifestUrl.scheme != 'https' ||
          manifestUrl.host != 'github.com' ||
          !manifestUrl.path.contains('/releases/download/$releaseTag/')) {
        throw const FormatException('رابط Manifest غير موثوق.');
      }
      onProgress?.call('جلب تعريف محرك $runtimeId...', 0, 0);
      final manifestText = await _getText(client, manifestUrl.toString());
      final decoded = jsonDecode(manifestText);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('تعريف المحرك ليس JSON صالحاً.');
      }
      final manifest = decoded;
      final version = manifest['version']?.toString() ?? '';
      final expectedPrefix = '/opt/bisho/runtimes/$runtimeId/$version';
      final platform = manifest['platform'];
      final install = manifest['install'];
      final execution = manifest['execution'];
      final smoke = manifest['smoke_test'];
      final archiveMeta = manifest['archive'];
      if (manifest['schema_version'] != 1 ||
          manifest['runtime_id'] != runtimeId ||
          version.isEmpty ||
          platform is! Map<String, dynamic> ||
          platform['os'] != 'android-linux' ||
          platform['architecture'] != 'aarch64' ||
          manifest['libc'] != 'musl' ||
          manifest['abi'] != 'alpine-musl-aarch64' ||
          install is! Map<String, dynamic> ||
          install['prefix'] != expectedPrefix ||
          install['strip_components'] != 0 ||
          execution is! Map<String, dynamic> ||
          execution['command'] is! String ||
          !(execution['command'] as String).startsWith('$expectedPrefix/') ||
          smoke is! Map<String, dynamic> ||
          smoke['command'] is! String ||
          !(smoke['command'] as String).startsWith('$expectedPrefix/') ||
          archiveMeta is! Map<String, dynamic> ||
          archiveMeta['format'] != 'tar.gz') {
        throw const FormatException('Manifest المحرك لا يطابق عقد Bisho Runtime Pack.');
      }
      if (runtime['version']?.toString() != version ||
          runtime['archive_sha256']?.toString() != archiveMeta['sha256']?.toString()) {
        throw const FormatException('فهرس المحركات لا يطابق بصمة Manifest.');
      }
      final archiveUrl = Uri.parse(archiveMeta['url']?.toString() ?? '');
      if (archiveUrl.scheme != 'https' ||
          archiveUrl.host != 'github.com' ||
          !archiveUrl.path.contains('/releases/download/$releaseTag/')) {
        throw const FormatException('رابط الأرشيف لا ينتمي إلى إصدار الحزمة المعتمد.');
      }
      final sizeValue = archiveMeta['size_bytes'];
      if (sizeValue is! num) throw const FormatException('حجم الأرشيف غير صالح.');
      final total = sizeValue.toInt();
      final expectedSha = archiveMeta['sha256']?.toString() ?? '';
      if (total <= 0 || total > _maxRuntimePackBytes ||
          !RegExp(r'^[a-f0-9]{64}

  /// Python's proven native execution path is the canonical path for every
  /// language. Runtime-specific differences are limited to command and suffix.
  Future<Map<Object?, Object?>> executePython(String source) =>
      executeLanguage(source: source, runtimeId: 'python', fileName: 'main.py');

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
      'python', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash', 'dotnet', 'kotlin',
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
).hasMatch(expectedSha)) {
        throw const FormatException('حجم الأرشيف أو SHA-256 غير صالح.');
      }

      final fileName = archiveUrl.pathSegments.last;
      if (fileName.isEmpty || fileName.contains('/') || fileName.contains('..')) {
        throw const FormatException('اسم ملف حزمة المحرك غير آمن.');
      }
      final archiveFile = File('${downloads.path}/$fileName');
      final partialFile = File('${downloads.path}/$fileName.part');
      archive = archiveFile;
      partial = partialFile;
      if (await archiveFile.exists()) await archiveFile.delete();
      if (await partialFile.exists()) await partialFile.delete();

      onProgress?.call('تنزيل حزمة $runtimeId...', 0, total);
      final request = await client.getUrl(archiveUrl);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/gzip, application/octet-stream',
      );
      final response = await request.close().timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw TimeoutException('انتهت مهلة تنزيل حزمة المحرك.'),
      );
      if (response.statusCode != HttpStatus.ok || response.contentLength != total) {
        throw HttpException(
          'استجابة حزمة المحرك غير مطابقة للحجم المعلن (HTTP ${response.statusCode}).',
          uri: archiveUrl,
        );
      }
      final sink = partialFile.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 90),
          onTimeout: (sink) => sink.addError(
            TimeoutException('توقف تدفق بيانات حزمة المحرك.'),
          ),
        )) {
          _throwIfCancelled();
          received += chunk.length;
          if (received > total || received > _maxRuntimePackBytes) {
            throw StateError('تجاوز تنزيل حزمة المحرك الحجم المعلن.');
          }
          sink.add(chunk);
          onProgress?.call('تنزيل حزمة $runtimeId...', received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      _throwIfCancelled();
      if (received != total || !await partialFile.exists() ||
          await partialFile.length() != total) {
        throw StateError('حجم حزمة المحرك غير مكتمل.');
      }
      onProgress?.call('التحقق من SHA-256 لحزمة $runtimeId...', received, total);
      final actualSha = (await sha256.bind(partialFile.openRead()).first).toString();
      if (actualSha != expectedSha) {
        throw const FormatException('فشلت مطابقة SHA-256 لحزمة المحرك؛ تم رفض الملف.');
      }
      _throwIfCancelled();
      await partialFile.rename(archiveFile.path);
      onProgress?.call('فك وتفعيل حزمة $runtimeId بأمان...', total, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageRuntimePack',
        {
          'runtimeId': runtimeId,
          'action': action,
          'archivePath': archiveFile.path,
          'manifestJson': jsonEncode(manifest),
        },
      );
      if (result?['success'] != true) {
        throw LanguageRuntimeException(
          result?['message']?.toString() ?? 'فشل تثبيت حزمة المحرك.',
        );
      }
      return result ?? const <Object?, Object?>{};
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      final partialFile = partial;
      final archiveFile = archive;
      if (partialFile != null && await partialFile.exists()) await partialFile.delete();
      if (archiveFile != null && await archiveFile.exists()) await archiveFile.delete();
    }
  }

  /// Python's proven native execution path is the canonical path for every
  /// language. Runtime-specific differences are limited to command and suffix.
  Future<Map<Object?, Object?>> executePython(String source) =>
      executeLanguage(source: source, runtimeId: 'python', fileName: 'main.py');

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
      'python', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash',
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
).hasMatch(releaseTag)) {
        throw const FormatException('وسم إصدار حزم المحركات غير صالح.');
      }
      final runtime = (catalog['runtimes'] as Map)[runtimeId];
      if (runtime is! Map || runtime['manifest_url'] is! String) {
        throw StateError('لا توجد حزمة منشورة للمحرك $runtimeId.');
      }
      final manifestUrl = Uri.parse(runtime['manifest_url'] as String);
      if (manifestUrl.scheme != 'https' ||
          manifestUrl.host != 'github.com' ||
          !manifestUrl.path.contains('/releases/download/')) {
        throw const FormatException('رابط Manifest غير موثوق.');
      }
      onProgress?.call('جلب تعريف محرك $runtimeId...', 0, 0);
      final manifestText = await _getText(client, manifestUrl.toString());
      final decoded = jsonDecode(manifestText);
      if (decoded is! Map) throw const FormatException('تعريف المحرك ليس JSON صالحاً.');
      final manifest = Map<String, dynamic>.from(decoded);
      final version = manifest['version']?.toString() ?? '';
      final expectedPrefix = '/opt/bisho/runtimes/$runtimeId/$version';
      final platform = manifest['platform'];
      final install = manifest['install'];
      final execution = manifest['execution'];
      final smoke = manifest['smoke_test'];
      final archiveMeta = manifest['archive'];
      if (manifest['schema_version'] != 1 ||
          manifest['runtime_id'] != runtimeId ||
          version.isEmpty ||
          platform is! Map ||
          platform['os'] != 'android-linux' ||
          platform['architecture'] != 'aarch64' ||
          manifest['libc'] != 'musl' ||
          manifest['abi'] != 'alpine-musl-aarch64' ||
          install is! Map ||
          install['prefix'] != expectedPrefix ||
          install['strip_components'] != 0 ||
          execution is! Map ||
          execution['command'] is! String ||
          !(execution['command'] as String).startsWith('$expectedPrefix/') ||
          smoke is! Map ||
          smoke['command'] is! String ||
          !(smoke['command'] as String).startsWith('$expectedPrefix/') ||
          archiveMeta is! Map ||
          archiveMeta['format'] != 'tar.gz') {
        throw const FormatException('Manifest المحرك لا يطابق عقد Bisho Runtime Pack.');
      }
      if (runtime['version']?.toString() != version ||
          runtime['archive_sha256']?.toString() != archiveMeta['sha256']?.toString()) {
        throw const FormatException('فهرس المحركات لا يطابق بصمة Manifest.');
      }
      final archiveUrl = Uri.parse(archiveMeta['url']?.toString() ?? '');
      final releaseTag = catalog['release_tag']?.toString() ?? '';
      if (archiveUrl.scheme != 'https' ||
          archiveUrl.host != 'github.com' ||
          !archiveUrl.path.contains('/releases/download/$releaseTag/')) {
        throw const FormatException('رابط الأرشيف لا ينتمي إلى إصدار الحزمة المعتمد.');
      }
      final sizeValue = archiveMeta['size_bytes'];
      if (sizeValue is! num) throw const FormatException('حجم الأرشيف غير صالح.');
      final total = sizeValue.toInt();
      final expectedSha = archiveMeta['sha256']?.toString() ?? '';
      if (total <= 0 || total > _maxRuntimePackBytes ||
          !RegExp(r'^[a-f0-9]{64}

  /// Python's proven native execution path is the canonical path for every
  /// language. Runtime-specific differences are limited to command and suffix.
  Future<Map<Object?, Object?>> executePython(String source) =>
      executeLanguage(source: source, runtimeId: 'python', fileName: 'main.py');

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
      'python', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash', 'dotnet', 'kotlin',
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
).hasMatch(expectedSha)) {
        throw const FormatException('حجم الأرشيف أو SHA-256 غير صالح.');
      }

      final fileName = archiveUrl.pathSegments.last;
      if (fileName.isEmpty || fileName.contains('/') || fileName.contains('..')) {
        throw const FormatException('اسم ملف حزمة المحرك غير آمن.');
      }
      final archiveFile = File('${downloads.path}/$fileName');
      final partialFile = File('${downloads.path}/$fileName.part');
      archive = archiveFile;
      partial = partialFile;
      if (await archiveFile.exists()) await archiveFile.delete();
      if (await partialFile.exists()) await partialFile.delete();

      onProgress?.call('تنزيل حزمة $runtimeId...', 0, total);
      final request = await client.getUrl(archiveUrl);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/gzip, application/octet-stream',
      );
      final response = await request.close().timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw TimeoutException('انتهت مهلة تنزيل حزمة المحرك.'),
      );
      if (response.statusCode != HttpStatus.ok || response.contentLength != total) {
        throw HttpException(
          'استجابة حزمة المحرك غير مطابقة للحجم المعلن (HTTP ${response.statusCode}).',
          uri: archiveUrl,
        );
      }
      final sink = partialFile.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 90),
          onTimeout: (sink) => sink.addError(
            TimeoutException('توقف تدفق بيانات حزمة المحرك.'),
          ),
        )) {
          _throwIfCancelled();
          received += chunk.length;
          if (received > total || received > _maxRuntimePackBytes) {
            throw StateError('تجاوز تنزيل حزمة المحرك الحجم المعلن.');
          }
          sink.add(chunk);
          onProgress?.call('تنزيل حزمة $runtimeId...', received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      _throwIfCancelled();
      if (received != total || !await partialFile.exists() ||
          await partialFile.length() != total) {
        throw StateError('حجم حزمة المحرك غير مكتمل.');
      }
      onProgress?.call('التحقق من SHA-256 لحزمة $runtimeId...', received, total);
      final actualSha = (await sha256.bind(partialFile.openRead()).first).toString();
      if (actualSha != expectedSha) {
        throw const FormatException('فشلت مطابقة SHA-256 لحزمة المحرك؛ تم رفض الملف.');
      }
      _throwIfCancelled();
      await partialFile.rename(archiveFile.path);
      onProgress?.call('فك وتفعيل حزمة $runtimeId بأمان...', total, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageRuntimePack',
        {
          'runtimeId': runtimeId,
          'action': action,
          'archivePath': archiveFile.path,
          'manifestJson': jsonEncode(manifest),
        },
      );
      if (result?['success'] != true) {
        throw LanguageRuntimeException(
          result?['message']?.toString() ?? 'فشل تثبيت حزمة المحرك.',
        );
      }
      return result ?? const <Object?, Object?>{};
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      final partialFile = partial;
      final archiveFile = archive;
      if (partialFile != null && await partialFile.exists()) await partialFile.delete();
      if (archiveFile != null && await archiveFile.exists()) await archiveFile.delete();
    }
  }

  /// Python's proven native execution path is the canonical path for every
  /// language. Runtime-specific differences are limited to command and suffix.
  Future<Map<Object?, Object?>> executePython(String source) =>
      executeLanguage(source: source, runtimeId: 'python', fileName: 'main.py');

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
      'python', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang', 'lua', 'perl', 'bash',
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
