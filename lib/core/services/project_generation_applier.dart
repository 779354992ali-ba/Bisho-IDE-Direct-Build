import 'project_generation_plan.dart';

typedef ProjectFileWriter = Future<void> Function(String path, String content);
typedef ProjectFileReader = Future<String?> Function(String path);
typedef ProjectFileDeleter = Future<void> Function(String path);

/// Applies a generation plan as a reversible file transaction.
///
/// The caller supplies read/delete operations so overwritten files can be
/// restored and newly-created files can be removed if any write fails.
class ProjectGenerationApplier {
  const ProjectGenerationApplier();

  Future<List<String>> apply(
    ProjectGenerationPlan plan, {
    required ProjectFileWriter write,
    required ProjectFileReader read,
    required ProjectFileDeleter delete,
    Set<String> existingPaths = const <String>{},
    bool allowOverwrite = false,
    bool confirmed = false,
  }) async {
    if (!confirmed) {
      throw StateError('Explicit confirmation is required before applying a plan');
    }
    final errors = plan.validate();
    if (errors.isNotEmpty) throw ArgumentError(errors.join('; '));

    final paths = plan.files.map((file) => file.path).toList(growable: false);
    final conflicts =
        paths.where(existingPaths.contains).toList(growable: false);
    if (conflicts.isNotEmpty && !allowOverwrite) {
      throw StateError(
        'Existing files require overwrite permission: ${conflicts.join(', ')}',
      );
    }

    // Snapshot every target before the first write. A null snapshot means the
    // path did not exist and must be deleted if the transaction is rolled back.
    final originals = <String, String?>{};
    for (final path in paths) {
      final original = await read(path);
      if (existingPaths.contains(path) && original == null) {
        throw StateError('Could not snapshot existing file before writing: $path');
      }
      originals[path] = original;
    }

    final attempted = <String>[];
    try {
      for (final file in plan.files) {
        attempted.add(file.path);
        await write(file.path, file.content);
      }
    } catch (error, stackTrace) {
      final rollbackErrors = <String>[];
      for (final path in attempted.reversed) {
        try {
          final original = originals[path];
          if (original == null) {
            await delete(path);
          } else {
            await write(path, original);
          }
        } catch (rollbackError) {
          rollbackErrors.add('$path: $rollbackError');
        }
      }
      if (rollbackErrors.isNotEmpty) {
        throw StateError(
          'Project generation failed: $error. Rollback was incomplete: '
          '${rollbackErrors.join('; ')}',
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }

    return paths;
  }
}
