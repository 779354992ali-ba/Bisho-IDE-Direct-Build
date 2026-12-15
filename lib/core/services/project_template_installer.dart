import 'dart:convert';

import 'project_template_marketplace.dart';

/// Implemented by the SAF project layer. rollbackCreatedProject may remove
/// only the directory created by this install operation.
abstract interface class ProjectTemplateInstallAdapter {
  Future<void> createProject(String projectName);
  Future<void> createDirectory(String relativePath);
  Future<void> writeFile(String relativePath, List<int> bytes);
  Future<void> rollbackCreatedProject();
}

class ProjectTemplateInstallResult {
  const ProjectTemplateInstallResult({
    required this.projectName, required this.fileCount, required this.directoryCount,
  });
  final String projectName;
  final int fileCount, directoryCount;
}

class ProjectTemplateInstaller {
  const ProjectTemplateInstaller({
    this.marketplace = const ProjectTemplateMarketplace(),
  });

  final ProjectTemplateMarketplace marketplace;

  Future<ProjectTemplateInstallResult> install({
    required ProjectTemplate template,
    required String projectName,
    required String appVersion,
    required ProjectTemplateInstallAdapter adapter,
  }) async {
    marketplace.validate(template);
    if (!marketplace.isCompatible(template, appVersion)) {
      throw const FormatException('هذا القالب يتطلب إصداراً أحدث من Bisho IDE.');
    }
    final safeName = projectName.trim();
    if (safeName.isEmpty || safeName == '.' || safeName == '..' ||
        safeName.contains('/') || safeName.contains(r'\')) {
      throw const FormatException('اسم المشروع غير صالح.');
    }
    var created = false;
    try {
      await adapter.createProject(safeName);
      created = true;
      final directories = <String>{};
      for (final path in template.files.keys) {
        final parts = path.split('/');
        for (var i = 1; i < parts.length; i++) {
          directories.add(parts.take(i).join('/'));
        }
      }
      final orderedDirectories = directories.toList()
        ..sort((a, b) {
          final depth = a.split('/').length.compareTo(b.split('/').length);
          return depth != 0 ? depth : a.compareTo(b);
        });
      for (final directory in orderedDirectories) {
        await adapter.createDirectory(directory);
      }
      final paths = template.files.keys.toList()..sort();
      for (final path in paths) {
        await adapter.writeFile(path, utf8.encode(template.files[path]!));
      }
      return ProjectTemplateInstallResult(
        projectName: safeName,
        fileCount: template.files.length,
        directoryCount: orderedDirectories.length,
      );
    } catch (_) {
      if (created) {
        try {
          await adapter.rollbackCreatedProject();
        } catch (rollbackError) {
          throw StateError('فشل تثبيت القالب، كما فشل تنظيف المجلد الجزئي: $rollbackError');
        }
      }
      rethrow;
    }
  }
}
