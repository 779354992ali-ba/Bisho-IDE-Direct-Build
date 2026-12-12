import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/lsp_workspace_edit_plan.dart';
import 'package:bisho_ide/core/services/lsp_workspace_edit_transaction.dart';

class _MemoryStore implements LspWorkspaceDocumentStore {
  _MemoryStore(this.contents, {this.failOnWrite});
  final Map<String, String> contents;
  final String? failOnWrite;
  int writes = 0;

  @override
  Future<void> writeText(String uri, String content) async {
    writes++;
    contents[uri] = content;
    if (uri == failOnWrite && content != 'original second') {
      throw StateError('simulated provider failure after write');
    }
  }
}

void main() {
  const first = 'file:///project/a.dart';
  const second = 'file:///project/b.dart';

  LspWorkspaceEditPlan plan() => LspWorkspaceEditPlan.create(
        workspaceContents: const {
          first: 'original first',
          second: 'original second',
        },
        workspaceEdit: {
          'changes': {
            first: [
              {
                'range': {
                  'start': {'line': 0, 'character': 0},
                  'end': {'line': 0, 'character': 8},
                },
                'newText': 'updated',
              },
            ],
            second: [
              {
                'range': {
                  'start': {'line': 0, 'character': 0},
                  'end': {'line': 0, 'character': 8},
                },
                'newText': 'changed',
              },
            ],
          },
        },
      );

  test('writes all planned documents', () async {
    final store = _MemoryStore({
      first: 'original first',
      second: 'original second',
    });
    await const LspWorkspaceEditTransaction().apply(
      plan: plan(),
      originalContents: const {
        first: 'original first',
        second: 'original second',
      },
      store: store,
    );
    expect(store.contents[first], 'updated first');
    expect(store.contents[second], 'changed second');
  });

  test('rolls back all attempted documents after a provider failure', () async {
    final store = _MemoryStore(
      {first: 'original first', second: 'original second'},
      failOnWrite: second,
    );
    await expectLater(
      const LspWorkspaceEditTransaction().apply(
        plan: plan(),
        originalContents: const {
          first: 'original first',
          second: 'original second',
        },
        store: store,
      ),
      throwsA(isA<StateError>()),
    );
    expect(store.contents[first], 'original first');
    expect(store.contents[second], 'original second');
  });

  test('rejects missing rollback snapshot before modifying that file', () async {
    final store = _MemoryStore({first: 'original first'});
    await expectLater(
      const LspWorkspaceEditTransaction().apply(
        plan: plan(),
        originalContents: const {first: 'original first'},
        store: store,
      ),
      throwsStateError,
    );
    expect(store.contents[first], 'original first');
    expect(store.writes, 0);
  });
}
