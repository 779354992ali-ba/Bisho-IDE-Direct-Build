import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_generation_applier.dart';
import 'package:bisho_ide/core/services/project_generation_plan.dart';

void main() {
  test('requires confirmation and writes approved files', () async {
    const plan = ProjectGenerationPlan(
      summary: 'demo',
      files: [GeneratedProjectFile(path: 'lib/main.dart', content: 'main')],
    );
    final written = <String, String>{};
    final applier = const ProjectGenerationApplier();
    expect(
      () => applier.apply(plan, write: (path, content) async {
        written[path] = content;
      }),
      throwsStateError,
    );
    final paths = await applier.apply(plan, confirmed: true,
        write: (path, content) async { written[path] = content; });
    expect(paths, ['lib/main.dart']);
    expect(written['lib/main.dart'], 'main');
  });

  test('blocks overwrite unless explicitly allowed', () async {
    const plan = ProjectGenerationPlan(
      summary: 'demo',
      files: [GeneratedProjectFile(path: 'lib/main.dart', content: 'new')],
    );
    expect(
      () => const ProjectGenerationApplier().apply(plan, confirmed: true,
          existingPaths: {'lib/main.dart'}, write: (_, __) async {}),
      throwsStateError,
    );
  });
}
