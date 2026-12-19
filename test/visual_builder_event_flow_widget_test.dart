import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('event flow editor persists actions, executes them, and exports Flutter logic', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'title');
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_flow_editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة إجراء'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_flow_step_value')), 'Ready');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'إضافة'));
    await tester.pumpAndSettle();
    expect(find.text('إضافة إلى الحدث'), findsNothing);
    expect(find.text('إضافة إجراء'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ التدفق'));
    await tester.pumpAndSettle();
    expect(find.textContaining('محرر تدفق أحداث:'), findsNothing);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map<String, dynamic>;
    final savedNodes = (saved['nodes'] as List).cast<Map>();
    final savedButton = savedNodes.firstWhere((node) => node['id'] == 3);
    expect(savedButton['eventFlow'], hasLength(1));
    expect(savedButton['eventFlow'][0]['type'], 'set');

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualState['title'] = 'Ready';"));
    expect(exported!.source, contains('StatefulWidget'));

    await tester.tap(find.byKey(const ValueKey('visual_builder_toggle_interactive_preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    final variableField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('visual-variable-title')),
    );
    expect(variableField.initialValue, 'Ready');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    // Return to edit mode before selecting the restored node. Interactive
    // preview intentionally disables long-press selection on canvas nodes.
    await tester.tap(find.byKey(const ValueKey('visual_builder_toggle_interactive_preview')));
    await tester.pumpAndSettle();

    // Recreate the screen to verify that nested event data survives a real
    // draft reload, rather than merely existing in the in-memory editor.
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_flow_editor')));
    await tester.pumpAndSettle();
    expect(find.text('تعيين title = Ready'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();

    // Editing the flow is a single undoable operation; verify both directions.
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_flow_editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة إجراء'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_flow_step_value')), 'Again');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'إضافة'));
    await tester.pumpAndSettle();
    expect(find.text('إضافة إلى الحدث'), findsNothing);
    expect(find.text('إضافة إجراء'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ التدفق'));
    await tester.pumpAndSettle();
    expect(find.textContaining('محرر تدفق أحداث:'), findsNothing);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_flow_editor')));
    await tester.pumpAndSettle();
    expect(find.text('تعيين title = Ready'), findsOneWidget);
    expect(find.text('تعيين title = Again'), findsNothing);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_flow_editor')));
    await tester.pumpAndSettle();
    expect(find.text('تعيين title = Ready'), findsOneWidget);
    expect(find.text('تعيين title = Again'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Flutter export preserves nested branches, bounded loops, and page navigation', (tester) async {
    final draft = {
      'title': 'Home',
      'target': 0,
      'devicePreset': 1,
      'activePageId': 1,
      'nextPageId': 3,
      'variables': [
        {'name': 'score', 'type': 'integer', 'value': 5},
        {'name': 'title', 'type': 'string', 'value': ''},
      ],
      'pages': [
        {
          'id': 1,
          'title': 'Home',
          'nodes': [
            {
              'id': 3,
              'kind': 'button',
              'text': 'Run flow',
              'eventFlow': [
                {
                  'type': 'if',
                  'variable': 'score',
                  'operator': 'greaterThan',
                  'expected': 3,
                  'then': [
                    {
                      'type': 'repeat',
                      'times': 2,
                      'then': [
                        {'type': 'set', 'variable': 'title', 'value': 'Done'},
                      ],
                    },
                  ],
                  'else': [
                    {'type': 'set', 'variable': 'title', 'value': 'Retry'},
                  ],
                },
                {'type': 'navigate', 'targetPageId': 2},
              ],
            },
          ],
        },
        {
          'id': 2,
          'title': 'Details',
          'nodes': [
            {'id': 4, 'kind': 'text', 'text': 'Details'},
          ],
        },
      ],
      'nodes': [],
    };
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_draft': jsonEncode(draft),
    });

    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    final source = exported!.source;
    expect(source, contains("if (visualState['score'] > 3)"));
    expect(source, contains('} else {'));
    expect(source, contains('visualFlowIndex0 < 2'));
    expect(source, contains("visualState['title'] = 'Done';"));
    expect(source, contains("visualState['title'] = 'Retry';"));
    expect(source, contains('Navigator.of(context).push'));
    expect(source, contains('VisualScreen2'));
    expect(source, contains('class VisualScreen2'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Flutter export preserves compound conditions, local loops, and async waits', (tester) async {
    final draft = {
      'title': 'Advanced',
      'target': 0,
      'devicePreset': 1,
      'activePageId': 1,
      'nextPageId': 2,
      'variables': [
        {'name': 'score', 'type': 'integer', 'value': 5},
        {'name': 'enabled', 'type': 'boolean', 'value': true},
        {'name': 'result', 'type': 'string', 'value': ''},
      ],
      'pages': [
        {
          'id': 1,
          'title': 'Advanced',
          'nodes': [
            {
              'id': 3,
              'kind': 'button',
              'text': 'Run',
              'eventFlow': [
                {
                  'type': 'if',
                  'condition': {
                    'operator': 'and',
                    'conditions': [
                      {'operator': 'greaterThan', 'variable': 'score', 'expected': 1},
                      {
                        'operator': 'or',
                        'conditions': [
                          {'operator': 'isTrue', 'variable': 'enabled'},
                          {'operator': 'lessThan', 'variable': 'score', 'expected': 10}
                        ]
                      }
                    ]
                  },
                  'then': [
                    {
                      'type': 'for',
                      'variable': 'index',
                      'start': 0,
                      'end': 3,
                      'increment': 1,
                      'then': [
                        {'type': 'set', 'variable': 'result', 'value': 'ready'}
                      ]
                    }
                  ]
                },
                {'type': 'wait', 'durationMs': 10}
              ]
            }
          ]
        }
      ],
      'nodes': [],
    };
    SharedPreferences.setMockInitialValues({'bisho_visual_builder_draft': jsonEncode(draft)});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen(onExport: (value) => exported = value)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualState['score'] > 1 && (visualState['enabled'] == true || visualState['score'] < 10)"));
    expect(exported!.source, contains('for (var index = 0; index < 3; index += 1)'));
    expect(exported!.source, contains("visualState['result'] = 'ready';"));
    expect(exported!.source, contains('await Future<void>.delayed(Duration(milliseconds: 10));'));
    expect(exported!.source, contains('onPressed: () async'));
    expect(tester.takeException(), isNull);
  });


  testWidgets('async actions are configurable, invoked in preview, and exported with bounded while loops', (tester) async {
    final draft = {
      'title': 'Async flow',
      'target': 0,
      'devicePreset': 1,
      'activePageId': 1,
      'nextPageId': 2,
      'variables': [
        {'name': 'enabled', 'type': 'boolean', 'value': true},
      ],
      'pages': [
        {
          'id': 1,
          'title': 'Async flow',
          'nodes': [
            {
              'id': 3,
              'kind': 'button',
              'text': 'Run async',
              'eventFlow': [
                {'type': 'asyncAction', 'value': 'refreshData'},
                {
                  'type': 'while',
                  'variable': 'enabled',
                  'operator': 'isTrue',
                  'then': [
                    {'type': 'set', 'variable': 'enabled', 'value': false}
                  ]
                }
              ]
            }
          ]
        }
      ],
      'nodes': [],
    };
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_draft': jsonEncode(draft),
    });
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final invoked = <String>[];
    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(
        onExport: (value) => exported = value,
        onAsyncAction: (name, state) async {
          invoked.add(name);
          state['enabled'] = false;
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualAsyncActionHandler?.call('refreshData', visualState)"));
    expect(exported!.source, contains('visualWhileCount0 < 100'));

    await tester.tap(find.byKey(const ValueKey('visual_builder_toggle_interactive_preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run async').first);
    await tester.pumpAndSettle();
    expect(invoked, ['refreshData']);
    expect(tester.takeException(), isNull);
  });

}
