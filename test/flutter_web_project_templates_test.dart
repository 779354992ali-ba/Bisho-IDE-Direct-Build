import 'dart:convert';

import 'package:bisho_ide/features/projects/flutter_web_project_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const templates = <(String, String, String)>[
    ('web_landing', 'Get started', 'LandingPage'),
    ('web_dashboard', 'Visitors', 'DashboardPage'),
    ('web_portfolio', 'Hello, I am a creator.', 'PortfolioPage'),
    ('web_store', 'Add to cart', 'StorePage'),
    ('web_blog', 'Stories & ideas', 'BlogPage'),
  ];

  for (final template in templates) {
    test('generates ' + template.$1 + ' with a complete Flutter Web shell', () {
      final files = FlutterWebProjectTemplates.generate(
        templateId: template.$1,
        projectName: 'Web Starter',
        descriptionInput: 'A sample web project',
      );

      expect(files.keys, containsAll([
        'lib/main.dart',
        'web/index.html',
        'web/manifest.json',
        'web/favicon.svg',
        'README_WEB.md',
      ]));

      final main = files['lib/main.dart']!;
      expect(main, contains(template.$2));
      expect(main, contains(template.$3));
      expect(main, contains('MaterialApp'));

      final index = files['web/index.html']!;
      expect(index, contains(r'<base href="$FLUTTER_BASE_HREF">'));
      expect(index, contains('flutter_bootstrap.js'));
      expect(index, contains('<title>Web Starter</title>'));

      final manifest = jsonDecode(files['web/manifest.json']!) as Map;
      expect(manifest['name'], 'Web Starter');
      expect(manifest['description'], 'A sample web project');
      expect(files['web/favicon.svg'], contains('<svg'));
    });
  }

  test('escapes project metadata before writing HTML', () {
    final files = FlutterWebProjectTemplates.generate(
      templateId: 'web_landing',
      projectName: '<Bisho & Web>',
      descriptionInput: 'A <safe> & valid description',
    );

    expect(files['web/index.html'], contains('&lt;Bisho &amp; Web&gt;'));
    expect(files['web/index.html'], contains('A &lt;safe&gt; &amp; valid description'));
  });
}
