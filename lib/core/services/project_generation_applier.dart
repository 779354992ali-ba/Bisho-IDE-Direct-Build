import 'project_generation_plan.dart';

typedef ProjectFileWriter = Future<void> Function(String path, String content);

class ProjectGenerationApplier {
  const ProjectGenerationApplier();

  Future<List<String>> apply(
    ProjectGenerationPlan plan, {
    required ProjectFileWriter write,
    Set<String> existingPaths = const <String>{},
    bool allowOverwrite = false,
    bool confirmed = false,
  }) async {
    if (!confirmed) {
      throw StateError('Explicit confirmation is required before applying a plan');
    }
    final errors = plan.validate();
    if (errors.isNotEmpty) throw ArgumentError(errors.join('; '));
    final conflicts = plan.files
        .map((file) => file.path)
        .where(existingPaths.contains)
        .toList(growable: false);
    if (conflicts.isNotEmpty && !allowOverwrite) {
      throw StateError('Existing files require overwrite permission: ${conflicts.join(', ')}');
    }
    for (final file in plan.files) {
      await write(file.path, file.content);
    }
    return plan.files.map((file) => file.path).toList(growable: false);
  }
}
