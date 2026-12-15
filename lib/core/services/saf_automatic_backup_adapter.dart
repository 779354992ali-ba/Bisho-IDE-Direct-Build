import 'dart:convert';
import 'dart:typed_data';

import 'automatic_backup_coordinator.dart';
import 'project_backup_repository.dart';
import 'project_backup_service.dart';
import 'saf_file_service.dart';

typedef AvailableStorageBytes = Future<int> Function();

/// SAF-backed adapter for automatic snapshots. It excludes its own repository,
/// verifies each immutable manifest before publishing it in the catalog, and
/// deletes only expired files inside .bisho-backups.
class SafAutomaticBackupAdapter implements AutomaticBackupAdapter {
  SafAutomaticBackupAdapter({
    required this.saf,
    required this.projectUri,
    required this.projectName,
    required this.availableStorageBytes,
  });

  final SafFileService saf;
  final String projectUri;
  final String projectName;
  final AvailableStorageBytes availableStorageBytes;

  Uint8List? _pendingManifest;
  int _pendingFileCount = 0;
  int _pendingDirectoryCount = 0;
  int _pendingTotalBytes = 0;
  List<ProjectBackupSnapshot> _expiredAfterWrite = const [];

  @override
  Future<int> get availableBytes => availableStorageBytes();

  @override
  Future<DateTime?> get lastBackupAt async {
    final catalog = await _readCatalog();
    return catalog.isEmpty ? null : catalog.first.createdAt;
  }

  @override
  Future<bool> get projectChanged async {
    final latest = await _readCatalog();
    await _prepareManifest();
    if (latest.isEmpty) return true;
    return !const ProjectBackupRepository().verifyManifest(latest.first, _pendingManifest!);
  }

  @override
  Future<void> createVerifiedSnapshot() async {
    if (_pendingManifest == null) await _prepareManifest();
    final bytes = _pendingManifest!;
    final repositoryUri = await _ensureRepository();
    final repository = const ProjectBackupRepository();
    final previous = await _readCatalog();
    final id = 'auto_' + DateTime.now().microsecondsSinceEpoch.toString();
    final snapshot = repository.createSnapshot(
      id: id, projectName: projectName, createdAt: DateTime.now(),
      fileCount: _pendingFileCount, directoryCount: _pendingDirectoryCount,
      totalBytes: _pendingTotalBytes, manifestBytes: bytes,
    );
    await saf.saveFile(
      parentUri: repositoryUri, fileName: snapshot.fileName,
      mimeType: 'application/json', bytes: bytes, overwrite: false,
    );
    try {
      final saved = await saf.findChild(parentUri: repositoryUri, name: snapshot.fileName);
      if (saved == null || saved.isDir) throw StateError('لم يُعثر على ملف النسخة بعد حفظه.');
      final persistedBytes = await saf.readFile(saved.uri);
      if (!repository.verifyManifest(snapshot, persistedBytes)) {
        throw StateError('فشل التحقق من سلامة النسخة المحفوظة.');
      }
      final ordered = <ProjectBackupSnapshot>[snapshot, ...previous]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final retained = ordered.take(ProjectBackupRepository.maxSnapshots).toList();
      _expiredAfterWrite = ordered.skip(ProjectBackupRepository.maxSnapshots).toList();
      await _writeCatalog(repositoryUri, retained);
    } catch (_) {
      final orphan = await saf.findChild(parentUri: repositoryUri, name: snapshot.fileName);
      if (orphan != null && !orphan.isDir) {
        try { await saf.deleteItem(orphan.uri); } catch (_) {}
      }
      rethrow;
    } finally {
      _pendingManifest = null;
    }
  }

  @override
  Future<void> pruneOldSnapshots(int retentionCount) async {
    if (retentionCount < 1) throw ArgumentError.value(retentionCount);
    final repositoryUri = await _ensureRepository();
    final current = await _readCatalog();
    final keepCount = retentionCount.clamp(1, ProjectBackupRepository.maxSnapshots).toInt();
    final retained = current.take(keepCount).toList();
    final expired = <ProjectBackupSnapshot>[
      ..._expiredAfterWrite,
      ...current.skip(keepCount),
    ];
    await _writeCatalog(repositoryUri, retained);
    _expiredAfterWrite = const [];
    final deleted = <String>{};
    for (final item in expired) {
      if (!deleted.add(item.fileName)) continue;
      final file = await saf.findChild(parentUri: repositoryUri, name: item.fileName);
      if (file != null && !file.isDir) await saf.deleteItem(file.uri);
    }
  }

  Future<void> _prepareManifest() async {
    final root = await saf.getItem(projectUri);
    if (root == null || !root.isDir) throw StateError('مجلد المشروع غير متاح للنسخ التلقائي.');
    final files = <String, List<int>>{};
    final directories = <String>[];
    var totalBytes = 0;
    final visited = <String>{};

    Future<void> walk(String uri, String relative, int depth) async {
      if (depth > 32) throw const FormatException('عمق المجلدات يتجاوز حد النسخ التلقائي.');
      if (!visited.add(uri)) throw const FormatException('تم اكتشاف URI مكرر أثناء النسخ التلقائي.');
      final children = await saf.listDirectory(uri);
      for (final child in children) {
        final name = child.name;
        if (relative.isEmpty && child.isDir && name == ProjectBackupRepository.directoryName) continue;
        if (name.trim().isEmpty || name == '.' || name == '..' ||
            name.contains('/') || name.contains(r'\')) {
          throw FormatException('اسم عنصر غير صالح أثناء النسخ: $name');
        }
        final path = relative.isEmpty ? name : relative + '/' + name;
        if (child.isDir) {
          directories.add(path);
          await walk(child.uri, path, depth + 1);
        } else {
          final bytes = await saf.readFile(child.uri);
          if (bytes.length > ProjectBackupService.maxFileBytes ||
              totalBytes + bytes.length > ProjectBackupService.maxTotalBytes) {
            throw FormatException('حجم المشروع يتجاوز حد النسخ عند الملف: $path');
          }
          files[path] = bytes;
          totalBytes += bytes.length;
        }
        if (files.length + directories.length > ProjectBackupService.maxEntries) {
          throw const FormatException('عدد عناصر المشروع يتجاوز حد النسخ التلقائي.');
        }
      }
    }

    await walk(projectUri, '', 0);
    if (files.isEmpty && directories.isEmpty) {
      throw const FormatException('لا يمكن إنشاء نسخة تلقائية لمشروع فارغ.');
    }
    final manifest = const ProjectBackupService().encode(
      projectName: projectName, files: files, directories: directories,
    );
    _pendingManifest = Uint8List.fromList(utf8.encode(manifest));
    _pendingFileCount = files.length;
    _pendingDirectoryCount = directories.length;
    _pendingTotalBytes = totalBytes;
  }

  Future<String> _ensureRepository() async {
    final existing = await saf.findChild(
      parentUri: projectUri, name: ProjectBackupRepository.directoryName,
    );
    if (existing != null) {
      if (!existing.isDir) throw StateError('مسار مستودع النسخ مستخدم كملف.');
      return existing.uri;
    }
    return (await saf.createFolder(
      parentUri: projectUri, folderName: ProjectBackupRepository.directoryName,
    )).uri;
  }

  Future<List<ProjectBackupSnapshot>> _readCatalog() async {
    final repository = await saf.findChild(
      parentUri: projectUri, name: ProjectBackupRepository.directoryName,
    );
    if (repository == null) return const [];
    if (!repository.isDir) throw StateError('مستودع النسخ ليس مجلداً.');
    final catalog = await saf.findChild(
      parentUri: repository.uri, name: ProjectBackupRepository.catalogFileName,
    );
    if (catalog == null) return const [];
    if (catalog.isDir) throw const FormatException('فهرس النسخ هو مجلد.');
    final bytes = await saf.readFile(catalog.uri);
    return const ProjectBackupRepository().decodeCatalog(utf8.decode(bytes));
  }

  Future<void> _writeCatalog(String repositoryUri, List<ProjectBackupSnapshot> snapshots) async {
    final existing = await saf.findChild(
      parentUri: repositoryUri, name: ProjectBackupRepository.catalogFileName,
    );
    await saf.saveFile(
      parentUri: repositoryUri, fileName: ProjectBackupRepository.catalogFileName,
      mimeType: 'application/json',
      bytes: Uint8List.fromList(utf8.encode(
        const ProjectBackupRepository().encodeCatalog(snapshots),
      )),
      overwrite: existing != null,
    );
  }
}
