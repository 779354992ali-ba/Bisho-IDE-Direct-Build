import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/git_commit_plan.dart';

void main() {
  test('accepts ordinary files with a message', () {
    final plan = GitCommitPlan(
      files: ['lib/main.dart', 'test/widget_test.dart'],
      message: 'feat: improve editor',
    );
    expect(plan.isValid, isTrue);
  });

  test('rejects protected execution files and empty messages', () {
    final plan = GitCommitPlan(files: ['scripts/proot/runtime_packs.yaml']);
    expect(plan.isValid, isFalse);
    expect(plan.validate(), contains(contains('protected execution files')));
    expect(plan.validate(), contains('commit message is required'));
  });
}
