import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_generation_plan.dart';

void main() {
  test('turns a description into a previewable Flutter project plan', () {
    final plan = const ProjectGenerator().fromDescription('مشروع Flutter مع README');
    expect(plan.isValid, isTrue);
    expect(plan.files.map((file) => file.path),
        containsAll(<String>['lib/main.dart', 'README.md']));
    expect(plan.files.singleWhere((file) => file.path == 'README.md').content,
        contains('مشروع Flutter'));
  });

  test('rejects traversal and duplicate paths', () {
    const plan = ProjectGenerationPlan(
      summary: 'bad',
      files: [
        GeneratedProjectFile(path: '../secret', content: 'x'),
        GeneratedProjectFile(path: 'lib/main.dart', content: 'a'),
        GeneratedProjectFile(path: 'lib/main.dart', content: 'b'),
      ],
    );
    expect(plan.isValid, isFalse);
    expect(plan.validate(), contains(contains('unsafe path')));
    expect(plan.validate(), contains(contains('duplicate path')));
  });
}
