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
    test('generates complete \${template.$1} Flutter Web project files', () {
      final files = FlutterWebProjectTemplates.generate(
        templateId: template.$1,
        projectName: 'Web Starter',
        descriptionInput: 'A starter project',
      );

      expect(files['web/index.html'], contains('flutter_bootstrap.js'));
      expect(files['web/index.html'], contains('Web Starter'));
      expect(files['web/manifest.json'], contains('Web Starter'));
      expect(files['web/favicon.svg'], contains('<svg'));
      expect(files['README_WEB.md'], contains('Flutter Web'));
      final main = files['lib/main.dart']!;
      expect(main, contains(template.$2));
      expect(main, contains(template.$3));
      expect(main, contains('MaterialApp'));
      expect(main, contains("import 'package:flutter/material.dart';"));
    });
  }

  test('escapes project metadata before inserting it into HTML', () {
    final files = FlutterWebProjectTemplates.generate(
      templateId: 'web_landing',
      projectName: '<Bisho & IDE>',
      descriptionInput: 'A <safe> & useful starter',
    );
    expect(files['web/index.html'], contains('&lt;Bisho &amp; IDE&gt;'));
    expect(files['web/index.html'], contains('A &lt;safe&gt; &amp; useful starter'));
  });
}
