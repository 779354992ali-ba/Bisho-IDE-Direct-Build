import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/smart_completion_model.dart';

void main() {
  test('ranks prefix matches and respects source priority', () {
    const engine = SmartCompletionEngine();
    final result = engine.rank([
      const SmartCompletionItem(label: 'print', insertText: 'print()'),
      const SmartCompletionItem(
        label: 'projectName',
        insertText: 'projectName',
        source: CompletionSource.languageServer,
      ),
      const SmartCompletionItem(label: 'parse', insertText: 'parse()'),
    ], prefix: 'pr');
    expect(result.map((item) => item.label), ['projectName', 'parse', 'print']);
  });

  test('filters non-matches and limits output', () {
    const engine = SmartCompletionEngine();
    final result = engine.rank([
      const SmartCompletionItem(label: 'alpha', insertText: 'alpha'),
      const SmartCompletionItem(label: 'beta', insertText: 'beta'),
    ], prefix: 'z', limit: 1);
    expect(result, isEmpty);
  });
}
