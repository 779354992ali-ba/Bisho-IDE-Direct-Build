import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/assistant_action_model.dart';

void main() {
  test('filters safe high-confidence fixes', () {
    final plan = AssistantActionPlan([
      AssistantAction(
        id: 'fix-1',
        kind: AssistantActionKind.fix,
        title: 'Fix null check',
        description: 'Add a guard',
        filePath: 'lib/main.dart',
        startLine: 4,
        endLine: 4,
        replacement: 'if (value == null) return;',
        confidence: 0.95,
      ),
      AssistantAction(
        id: 'explain-1',
        kind: AssistantActionKind.explain,
        title: 'Explain',
        description: 'More context',
        filePath: 'lib/main.dart',
        confidence: 1,
      ),
    ]);
    expect(plan.forFile('lib/main.dart'), hasLength(2));
    expect(plan.applicable(), hasLength(1));
    expect(plan.applicable(minimumConfidence: 0.99), isEmpty);
  });
}
