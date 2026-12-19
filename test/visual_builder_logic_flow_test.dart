import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_logic_flow.dart';

void main() => registerVisualLogicFlowTests();

void registerVisualLogicFlowTests() {
  const engine = VisualLogicEngine();

  test('serializes and restores nested event flows', () {
    final program = VisualLogicProgram(actions: [
      const VisualLogicAction('if',
        condition: VisualLogicCondition(
          left: VisualLogicValue.variable('score'),
          operator: VisualLogicOperator.greaterOrEqual,
          right: VisualLogicValue.literal(10),
        ),
        thenActions: [
          VisualLogicAction('set', variable: 'ready', value: VisualLogicValue.literal(true)),
          const VisualLogicAction('navigate', targetPageId: 2),
        ],
        elseActions: [
          VisualLogicAction('set', variable: 'ready', value: VisualLogicValue.literal(false)),
        ],
      ),
    ]);
    final restored = VisualLogicProgram.fromJson(program.toJson());
    expect(restored.toJson(), program.toJson());
  });

  test('executes ordered actions, branches, and navigation', () {
    final program = VisualLogicProgram(actions: [
      const VisualLogicAction('set', variable: 'score', value: VisualLogicValue.literal(12)),
      const VisualLogicAction('if',
        condition: VisualLogicCondition(
          left: VisualLogicValue.variable('score'),
          operator: VisualLogicOperator.greater,
          right: VisualLogicValue.literal(10),
        ),
        thenActions: [
          VisualLogicAction('set', variable: 'passed', value: VisualLogicValue.literal(true)),
          const VisualLogicAction('navigate', targetPageId: 3),
        ],
      ),
    ]);
    final result = engine.execute(program, variables: {'score': 0, 'passed': false});
    expect(result.variables['score'], 12);
    expect(result.variables['passed'], true);
    expect(result.targetPageId, 3);
  });

  test('repeat executes a bounded sequence the requested number of times', () {
    final program = VisualLogicProgram(actions: [
      const VisualLogicAction('repeat', count: 4, actions: [
        VisualLogicAction('set', variable: 'count', value: VisualLogicValue.variable('next')),
        VisualLogicAction('set', variable: 'next', value: VisualLogicValue.literal(2)),
      ]),
    ]);
    final result = engine.execute(program, variables: {'count': 0, 'next': 1});
    expect(result.variables['count'], 2);
    expect(result.variables['next'], 2);
  });

  test('runs multiple ordered actions inside both conditional branches', () {
    final program = VisualLogicProgram(actions: [
      const VisualLogicAction('if',
        condition: VisualLogicCondition(
          left: VisualLogicValue.variable('score'),
          operator: VisualLogicOperator.greaterOrEqual,
          right: VisualLogicValue.variable('threshold'),
        ),
        thenActions: [
          VisualLogicAction('set', variable: 'label', value: VisualLogicValue.literal('passed')),
          VisualLogicAction('increment', variable: 'score', value: VisualLogicValue.literal(1)),
        ],
        elseActions: [
          VisualLogicAction('set', variable: 'label', value: VisualLogicValue.literal('pending')),
          VisualLogicAction('increment', variable: 'score', value: VisualLogicValue.literal(2)),
        ],
      ),
    ]);
    final result = engine.execute(program, variables: {
      'score': 8,
      'threshold': 8,
      'label': '',
    });
    expect(result.variables['label'], 'passed');
    expect(result.variables['score'], 9);
  });

  test('bounded repeat supports numeric increments', () {
    final result = engine.execute(
      const VisualLogicProgram(actions: [
        VisualLogicAction('repeat', count: 5, actions: [
          VisualLogicAction('increment', variable: 'counter', value: VisualLogicValue.literal(2)),
        ]),
      ]),
      variables: {'counter': 0},
    );
    expect(result.variables['counter'], 10);
  });

  test('rejects unknown variables and incompatible value types', () {
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('set', variable: 'missing', value: VisualLogicValue.literal(1)),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('set', variable: 'enabled', value: VisualLogicValue.literal(1)),
        ]),
        variables: {'enabled': false},
      ),
      throwsA(isA<VisualLogicException>()),
    );
  });


  test('removes navigation actions whose destination screen no longer exists', () {
    const program = VisualLogicProgram(actions: [
      VisualLogicAction('navigate', targetPageId: 9),
      VisualLogicAction('if',
        condition: VisualLogicCondition(
          left: VisualLogicValue.literal(true),
          operator: VisualLogicOperator.isTrue,
        ),
        thenActions: [
          VisualLogicAction('navigate', targetPageId: 2),
          VisualLogicAction('navigate', targetPageId: 3),
        ],
      ),
    ]);
    final sanitized = program.withValidTargets({2});
    expect(sanitized.actions, hasLength(1));
    expect(sanitized.actions.single.thenActions, hasLength(1));
    expect(sanitized.actions.single.thenActions.single.targetPageId, 2);
  });

  test('renames and removes variable references inside nested actions', () {
    const program = VisualLogicProgram(actions: [
      VisualLogicAction('if',
        condition: VisualLogicCondition(
          left: VisualLogicValue.variable('oldName'),
          operator: VisualLogicOperator.isTrue,
        ),
        thenActions: [
          VisualLogicAction('set', variable: 'oldName', value: VisualLogicValue.literal(true)),
        ],
      ),
      VisualLogicAction('navigate', targetPageId: 2),
    ]);
    final renamed = program.renameVariable('oldName', 'newName');
    expect(renamed.actions.first.condition!.left.variable, 'newName');
    expect(renamed.actions.first.thenActions.first.variable, 'newName');
    final removed = renamed.withoutVariable('newName');
    expect(removed.actions, hasLength(1));
    expect(removed.actions.single.type, 'navigate');
  });

  test('rejects invalid repeat bounds and enforces the execution budget', () {
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('repeat', count: 101, actions: [
            VisualLogicAction('navigate', targetPageId: 1),
          ]),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
    expect(
      () => const VisualLogicEngine(maxSteps: 3).execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('repeat', count: 4, actions: [
            VisualLogicAction('navigate', targetPageId: 1),
          ]),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
  });

  test('rejects boolean conditions over non-boolean values', () {
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('if',
            condition: VisualLogicCondition(
              left: VisualLogicValue.literal('yes'),
              operator: VisualLogicOperator.isTrue,
            ),
          ),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
  });

  test('rejects invalid numeric comparisons and missing navigation targets', () {
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('if',
            condition: VisualLogicCondition(
              left: VisualLogicValue.literal('abc'),
              operator: VisualLogicOperator.greater,
              right: VisualLogicValue.literal(1),
            ),
          ),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
    expect(
      () => engine.execute(
        const VisualLogicProgram(actions: [
          VisualLogicAction('navigate', targetPageId: 0),
        ]),
        variables: {},
      ),
      throwsA(isA<VisualLogicException>()),
    );
  });
}
