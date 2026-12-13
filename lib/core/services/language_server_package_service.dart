import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'language_server_package_catalog.dart';
import 'runtime_pack_storage_budget.dart';

/// Downloads optional LSP packages only after an explicit install/update request.
class LanguageServerPackageService {
  static const supportedPackageIds = <String>{
    'pyright',
    'typescript-language-server',
    'gopls',
    'clangd',
    'rust-analyzer',
  };

  static const _catalogUrl =
      'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/language-server-packs-latest/server-catalog.json';
  static const _channel = MethodChannel('com.bisho.ide/language_runtimes');
  static const _maxCatalogBytes = 256 * 1024;
  static const _maxArchiveBytes = 512 * 1024 * 1024;

  HttpClient? _activeClient;
  bool _operationActive = false;
  bool _cancelRequested = false;
  bool _nativeInstallActive = false;

  /// Native extraction/activation is atomic and cannot be cancelled mid-flight.
  bool get canCancel => _activeClient != null && !_nativeInstallActive;

  /// Reads the currently published immutable package catalog without installing anything.
  /// An empty result means no downloadable package release is currently published.
  Future<Set<String>> fetchAvailablePackageIds() async {
    if (_operationActive) {
      throw StateError('هناك عملية إدارة لخادم لغة آخر قيد التنفيذ.');
    }
    _operationActive = true;
    _cancelRequested = false;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 1;
    _activeClient = client;
    try {
      final catalogJson = await _getText(client, _catalogUrl, _maxCatalogBytes);
      final decoded = jsonDecode(catalogJson);
      final catalog = LanguageServerPackageCatalog.tryParse(decoded);
      if (catalog == null) {
        throw const FormatException('فهرس خوادم اللغات غير صالح أو لا يطابق ARM64/Alpine.');
      }
      return Set<String>.unmodifiable(catalog.packages.keys);
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      client.close(force: true);
      _operationActive = false;
    }
  }

  Future<Map<Object?, Object?>> manage(
    String packageId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    if (!supportedPackageIds.contains(packageId)) {
      throw ArgumentError.value(packageId, 'packageId', 'Unsupported language server package');
    }
    if (action != 'install' && action != 'update' && action != 'verify' && action != 'remove') {
      throw ArgumentError.value(action, 'action', 'Unsupported language server package action');
    }
    if (_operationActive) {
      throw StateError('هناك عملية إدارة لخادم لغة آخر قيد التنفيذ.');
    }
    _operationActive = true;
    try {
      if (action == 'verify' || action == 'remove') {
        final result = await _channel.invokeMapMethod<Object?, Object?>(
          'manageLanguageServerPack',
          <String, Object?>{'packageId': packageId, 'action': action},
        );
        if (result?['success'] != true) {
          throw StateError(
            result?['message']?.toString() ??
                (action == 'remove'
                    ? 'تعذرت إزالة حزمة خادم اللغة.'
                    : 'حزمة خادم اللغة غير مثبتة.'),
          );
        }
        return result ?? const <Object?, Object?>{};
      }
      return await _downloadAndInstall(packageId, action, onProgress: onProgress);
    } finally {
      _operationActive = false;
    }
  }

  Future<Map<Object?, Object?>> _downloadAndInstall(
    String packageId,
    String action, {
    void Function(String message, int received, int total)? onProgress,
  }) async {
    _cancelRequested = false;
    _throwIfCancelled();
    final support = await getApplicationSupportDirectory();
    final downloads = Directory('${support.path}/bisho-language-server-downloads');
    await downloads.create(recursive: true);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 2;
    _activeClient = client;
    File? partialFile;
    File? archiveFile;
    try {
      onProgress?.call('التحقق من بيئات اللغة المطلوبة...', 0, 0);
      final catalogJson = await _getText(client, _catalogUrl, _maxCatalogBytes);
      final decoded = jsonDecode(catalogJson);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('فهرس خوادم اللغات ليس JSON صالحاً.');
      }
      final catalog = LanguageServerPackageCatalog.tryParse(decoded);
      if (catalog == null) {
        throw const FormatException('فهرس خوادم اللغات غير موثوق أو لا يطابق ABI الحالي.');
      }
      final packageRaw = decoded['packages'];
      if (packageRaw is! Map<String, dynamic> ||
          packageRaw[packageId] is! Map<String, dynamic>) {
        throw StateError('لا توجد حزمة منشورة لخادم $packageId حتى الآن.');
      }
      final rawManifest = packageRaw[packageId] as Map<String, dynamic>;
      final manifest = catalog.packageFor(packageId);
      if (manifest == null) {
        throw const FormatException('تعذر التحقق من تعريف حزمة خادم اللغة.');
      }

      final dependencyResult = await _channel.invokeMapMethod<Object?, Object?>(
        'checkLanguageServerDependencies',
        <String, Object?>{'packageId': packageId},
      );
      if (dependencyResult?['ready'] != true) {
        final missing = dependencyResult?['missing'];
        throw StateError(
          'لا يمكن تثبيت $packageId قبل تجهيز بيئة اللغة المطلوبة: '
          '${missing is List ? missing.join(', ') : 'تبعيات غير متاحة'}. '
          'لن يتم تنزيل حزمة الخادم قبل تثبيت التبعيات.',
        );
      }

      final total = manifest.archiveSizeBytes;
      if (total <= 0 || total > _maxArchiveBytes) {
        throw const FormatException('حجم حزمة خادم اللغة يتجاوز الحد الآمن.');
      }
      final requiredBytes = RuntimePackStorageBudget.requiredBytes(
        downloadBytes: total,
        expandedBytes: manifest.expandedSizeBytes,
      );
      final storage = await _channel.invokeMapMethod<Object?, Object?>(
        'runtimePackStorage',
      );
      final availableValue = storage?['availableBytes'];
      final inodeValue = storage?['availableInodes'];
      if (availableValue is! num || inodeValue is! num) {
        throw StateError('تعذر قراءة المساحة الداخلية قبل تنزيل خادم اللغة.');
      }
      final availableBytes = availableValue.toInt();
      final availableInodes = inodeValue.toInt();
      if (availableBytes < requiredBytes) {
        throw StateError(
          'المساحة غير كافية لتثبيت $packageId. المطلوب '
          '${RuntimePackStorageBudget.formatBytes(requiredBytes)}، والمتاح '
          '${RuntimePackStorageBudget.formatBytes(availableBytes)}.',
        );
      }
      if (availableInodes < RuntimePackStorageBudget.minimumAvailableInodes) {
        throw StateError('عدد inodes المتاح منخفض جداً لتثبيت خادم اللغة بأمان.');
      }
      onProgress?.call(
        'المساحة كافية: ${RuntimePackStorageBudget.formatBytes(availableBytes)} متاحة.',
        0,
        0,
      );

      final archiveUrl = manifest.archiveUrl;
      final fileName = archiveUrl.pathSegments.isEmpty ? '' : archiveUrl.pathSegments.last;
      if (!RegExp(r'^[A-Za-z0-9._+-]+\.tar\.gz$').hasMatch(fileName)) {
        throw const FormatException('اسم أرشيف خادم اللغة غير آمن.');
      }
      final archive = File('${downloads.path}/$fileName');
      final partial = File('${downloads.path}/$fileName.part');
      archiveFile = archive;
      partialFile = partial;
      if (await archive.exists()) await archive.delete();
      if (await partial.exists()) await partial.delete();

      onProgress?.call('تنزيل حزمة $packageId...', 0, total);
      final request = await client.getUrl(archiveUrl);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/gzip, application/octet-stream',
      );
      final response = await request.close().timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw TimeoutException('انتهت مهلة تنزيل خادم اللغة.'),
      );
      if (response.statusCode != HttpStatus.ok || response.contentLength != total) {
        throw HttpException(
          'استجابة خادم اللغة لا تطابق الحجم المعلن (HTTP ${response.statusCode}).',
          uri: archiveUrl,
        );
      }

      final sink = partial.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 90),
          onTimeout: (sink) => sink.addError(
            TimeoutException('توقف تدفق بيانات خادم اللغة.'),
          ),
        )) {
          _throwIfCancelled();
          received += chunk.length;
          if (received > total || received > _maxArchiveBytes) {
            throw StateError('تجاوز تنزيل خادم اللغة الحجم المعلن.');
          }
          sink.add(chunk);
          onProgress?.call('تنزيل حزمة $packageId...', received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      _throwIfCancelled();
      if (received != total || !await partial.exists() || await partial.length() != total) {
        throw StateError('ملف حزمة خادم اللغة غير مكتمل.');
      }

      onProgress?.call('التحقق من SHA-256 لحزمة $packageId...', received, total);
      final actualSha = (await sha256.bind(partial.openRead()).first).toString();
      if (actualSha != manifest.sha256) {
        throw const FormatException('فشلت مطابقة SHA-256؛ تم رفض حزمة خادم اللغة.');
      }
      _throwIfCancelled();
      // Close the cancellation window before the first asynchronous commit step.
      // From this point the verified archive is handed to the atomic native installer.
      _nativeInstallActive = true;
      await partial.rename(archive.path);
      onProgress?.call('تثبيت حزمة $packageId داخل محرك Linux الحالي...', total, total);
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'manageLanguageServerPack',
        <String, Object?>{
          'packageId': packageId,
          'action': action,
          'archivePath': archive.path,
          'manifestJson': jsonEncode(rawManifest),
        },
      );
      if (result?['success'] != true) {
        throw StateError(result?['message']?.toString() ?? 'فشل تثبيت خادم اللغة.');
      }
      return result ?? const <Object?, Object?>{};
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      _nativeInstallActive = false;
      client.close(force: true);
      if (partialFile != null && await partialFile.exists()) {
        await partialFile.delete();
      }
      if (archiveFile != null && await archiveFile.exists()) {
        await archiveFile.delete();
      }
    }
  }

  Future<void> cancel() async {
    if (!canCancel) return;
    _cancelRequested = true;
    _activeClient?.close(force: true);
  }

  void _throwIfCancelled() {
    if (_cancelRequested) {
      throw const HttpException('ألغى المستخدم تنزيل حزمة خادم اللغة.');
    }
  }

  Future<String> _getText(
    HttpClient client,
    String url,
    int maximumBytes,
  ) async {
    final request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.maxRedirects = 5;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(
      const Duration(minutes: 2),
      onTimeout: () => throw TimeoutException('انتهت مهلة جلب فهرس خوادم اللغات.'),
    );
    if (response.statusCode != HttpStatus.ok ||
        (response.contentLength > maximumBytes)) {
      throw HttpException(
        'تعذر جلب فهرس خوادم اللغات: HTTP ${response.statusCode}',
        uri: request.uri,
      );
    }
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) {
          if (buffer.length + chunk.length > maximumBytes) {
            throw const FormatException('فهرس خوادم اللغات أكبر من الحد المسموح.');
          }
          return buffer..addAll(chunk);
        })
        .timeout(const Duration(seconds: 30));
    _throwIfCancelled();
    return utf8.decode(bytes);
  }
}
