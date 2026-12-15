import 'project_generation_plan.dart';

typedef ProjectFileWriter = Future<void> Function(String path, String content);
typedef ProjectFileReader = Future<String?> Function(String path);
typedef ProjectFileDeleter = Future<void> Function(String path);

class ProjectGenerationApplier {
  const ProjectGenerationApplier();

  /// Applies a plan as a transaction.
  ///
  /// [read] and [delete] are required so every target can be snapshotted before
  /// the first write and newly-created files can be removed during rollback.
  /// A failed write triggers best-effort restoration in reverse write order.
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
    final conflicts = paths.where(existingPaths.contains).toList(growable: false);
    if (conflicts.isNotEmpty && !allowOverwrite) {
      throw StateError('Existing files require overwrite permission: ${conflicts.join(', ')}');
    }

    // Snapshot every destination before mutating anything. Detect stale or
    // incomplete existingPaths information rather than risking an overwrite.
    final snapshots = <String, String?>{};
    for (final path in paths) {
      final previous = await read(path);
      final declaredExisting = existingPaths.contains(path);
      if (declaredExisting && previous == null) {
        throw StateError('Cannot safely overwrite $path: its previous contents could not be read');
      }
      if (!declaredExisting && previous != null) {
        throw StateError('Destination changed during planning: $path already exists');
      }
      snapshots[path] = previous;
    }

    final attempted = <String>[];
    try {
      for (final file in plan.files) {
        // Include the current path before awaiting: a writer may partially
        // mutate a file and then throw.
        attempted.add(file.path);
        await write(file.path, file.content);
      }
      return paths;
    } catch (error) {
      final rollbackErrors = <String>[];
      for (final path in attempted.reversed) {
        try {
          final previous = snapshots[path];
          if (previous == null) {
            await delete(path);
          } else {
            await write(path, previous);
          }
        } catch (rollbackError) {
          rollbackErrors.add('$path: $rollbackError');
        }
      }
      if (rollbackErrors.isNotEmpty) {
        throw StateError(
          'Project apply failed: $error. Rollback was incomplete: ${rollbackErrors.join('; ')}',
        );
      }
      throw StateError('Project apply failed and all attempted changes were rolled back: $error');
    }
  }
}
