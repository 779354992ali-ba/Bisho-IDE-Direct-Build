import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';
import 'package:bisho_ide/features/visual_builder/visual_export_preflight.dart';
import 'package:bisho_ide/features/visual_builder/visual_flutter_project_layout.dart';

void main() {
  group('Visual export preflight', () {
    test('accepts a valid multi-screen AST with nested async and loop branches', () {
      final project = VisualBuilderAst(
        id: 'shop',
        name: 'متجر',
        target: 'flutter',
        screens: [
          VisualAstScreen(
            id: '1',
            name: 'الرئيسية',
            initial: true,
            nodes: [
              VisualAstNode(
                id: '10',
                type: VisualAstNodeType.button,
                properties: {'textVariable': 'cartCount'},
                events: [
                  VisualAstEvent(
                    id: 'event-1',
                    name: 'onPressed',
                    trigger: 'tap',
                    blocks: [
                      VisualAstBlock(
                        id: 'if-1',
                        type: VisualAstBlockType.ifElse,
                        inputs: {'expression': 'cartCount >= 0'},
                        children: [
                          VisualAstBlock(
                            id: 'loop-1',
                            type: VisualAstBlockType.forLoop,
                            inputs: {
                              'initializer': 'var i = 0',
                              'condition': 'i < 2',
                              'update': 'i++',
                            },
                            children: [
                              VisualAstBlock(
                                id: 'nav-1',
                                type: VisualAstBlockType.navigate,
                                inputs: {'screenId': '2'},
                              ),
                            ],
                          ),
                        ],
                        elseChildren: [
                          VisualAstBlock(
                            id: 'message-1',
                            type: VisualAstBlockType.showMessage,
                            inputs: {'message': 'No items'},
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          VisualAstScreen(
            id: '2',
            name: 'المنتجات',
            nodes: [
              VisualAstNode(id: '20', type: VisualAstNodeType.listView),
            ],
          ),
        ],
      );
      final report = const VisualExportPreflight().validate(
        project,
        variableNames: {'cartCount'},
      );
      expect(report.isReady, isTrue, reason: report.issues.join('\n'));
    });

    test('reports missing start screen, dead references and invalid Dart names', () {
      final project = VisualBuilderAst(
        id: 'bad',
        name: 'Bad',
        target: 'flutter',
        screens: [
          VisualAstScreen(
            id: 'home',
            name: 'Home',
            nodes: [
              VisualAstNode(
                id: 'button',
                type: VisualAstNodeType.button,
                properties: {'visibilityVariable': 'missingFlag'},
                events: [
                  VisualAstEvent(
                    id: 'tap',
                    name: 'onPressed',
                    trigger: 'tap',
                    blocks: [
                      VisualAstBlock(
                        id: 'nav',
                        type: VisualAstBlockType.navigate,
                        inputs: {'screenId': 'does-not-exist'},
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final report = const VisualExportPreflight().validate(
        project,
        variableNames: {'class'},
      );
      expect(report.isReady, isFalse);
      expect(report.issues.any((issue) => issue.contains('Exactly one initial screen')), isTrue);
      expect(report.issues.any((issue) => issue.contains('غير صالح في Dart')), isTrue);
      expect(report.issues.any((issue) => issue.contains('مرجع متغير غير موجود')), isTrue);
      expect(report.issues.any((issue) => issue.contains('وجهة التنقل غير موجودة')), isTrue);
    });
  });

  test('splits every generated screen into a Dart part file', () {
    const source = '''
import 'package:flutter/material.dart';
Future<void> main() async { runApp(const VisualApp()); }
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => const MaterialApp(home: VisualScreen1());
}
class VisualScreen1 extends StatefulWidget {
  const VisualScreen1({super.key});
  @override State<VisualScreen1> createState() => _VisualScreen1State();
}
class _VisualScreen1State extends State<VisualScreen1> {
  @override Widget build(BuildContext context) => const Scaffold(body: Text('Home'));
}
class VisualScreen2 extends StatefulWidget {
  const VisualScreen2({super.key});
  @override State<VisualScreen2> createState() => _VisualScreen2State();
}
class _VisualScreen2State extends State<VisualScreen2> {
  @override Widget build(BuildContext context) => const Scaffold(body: Text('Products'));
}
''';
    final files = const VisualFlutterProjectLayout().split(source, [1, 2]);
    expect(files.keys, containsAll([
      'lib/main.dart',
      'lib/screens/visual_screen_1.dart',
      'lib/screens/visual_screen_2.dart',
    ]));
    expect(files['lib/main.dart'], contains("part 'screens/visual_screen_1.dart';"));
    expect(files['lib/main.dart'], isNot(contains('class VisualScreen1')));
    expect(files['lib/screens/visual_screen_1.dart'], contains("part of '../main.dart';"));
    expect(files['lib/screens/visual_screen_2.dart'], contains("class VisualScreen2"));
  });

  testWidgets('Visual Designer exports the real template as main.dart and screen files', (tester) async {
    SharedPreferences.setMockInitialValues({});
    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(
        initialTemplateKey: 'login',
        exportOnInit: true,
        onExport: (value) => exported = value,
      ),
    ));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.files, contains('lib/main.dart'));
    expect(exported!.files, contains('lib/screens/visual_screen_1.dart'));
    expect(exported!.files['lib/main.dart'], contains("part 'screens/visual_screen_1.dart';"));
    expect(exported!.files['lib/screens/visual_screen_1.dart'], contains("part of '../main.dart';"));
    expect(exported!.binaryFiles, contains('assets/fonts/Cairo.ttf'));
  });

  test('generated multi-screen Flutter project passes dart and flutter analyze', () async {
    final temp = await Directory.systemTemp.createTemp('bisho_visual_export_');
    addTearDown(() => temp.delete(recursive: true));
    final source = '''
import 'package:flutter/material.dart';

Future<void> main() async {\n  runApp(const VisualApp());\n}
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => const MaterialApp(home: VisualScreen1());
}
class VisualScreen1 extends StatefulWidget {
  const VisualScreen1({super.key});
  @override State<VisualScreen1> createState() => _VisualScreen1State();
}
class _VisualScreen1State extends State<VisualScreen1> {
  int cartCount = 0;
  @override Widget build(BuildContext context) => Scaffold(
    body: Column(children: [
      Text('Cart: \$cartCount'),
      Expanded(child: ListView(children: const [Text('Product A')])),
      ElevatedButton(onPressed: () { setState(() { cartCount++; }); Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VisualScreen2())); }, child: const Text('Add')),
    ]),
  );
}
class VisualScreen2 extends StatefulWidget {
  const VisualScreen2({super.key});
  @override State<VisualScreen2> createState() => _VisualScreen2State();
}
class _VisualScreen2State extends State<VisualScreen2> {
  @override Widget build(BuildContext context) => const Scaffold(body: Text('Products'));
}
''';
    final layout = const VisualFlutterProjectLayout().split(source, [1, 2]);
    await Directory('${temp.path}/lib/screens').create(recursive: true);
    await File('${temp.path}/pubspec.yaml').writeAsString('''
name: generated_visual_app
publish_to: none
environment:
  sdk: '>=3.6.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''');
    for (final entry in layout.entries) {
      final file = File('${temp.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    final pubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: temp.path);
    expect(pubGet.exitCode, 0, reason: '${pubGet.stdout}\n${pubGet.stderr}');
    final dartAnalyze = await Process.run('dart', ['analyze', 'lib'], workingDirectory: temp.path);
    final dartOutput = '${dartAnalyze.stdout}\n${dartAnalyze.stderr}';
    // Dart analyze may report informational SDK deprecations on newer Flutter channels.
    // The generated project must contain no compiler errors or warnings.
    expect(RegExp(r'^\s*(error|warning) - ', multiLine: true).hasMatch(dartOutput), isFalse,
        reason: dartOutput);
    final flutterAnalyze = await Process.run('flutter', ['analyze', '--no-pub', '--no-fatal-infos'], workingDirectory: temp.path);
    expect(flutterAnalyze.exitCode, 0, reason: '${flutterAnalyze.stdout}\n${flutterAnalyze.stderr}');
  });
}
