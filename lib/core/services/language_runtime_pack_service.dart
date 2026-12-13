import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'runtime_pack_storage_budget.dart';

/// Downloads and installs prebuilt, isolated ARM64 language runtime packs.
class LanguageRuntimePackService {
  static const supportedRuntimeIds = <String>{
    'python',
    'dart',
    'node',
    'java',
    'php',
    'ruby',
    'go',
    'rust',
    'clang',
    'lua',
    'perl',
    'bash',
    'dotnet',
    'kotlin',
    'sql',
    'r',
    'typescript',
    'powershell',
    'elixir',
    'haskell',
  };

  static const _catalogUrl =
      'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-latest/runtime-catalog.json';
  static const _maxArchiveBytes = 2 * 1024 * 1024 * 1024;

  static const _channel = MethodChannel('com.bisho.ide/language_runtimes');

  HttpClient? _activeClient;
  bool _cancelRequested = false;
  bool _operationActive = false;

  Future<Map<Object?, Object?>> manage(
    String runtimeId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    if (!supportedRuntimeIds.contains(runtimeId)) {
      throw ArgumentError.value(runtimeId, 'runtimeId', 'Unsupported runtime pack');
    }

    if (action == 'verify' || action == 'remove') {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageRuntimePack',
        {'runtimeId': runtimeId, 'action': action},
      );
      if (result?['success'] != true) {
        throw StateError(
          result?['message']?.toString() ?? 'فشلت عملية حزمة المحرك.',
        );
      }
      return result ?? const <Object?, Object?>{};
    }

    if (action != 'install' && action != 'update') {
      throw ArgumentError.value(action, 'action', 'Unsupported runtime pack action');
    }

    return _downloadAndInstall(
      runtimeId,
      action,
      onProgress: onProgress,
    );
  }

  Future<Map<Object?, Object?>> _downloadAndInstall(
    String runtimeId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    if (_operationActive) {
      throw StateError('هناك عملية تنزيل أو تثبيت حزمة لغة أخرى قيد التنفيذ.');
    }
    _operationActive = true;
    try {
      return await _performDownloadAndInstall(
        runtimeId,
        action,
        onProgress: onProgress,
      );
    } finally {
      _operationActive = false;
    }
  }

  Future<Map<Object?, Object?>> _performDownloadAndInstall(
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
    File? partialFile;
    File? archiveFile;

    try {
      onProgress?.call('جلب فهرس حزم المحركات...', 0, 0);
      final decodedCatalog = jsonDecode(await _getText(client, _catalogUrl));
      if (decodedCatalog is! Map<String, dynamic>) {
        throw const FormatException('فهرس حزم المحركات ليس JSON صالحاً.');
      }
      final catalog = decodedCatalog;
      final platform = catalog['platform'];
      final runtimes = catalog['runtimes'];
      if (catalog['schema_version'] != 1 ||
          platform is! Map<String, dynamic> ||
          platform['os'] != 'android-linux' ||
          platform['architecture'] != 'aarch64' ||
          catalog['libc'] != 'musl' ||
          runtimes is! Map<String, dynamic>) {
        throw const FormatException('فهرس حزم المحركات غير صالح أو غير متوافق.');
      }

      final catalogReleaseTag = catalog['release_tag']?.toString() ?? '';
      final runtime = runtimes[runtimeId];
      if (runtime is! Map<String, dynamic> ||
          runtime['manifest_url'] is! String) {
        throw StateError('لا توجد حزمة منشورة للمحرك $runtimeId.');
      }
      // Incremental publishing gives each runtime an immutable release tag.
      // Older catalogs remain compatible through the catalog-level fallback.
      final releaseTag =
          runtime['release_tag']?.toString() ?? catalogReleaseTag;
      if (!RegExp(r'^runtime-packs-alpine-3\.23-[a-f0-9]{40}$')
          .hasMatch(releaseTag)) {
        throw const FormatException('وسم إصدار حزم المحركات غير صالح.');
      }

      final manifestUrl = Uri.parse(runtime['manifest_url'] as String);
      if (manifestUrl.scheme != 'https' ||
          manifestUrl.host != 'github.com' ||
          !manifestUrl.path.contains('/releases/download/$releaseTag/')) {
        throw const FormatException('رابط تعريف المحرك غير موثوق.');
      }

      onProgress?.call('جلب تعريف محرك $runtimeId...', 0, 0);
      final decodedManifest =
          jsonDecode(await _getText(client, manifestUrl.toString()));
      if (decodedManifest is! Map<String, dynamic>) {
        throw const FormatException('تعريف المحرك ليس JSON صالحاً.');
      }
      final manifest = decodedManifest;
      final version = manifest['version']?.toString() ?? '';
      final prefix = '/opt/bisho/runtimes/$runtimeId/$version';
      final manifestPlatform = manifest['platform'];
      final install = manifest['install'];
      final execution = manifest['execution'];
      final smoke = manifest['smoke_test'];
      final archiveMeta = manifest['archive'];

      if (manifest['schema_version'] != 1 ||
          manifest['runtime_id'] != runtimeId ||
          version.isEmpty ||
          manifestPlatform is! Map<String, dynamic> ||
          manifestPlatform['os'] != 'android-linux' ||
          manifestPlatform['architecture'] != 'aarch64' ||
          manifest['libc'] != 'musl' ||
          manifest['abi'] != 'alpine-musl-aarch64' ||
          install is! Map<String, dynamic> ||
          install['prefix'] != prefix ||
          install['strip_components'] != 0 ||
          execution is! Map<String, dynamic> ||
          execution['command'] is! String ||
          !(execution['command'] as String).startsWith('$prefix/') ||
          smoke is! Map<String, dynamic> ||
          smoke['command'] is! String ||
          !(smoke['command'] as String).startsWith('$prefix/') ||
          archiveMeta is! Map<String, dynamic> ||
          archiveMeta['format'] != 'tar.gz') {
        throw const FormatException(
          'Manifest المحرك لا يطابق عقد Bisho Runtime Pack.',
        );
      }

      final expectedSha = archiveMeta['sha256']?.toString() ?? '';
      if (runtime['version']?.toString() != version ||
          runtime['archive_sha256']?.toString() != expectedSha) {
        throw const FormatException('فهرس المحركات لا يطابق بصمة Manifest.');
      }

      final archiveUrl = Uri.parse(archiveMeta['url']?.toString() ?? '');
      if (archiveUrl.scheme != 'https' ||
          archiveUrl.host != 'github.com' ||
          !archiveUrl.path.contains('/releases/download/$releaseTag/')) {
        throw const FormatException(
          'رابط الأرشيف لا ينتمي إلى إصدار الحزمة المعتمد.',
        );
      }

      final sizeValue = archiveMeta['size_bytes'];
      if (sizeValue is! int) {
        throw const FormatException('حجم الأرشيف غير صالح.');
      }
      final total = sizeValue;
      if (total <= 0 ||
          total > _maxArchiveBytes ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha)) {
        throw const FormatException('حجم الأرشيف أو SHA-256 غير صالح.');
      }

      final declaredExpanded = archiveMeta['expanded_size_bytes'];
      if (declaredExpanded != null &&
          (declaredExpanded is! int ||
              declaredExpanded <= 0 ||
              declaredExpanded > 3 * 1024 * 1024 * 1024)) {
        throw const FormatException('الحجم المفكوك المعلن في Manifest غير صالح.');
      }
      final requiredBytes = RuntimePackStorageBudget.requiredBytes(
        downloadBytes: total,
        expandedBytes: declaredExpanded as int?,
      );
      final storage = await _channel.invokeMapMethod<Object?, Object?>(
        'runtimePackStorage',
      );
      final availableValue = storage?['availableBytes'];
      final inodeValue = storage?['availableInodes'];
      if (availableValue is! num || inodeValue is! num) {
        throw StateError('تعذر قراءة المساحة الداخلية المتاحة قبل تنزيل الحزمة.');
      }
      final availableBytes = availableValue.toInt();
      final availableInodes = inodeValue.toInt();
      if (availableBytes < requiredBytes) {
        throw StateError(
          'المساحة غير كافية لتثبيت $runtimeId. '
          'التنزيل: ${RuntimePackStorageBudget.formatBytes(total)}؛ '
          'المساحة المطلوبة مع فك الضغط والاحتياطي: '
          '${RuntimePackStorageBudget.formatBytes(requiredBytes)}؛ '
          'المتاح: ${RuntimePackStorageBudget.formatBytes(availableBytes)}. '
          'حرّر مساحة داخلية ثم أعد المحاولة.',
        );
      }
      if (availableInodes < RuntimePackStorageBudget.minimumAvailableInodes) {
        throw StateError(
          'عدد موارد الملفات المتاحة منخفض جداً لتثبيت $runtimeId '
          '($availableInodes متاح؛ المطلوب احتياطياً '
          '${RuntimePackStorageBudget.minimumAvailableInodes}).',
        );
      }
      onProgress?.call(
        'المساحة كافية: التنزيل ${RuntimePackStorageBudget.formatBytes(total)}، '
        'المطلوب إجمالاً ${RuntimePackStorageBudget.formatBytes(requiredBytes)}، '
        'المتاح ${RuntimePackStorageBudget.formatBytes(availableBytes)}.',
        0,
        total,
      );

      final fileName = archiveUrl.pathSegments.last;
      if (fileName.isEmpty ||
          fileName.contains('/') ||
          fileName.contains('..')) {
        throw const FormatException('اسم ملف حزمة المحرك غير آمن.');
      }

      final archive = File('${downloads.path}/$fileName');
      final partial = File('${downloads.path}/$fileName.part');
      archiveFile = archive;
      partialFile = partial;
      if (await archive.exists()) await archive.delete();
      if (await partial.exists()) await partial.delete();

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
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength != total) {
        throw HttpException(
          'استجابة حزمة المحرك لا تطابق الحجم المعلن (HTTP ${response.statusCode}).',
          uri: archiveUrl,
        );
      }

      final sink = partial.openWrite();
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
          if (received > total || received > _maxArchiveBytes) {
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
      if (received != total ||
          !await partial.exists() ||
          await partial.length() != total) {
        throw StateError('حجم حزمة المحرك غير مكتمل.');
      }

      onProgress?.call('التحقق من SHA-256 لحزمة $runtimeId...', received, total);
      final actualSha =
          (await sha256.bind(partial.openRead()).first).toString();
      if (actualSha != expectedSha) {
        throw const FormatException(
          'فشلت مطابقة SHA-256 لحزمة المحرك؛ تم رفض الملف.',
        );
      }

      _throwIfCancelled();
      await partial.rename(archive.path);
      onProgress?.call('فك وتفعيل حزمة $runtimeId بأمان...', total, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageRuntimePack',
        {
          'runtimeId': runtimeId,
          'action': action,
          'archivePath': archive.path,
          'manifestJson': jsonEncode(manifest),
        },
      );
      if (result?['success'] != true) {
        throw StateError(
          result?['message']?.toString() ?? 'فشل تثبيت حزمة المحرك.',
        );
      }
      return result ?? const <Object?, Object?>{};
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      final partial = partialFile;
      final archive = archiveFile;
      if (partial != null && await partial.exists()) await partial.delete();
      if (archive != null && await archive.exists()) await archive.delete();
    }
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    _activeClient?.close(force: true);
  }

  void _throwIfCancelled() {
    if (_cancelRequested) {
      throw const HttpException('ألغى المستخدم تنزيل حزمة المحرك.');
    }
  }

  Future<String> _getText(HttpClient client, String url) async {
    final request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.maxRedirects = 5;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(
      const Duration(minutes: 2),
      onTimeout: () => throw TimeoutException('انتهت مهلة جلب تعريف المحرك.'),
    );
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'تعذر جلب تعريف المحرك: HTTP ${response.statusCode}',
        uri: request.uri,
      );
    }
    if (response.contentLength > 32 * 1024) {
      throw const FormatException('تعريف المحرك أكبر من الحد المسموح.');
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

      final declaredExpanded = archiveMeta['expanded_size_bytes'];
      if (declaredExpanded != null &&
          (declaredExpanded is! int ||
              declaredExpanded <= 0 ||
              declaredExpanded > 3 * 1024 * 1024 * 1024)) {
        throw const FormatException('الحجم المفكوك المعلن في Manifest غير صالح.');
      }
      final requiredBytes = RuntimePackStorageBudget.requiredBytes(
        downloadBytes: total,
        expandedBytes: declaredExpanded as int?,
      );
      final storage = await _channel.invokeMapMethod<Object?, Object?>(
        'runtimePackStorage',
      );
      final availableValue = storage?['availableBytes'];
      final inodeValue = storage?['availableInodes'];
      if (availableValue is! num || inodeValue is! num) {
        throw StateError('تعذر قراءة المساحة الداخلية المتاحة قبل تنزيل الحزمة.');
      }
      final availableBytes = availableValue.toInt();
      final availableInodes = inodeValue.toInt();
      if (availableBytes < requiredBytes) {
        throw StateError(
          'المساحة غير كافية لتثبيت $runtimeId. '
          'التنزيل: ${RuntimePackStorageBudget.formatBytes(total)}؛ '
          'المساحة المطلوبة مع فك الضغط والاحتياطي: '
          '${RuntimePackStorageBudget.formatBytes(requiredBytes)}؛ '
          'المتاح: ${RuntimePackStorageBudget.formatBytes(availableBytes)}. '
          'حرّر مساحة داخلية ثم أعد المحاولة.',
        );
      }
      if (availableInodes < RuntimePackStorageBudget.minimumAvailableInodes) {
        throw StateError(
          'عدد موارد الملفات المتاحة منخفض جداً لتثبيت $runtimeId '
          '($availableInodes متاح؛ المطلوب احتياطياً '
          '${RuntimePackStorageBudget.minimumAvailableInodes}).',
        );
      }
      onProgress?.call(
        'المساحة كافية: التنزيل ${RuntimePackStorageBudget.formatBytes(total)}، '
        'المطلوب إجمالاً ${RuntimePackStorageBudget.formatBytes(requiredBytes)}، '
        'المتاح ${RuntimePackStorageBudget.formatBytes(availableBytes)}.',
        0,
        total,
      );

      final fileName = archiveUrl.pathSegments.last;
      if (fileName.isEmpty ||
          fileName.contains('/') ||
          fileName.contains('..')) {
        throw const FormatException('اسم ملف حزمة المحرك غير آمن.');
      }

      final archive = File('${downloads.path}/$fileName');
      final partial = File('${downloads.path}/$fileName.part');
      archiveFile = archive;
      partialFile = partial;
      if (await archive.exists()) await archive.delete();
      if (await partial.exists()) await partial.delete();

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
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength != total) {
        throw HttpException(
          'استجابة حزمة المحرك لا تطابق الحجم المعلن (HTTP ${response.statusCode}).',
          uri: archiveUrl,
        );
      }

      final sink = partial.openWrite();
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
          if (received > total || received > _maxArchiveBytes) {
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
      if (received != total ||
          !await partial.exists() ||
          await partial.length() != total) {
        throw StateError('حجم حزمة المحرك غير مكتمل.');
      }

      onProgress?.call('التحقق من SHA-256 لحزمة $runtimeId...', received, total);
      final actualSha =
          (await sha256.bind(partial.openRead()).first).toString();
      if (actualSha != expectedSha) {
        throw const FormatException(
          'فشلت مطابقة SHA-256 لحزمة المحرك؛ تم رفض الملف.',
        );
      }

      _throwIfCancelled();
      await partial.rename(archive.path);
      onProgress?.call('فك وتفعيل حزمة $runtimeId بأمان...', total, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageRuntimePack',
        {
          'runtimeId': runtimeId,
          'action': action,
          'archivePath': archive.path,
          'manifestJson': jsonEncode(manifest),
        },
      );
      if (result?['success'] != true) {
        throw StateError(
          result?['message']?.toString() ?? 'فشل تثبيت حزمة المحرك.',
        );
      }
      return result ?? const <Object?, Object?>{};
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      final partial = partialFile;
      final archive = archiveFile;
      if (partial != null && await partial.exists()) await partial.delete();
      if (archive != null && await archive.exists()) await archive.delete();
    }
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    _activeClient?.close(force: true);
  }

  void _throwIfCancelled() {
    if (_cancelRequested) {
      throw const HttpException('ألغى المستخدم تنزيل حزمة المحرك.');
    }
  }

  Future<String> _getText(HttpClient client, String url) async {
    final request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.maxRedirects = 5;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(
      const Duration(minutes: 2),
      onTimeout: () => throw TimeoutException('انتهت مهلة جلب تعريف المحرك.'),
    );
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'تعذر جلب تعريف المحرك: HTTP ${response.statusCode}',
        uri: request.uri,
      );
    }
    if (response.contentLength > 32 * 1024) {
      throw const FormatException('تعريف المحرك أكبر من الحد المسموح.');
    }
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk))
        .timeout(const Duration(seconds: 30));
    _throwIfCancelled();
    return utf8.decode(bytes);
  }
}
