import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/git_workspace_status.dart';

void main() {
  group('GitWorkspaceStatus.parsePorcelain', () {
    test('classifies staged, unstaged, untracked and renamed files', () {
      final status = GitWorkspaceStatus.parsePorcelain(
        'M  lib/main.dart\n'
        ' M test/app_test.dart\n'
        '?? README.md\n'
        'R  old.dart -> lib/new.dart\n',
      );

      expect(status.changes, hasLength(4));
      expect(status.stagedCount, 2);
      expect(status.unstagedCount, 1);
      expect(status.changes[0].state, GitFileState.modified);
      expect(status.changes[2].state, GitFileState.untracked);
      expect(status.changes[3].state, GitFileState.renamed);
      expect(status.changes[3].previousPath, 'old.dart');
      expect(status.changes[3].path, 'lib/new.dart');
    });

    test('flags merge conflicts and ignores comments or blank lines', () {
      final status = GitWorkspaceStatus.parsePorcelain(
        '# branch.oid abc\n'
        '\n'
        'UU lib/conflicted.dart\n'
        '!! build/app.apk\n',
      );

      expect(status.hasConflicts, isTrue);
      expect(status.changes[0].state, GitFileState.conflicted);
      expect(status.changes[1].state, GitFileState.ignored);
    });

    test('unquotes paths emitted by porcelain v1', () {
      final status = GitWorkspaceStatus.parsePorcelain('?? "lib/hello world.dart"\n');
      expect(status.changes.single.path, 'lib/hello world.dart');
    });
  });
}
