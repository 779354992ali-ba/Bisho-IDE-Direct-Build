import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/lsp_workspace_edit_plan.dart';

void main() {
  const firstUri = 'file:///workspace/project/lib/main.dart';
  const secondUri = 'file:///workspace/project/lib/helper.dart';

  group('LspWorkspaceEditPlan', () {
    test('plans edits across multiple loaded workspace documents', () {
      final plan = LspWorkspaceEditPlan.create(
        workspaceContents: const {
          firstUri: 'void oldName() {}\n',
          secondUri: 'void call() { oldName(); }\n',
        },
        workspaceEdit: {
          'changes': {
            firstUri: [
              {
                'range': {
                  'start': {'line': 0, 'character': 5},
                  'end': {'line': 0, 'character': 12},
                },
                'newText': 'newName',
              },
            ],
            secondUri: [
              {
                'range': {
                  'start': {'line': 0, 'character': 14},
                  'end': {'line': 0, 'character': 21},
                },
                'newText': 'newName',
              },
            ],
          },
        },
      );

      expect(plan.changedUris, containsAll([firstUri, secondUri]));
      expect(plan.updatedContents[firstUri], 'void newName() {}\n');
      expect(plan.updatedContents[secondUri], 'void call() { newName(); }\n');
    });

    test('applies multiple non-overlapping edits from end to start', () {
      final plan = LspWorkspaceEditPlan.create(
        workspaceContents: const {firstUri: 'alpha beta gamma'},
        workspaceEdit: {
          'changes': {
            firstUri: [
              {
                'range': {
                  'start': {'line': 0, 'character': 0},
                  'end': {'line': 0, 'character': 5},
                },
                'newText': 'A',
              },
              {
                'range': {
                  'start': {'line': 0, 'character': 11},
                  'end': {'line': 0, 'character': 16},
                },
                'newText': 'G',
              },
            ],
          },
        },
      );
      expect(plan.updatedContents[firstUri], 'A beta G');
    });

    test('uses UTF-16 code-unit offsets for non-ASCII text', () {
      final plan = LspWorkspaceEditPlan.create(
        workspaceContents: const {firstUri: '😀 oldName'},
        workspaceEdit: {
          'changes': {
            firstUri: [
              {
                'range': {
                  'start': {'line': 0, 'character': 3},
                  'end': {'line': 0, 'character': 10},
                },
                'newText': 'newName',
              },
            ],
          },
        },
      );
      expect(plan.updatedContents[firstUri], '😀 newName');
    });

    test('rejects paths outside the loaded workspace', () {
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'void f() {}'},
          workspaceEdit: {'changes': {'file:///tmp/other.dart': []}},
        ),
        throwsFormatException,
      );
    });

    test('rejects overlapping edits instead of partially applying them', () {
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abcdef'},
          workspaceEdit: {
            'changes': {
              firstUri: [
                {
                  'range': {
                    'start': {'line': 0, 'character': 1},
                    'end': {'line': 0, 'character': 4},
                  },
                  'newText': 'x',
                },
                {
                  'range': {
                    'start': {'line': 0, 'character': 3},
                    'end': {'line': 0, 'character': 5},
                  },
                  'newText': 'y',
                },
              ],
            },
          },
        ),
        throwsFormatException,
      );
    });

    test('rejects stale document versions and resource operations', () {
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abc'},
          workspaceEdit: {
            'documentChanges': [
              {
                'textDocument': {'uri': firstUri, 'version': 2},
                'edits': [],
              },
            ],
          },
          documentVersions: const {firstUri: 1},
        ),
        throwsFormatException,
      );
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abc'},
          workspaceEdit: {
            'documentChanges': [
              {'kind': 'rename', 'oldUri': firstUri, 'newUri': secondUri},
            ],
          },
        ),
        throwsFormatException,
      );
    });

    test('rejects two edits starting at the same offset', () {
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abcdef'},
          workspaceEdit: {
            'changes': {
              firstUri: [
                {
                  'range': {
                    'start': {'line': 0, 'character': 1},
                    'end': {'line': 0, 'character': 1},
                  },
                  'newText': 'x',
                },
                {
                  'range': {
                    'start': {'line': 0, 'character': 1},
                    'end': {'line': 0, 'character': 3},
                  },
                  'newText': 'y',
                },
              ],
            },
          },
        ),
        throwsFormatException,
      );
    });

    test('rejects invalid positions and ambiguous dual payloads', () {
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abc'},
          workspaceEdit: {
            'changes': {firstUri: []},
            'documentChanges': [],
          },
        ),
        throwsFormatException,
      );
      expect(
        () => LspWorkspaceEditPlan.create(
          workspaceContents: const {firstUri: 'abc'},
          workspaceEdit: {
            'changes': {
              firstUri: [
                {
                  'range': {
                    'start': {'line': 4, 'character': 0},
                    'end': {'line': 4, 'character': 1},
                  },
                  'newText': 'x',
                },
              ],
            },
          },
        ),
        throwsFormatException,
      );
    });
  });
}
