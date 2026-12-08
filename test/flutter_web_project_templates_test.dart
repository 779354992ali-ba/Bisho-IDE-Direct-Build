import 'dart:convert';

import 'package:bisho_ide/features/projects/new_project_wizard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Map<String, String>> createFlutterWebProject(
    WidgetTester tester,
    String templateLabel,
  ) async {
    final written = <String, String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NewProjectWizard(
            pickLocation: () async =>
                const ProjectSaveLocation(uri: 'root', name: 'Projects'),
            createDirectory: (parent, name) async => '$parent/$name',
            writeFile: (parent, name, mime, bytes) async {
              if (name == 'main.dart' ||
                  name == 'index.html' ||
                  name == 'manifest.json' ||
                  name == 'favicon.svg' ||
                  name == 'README_WEB.md') {
                written['$parent/$name'] = utf8.decode(bytes);
              }
            },
            onCreated: (_) async {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'Web Starter');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(templateLabel).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اختيار المكان وإنشاء'));
    await tester.pumpAndSettle();

    return written;
  }

  for (final template in <(String, String, String)>[
    ('Flutter Web · صفحة هبوط', 'Get started', 'LandingPage'),
    ('Flutter Web · لوحة تحكم', 'Visitors', 'DashboardPage'),
    ('Flutter Web · معرض أعمال', 'Hello, I am a creator.', 'PortfolioPage'),
    ('Flutter Web · متجر إلكتروني', 'Add to cart', 'StorePage'),
    ('Flutter Web · مدونة', 'Stories & ideas', 'BlogPage'),
  ]) {
    testWidgets('creates a complete \${template.$1} Flutter Web starter',
        (tester) async {
      final files = await createFlutterWebProject(tester, template.$1);
      expect(files.keys.any((path) => path.endsWith('/web/index.html')), isTrue);
      expect(files.keys.any((path) => path.endsWith('/web/manifest.json')), isTrue);
      expect(files.keys.any((path) => path.endsWith('/web/favicon.svg')), isTrue);
      expect(files.keys.any((path) => path.endsWith('/README_WEB.md')), isTrue);
      final main = files.entries
          .firstWhere((entry) => entry.key.endsWith('/main.dart'))
          .value;
      expect(main, contains(template.$2));
      expect(main, contains(template.$3));
      expect(main, contains('MaterialApp'));
    });
  }
}
