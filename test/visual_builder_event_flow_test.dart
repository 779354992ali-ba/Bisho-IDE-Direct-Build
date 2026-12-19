import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_event_flow.dart';

void main() {
  group('VisualFlowStep serialization and validation', () {
    test('round trips nested branches and bounded repeat', () {
      final flow = VisualFlowStep.fromJson({
        'type': 'if',
        'variable': 'enabled',
        'operator': 'isTrue',
        'then': [
          {'type': 'repeat', 'times': 3, 'then': [
            {'type': 'set', 'variable': 'count', 'value': 2},
          ]},
        ],
        'else': [
          {'type': 'navigate', 'targetPageId': 4},
        ],
      });
      expect(VisualFlowStep.fromJson(flow.toJson()).toJson(), flow.toJson());
    });

    test('rejects unknown operations and invalid repeat limits', () {
      expect(
        () => VisualFlowStep.fromJson({'type': 'executeCode'}),
        throwsFormatException,
      );
      expect(
        () => VisualFlowStep.fromJson({'type': 'repeat', 'times': 101}),
        throwsFormatException,
      );
      expect(
        () => VisualFlowStep.fromJson({'type': 'if', 'variable': 'x', 'operator': 'approx'}),
        throwsFormatException,
      );
    });
  });


  test('round trips compound AND OR NOT conditions and executes them', () {
    final flow = VisualFlowStep.fromJson({
      'type': 'if',
      'condition': {
        'operator': 'and',
        'conditions': [
          {'operator': 'greaterThan', 'variable': 'score', 'expected': 5},
          {'operator': 'not', 'conditions': [
            {'operator': 'equals', 'variable': 'status', 'expected': 'blocked'}
          ]},
          {'operator': 'or', 'conditions': [
            {'operator': 'isTrue', 'variable': 'enabled'},
            {'operator': 'equals', 'variable': 'role', 'expected': 'admin'}
          ]}
        ]
      },
      'then': [{'type': 'set', 'variable': 'passed', 'value': true}],
      'else': [{'type': 'set', 'variable': 'passed', 'value': false}]
    });
    expect(VisualFlowStep.fromJson(flow.toJson()).toJson(), flow.toJson());
    final state = <String, Object?>{
      'score': 8, 'status': 'ready', 'enabled': false,
      'role': 'admin', 'passed': false,
    };
    final result = const VisualFlowEngine().execute([flow], state);
    expect(state['passed'], isTrue);
    expect(result.errors, isEmpty);
  });

  test('rejects malformed logical condition groups', () {
    expect(() => VisualFlowCondition.fromJson({
      'operator': 'not',
      'conditions': [
        {'operator': 'isTrue', 'variable': 'enabled'},
        {'operator': 'isFalse', 'variable': 'ready'}
      ]
    }), throwsFormatException);
  });


  test('executes bounded for loops with isolated local counter scope', () {
    final state = <String, Object?>{'hits': 0};
    final flow = VisualFlowStep(
      type: 'for', variable: 'index', start: 0, end: 4, increment: 1,
      thenSteps: [
        VisualFlowStep(
          type: 'if',
          condition: VisualFlowCondition(
            operator: 'greaterThan', variable: 'index', expected: 1,
          ),
          thenSteps: [
            VisualFlowStep(type: 'set', variable: 'hits', value: 1),
          ],
        ),
      ],
    );
    final result = const VisualFlowEngine().execute([flow], state);
    expect(state['hits'], 1);
    expect(result.errors, isEmpty);
    expect(result.truncated, isFalse);
  });

  test('simple if conditions can read local loop variables', () {
    final state = <String, Object?>{'matched': false};
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(
        type: 'for',
        variable: 'index',
        start: 0,
        end: 4,
        increment: 1,
        thenSteps: [
          VisualFlowStep(
            type: 'if',
            variable: 'index',
            operator: 'equals',
            expected: 2,
            thenSteps: [
              VisualFlowStep(type: 'set', variable: 'matched', value: true),
            ],
          ),
        ],
      ),
    ], state);
    expect(state['matched'], isTrue);
    expect(state.containsKey('index'), isFalse);
    expect(result.errors, isEmpty);
    expect(result.truncated, isFalse);
  });

  test('async execution preserves local loop variables in simple conditions', () async {
    final state = <String, Object?>{'items': ['first', 'target', 'last'], 'matched': false};
    final result = await const VisualFlowEngine().executeAsync([
      VisualFlowStep(
        type: 'forEach',
        source: 'items',
        itemVariable: 'item',
        thenSteps: [
          VisualFlowStep(
            type: 'if',
            variable: 'item',
            operator: 'equals',
            expected: 'target',
            thenSteps: [
              VisualFlowStep(type: 'set', variable: 'matched', value: true),
            ],
          ),
        ],
      ),
    ], state);
    expect(state['matched'], isTrue);
    expect(result.errors, isEmpty);
    expect(result.truncated, isFalse);
  });

  test('supports local let values and foreach list iteration', () {
    final state = <String, Object?>{'items': [1, 2, 3], 'last': 0};
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(type: 'let', variable: 'temporary', value: 7),
      VisualFlowStep(
        type: 'forEach', source: 'items', itemVariable: 'entry',
        thenSteps: [
          VisualFlowStep(type: 'set', variable: 'last', value: 3),
        ],
      ),
    ], state);
    expect(state['last'], 3);
    expect(result.errors, isEmpty);
  });





  test('updates local values without leaking them into application state', () {
    final state = <String, Object?>{'result': false};
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(type: 'let', variable: 'temporary', value: 1),
      VisualFlowStep(type: 'set', variable: 'temporary', value: 8),
      VisualFlowStep(
        type: 'if',
        condition: VisualFlowCondition(operator: 'equals', variable: 'temporary', expected: 8),
        thenSteps: [VisualFlowStep(type: 'set', variable: 'result', value: true)],
      ),
    ], state);
    expect(state, {'result': true});
    expect(result.errors, isEmpty);
  });

  test('local variables shadow globals without mutating global state', () {
    final state = <String, Object?>{'count': 3, 'result': false};
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(type: 'let', variable: 'count', value: 9),
      VisualFlowStep(type: 'set', variable: 'count', value: 10),
      VisualFlowStep(
        type: 'if',
        variable: 'count',
        operator: 'equals',
        expected: 10,
        thenSteps: [
          VisualFlowStep(type: 'set', variable: 'result', value: true),
        ],
      ),
    ], state);
    expect(state, {'count': 3, 'result': true});
    expect(result.errors, isEmpty);
  });

  test('rejects duplicate local declarations within one event', () {
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(type: 'let', variable: 'temporary', value: 1),
      VisualFlowStep(type: 'let', variable: 'temporary', value: 2),
    ], <String, Object?>{});
    expect(result.errors, contains('Local variable already exists: temporary'));
  });

  test('iterates comma-separated string collections with scoped item values', () {
    final state = <String, Object?>{'names': 'red, green, blue', 'matched': false};
    final result = const VisualFlowEngine().execute([
      VisualFlowStep(
        type: 'forEach', source: 'names', itemVariable: 'color',
        thenSteps: [
          VisualFlowStep(
            type: 'if',
            variable: 'color',
            operator: 'equals',
            expected: 'green',
            thenSteps: [VisualFlowStep(type: 'set', variable: 'matched', value: true)],
          ),
        ],
      ),
    ], state);
    expect(state['matched'], isTrue);
    expect(result.errors, isEmpty);
  });

  test('executes asynchronous waits and awaits registered async actions', () async {
    final state = <String, Object?>{'loaded': false};
    final result = await const VisualFlowEngine().executeAsync([
      const VisualFlowStep(type: 'wait', durationMs: 0),
      const VisualFlowStep(type: 'asyncAction', value: 'loadRemoteData'),
    ], state, onAsyncAction: (step) async {
      await Future<void>.delayed(Duration.zero);
      state['loaded'] = step.value == 'loadRemoteData';
    });
    expect(state['loaded'], isTrue);
    expect(result.executedSteps, 2);
    expect(result.errors, isEmpty);
  });

  test('validates asynchronous wait bounds and action identifiers', () {
    expect(() => VisualFlowStep.fromJson({
      'type': 'wait', 'durationMs': 30001,
    }), throwsFormatException);
    expect(() => VisualFlowStep.fromJson({
      'type': 'asyncAction',
    }), throwsFormatException);
  });

  test('runs while loops until their condition becomes false', () {
    final state = <String, Object?>{'enabled': true};
    final flow = VisualFlowStep(
      type: 'while',
      condition: VisualFlowCondition(operator: 'isTrue', variable: 'enabled'),
      thenSteps: [VisualFlowStep(type: 'toggle', variable: 'enabled')],
    );
    final result = const VisualFlowEngine().execute([flow], state);
    expect(state['enabled'], isFalse);
    expect(result.errors, isEmpty);
    expect(result.truncated, isFalse);
  });

  test('rejects zero-step for loops and malformed foreach definitions', () {
    expect(() => VisualFlowStep.fromJson({
      'type': 'for', 'variable': 'i', 'start': 0, 'end': 4, 'increment': 0,
    }), throwsFormatException);
    expect(() => VisualFlowStep.fromJson({'type': 'forEach'}), throwsFormatException);
  });

  group('VisualFlowEngine', () {
    test('runs ordered mutations, condition branches, and navigation', () {
      final state = <String, Object?>{'enabled': true, 'count': 1, 'title': 'Start'};
      final navigated = <int>[];
      const flow = [
        VisualFlowStep(type: 'set', variable: 'title', value: 'Ready'),
        VisualFlowStep(
          type: 'if',
          variable: 'enabled',
          operator: 'isTrue',
          thenSteps: [VisualFlowStep(type: 'toggle', variable: 'enabled')],
          elseSteps: [VisualFlowStep(type: 'set', variable: 'count', value: 9)],
        ),
        VisualFlowStep(type: 'navigate', targetPageId: 2),
      ];
      final result = const VisualFlowEngine().execute(
        flow, state, onNavigate: navigated.add,
      );
      expect(state, {'enabled': false, 'count': 1, 'title': 'Ready'});
      expect(navigated, [2]);
      expect(result.executedSteps, 4);
      expect(result.truncated, isFalse);
      expect(result.errors, isEmpty);
    });

    test('repeat runs its body exactly the bounded number of times', () {
      final state = <String, Object?>{'count': 0};
      final flow = VisualFlowStep(
        type: 'repeat',
        times: 4,
        thenSteps: [
          VisualFlowStep(type: 'set', variable: 'count', value: 1),
          VisualFlowStep(type: 'toggle', variable: 'flag'),
        ],
      );
      state['flag'] = false;
      final result = const VisualFlowEngine().execute([flow], state);
      expect(state['count'], 1);
      expect(state['flag'], false);
      expect(result.executedSteps, 9);
    });

    test('enforces execution budget and reports invalid state mutations', () {
      final state = <String, Object?>{'count': 0, 'flag': false};
      final repeat = VisualFlowStep(
        type: 'repeat',
        times: 100,
        thenSteps: [
          VisualFlowStep(type: 'toggle', variable: 'flag'),
          VisualFlowStep(type: 'set', variable: 'missing', value: 1),
        ],
      );
      final result = const VisualFlowEngine().execute(
        [repeat], state, maxExecutedSteps: 5,
      );
      expect(result.truncated, isTrue);
      expect(result.executedSteps, 5);
      expect(result.errors, contains('Unknown variable: missing'));
    });

    test('evaluates numeric comparisons and sends false branch', () {
      final state = <String, Object?>{'score': 4, 'passed': false};
      const flow = [
        VisualFlowStep(
          type: 'if',
          variable: 'score',
          operator: 'greaterThan',
          expected: 3,
          thenSteps: [VisualFlowStep(type: 'set', variable: 'passed', value: true)],
        ),
      ];
      const VisualFlowEngine().execute(flow, state);
      expect(state['passed'], isTrue);
    });

    test('reports unknown condition variables and invalid numeric comparisons', () {
      final state = <String, Object?>{'label': 'ready'};
      final result = const VisualFlowEngine().execute([
        VisualFlowStep(
          type: 'if',
          variable: 'missing',
          operator: 'isTrue',
          thenSteps: [VisualFlowStep(type: 'set', variable: 'label', value: 'wrong')],
        ),
        VisualFlowStep(
          type: 'if',
          variable: 'label',
          operator: 'greaterThan',
          expected: 1,
          thenSteps: [VisualFlowStep(type: 'set', variable: 'label', value: 'wrong')],
        ),
      ], state);
      expect(state['label'], 'ready');
      expect(result.errors, contains('Unknown variable: missing'));
      expect(result.errors, contains('greaterThan requires numeric values'));
    });

    test('rejects type mismatches without corrupting state', () {
      final state = <String, Object?>{'count': 3, 'flag': false};
      final result = const VisualFlowEngine().execute([
        VisualFlowStep(type: 'set', variable: 'count', value: 'wrong'),
        VisualFlowStep(type: 'toggle', variable: 'count'),
      ], state);
      expect(state, {'count': 3, 'flag': false});
      expect(result.errors, hasLength(2));
    });
    test('executes the false branch, bounded repeat, and cross-page navigation', () {
      final state = <String, Object?>{'enabled': false, 'flag': false};
      final navigated = <int>[];
      final result = const VisualFlowEngine().execute([
        VisualFlowStep(
          type: 'if',
          variable: 'enabled',
          operator: 'isTrue',
          thenSteps: [
            VisualFlowStep(type: 'set', variable: 'flag', value: true),
          ],
          elseSteps: [
            VisualFlowStep(
              type: 'repeat',
              times: 3,
              thenSteps: [
                VisualFlowStep(type: 'toggle', variable: 'flag'),
              ],
            ),
          ],
        ),
        VisualFlowStep(type: 'navigate', targetPageId: 2),
      ], state, onNavigate: navigated.add);

      expect(state['flag'], isTrue);
      expect(navigated, [2]);
      expect(result.executedSteps, 6);
      expect(result.truncated, isFalse);
      expect(result.errors, isEmpty);
    });
  });
}
