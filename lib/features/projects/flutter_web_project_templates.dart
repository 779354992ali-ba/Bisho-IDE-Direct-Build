import 'dart:convert';

/// Source templates for Flutter Web starter projects.
class FlutterWebProjectTemplates {
  static Map<String, String> generate({required String templateId, required String projectName, String descriptionInput = ''}) {
    final files = <String, String>{};
    final title = _htmlEscape(projectName);
    final description = _htmlEscape(descriptionInput.trim().isEmpty
        ? 'A Flutter Web application created with Bisho IDE.'
        : descriptionInput.trim());
    files['web/index.html'] = '''<!DOCTYPE html>
<html lang="en">
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="$description">
  <meta name="theme-color" content="#172554">
  <title>$title</title>
  <link rel="manifest" href="manifest.json">
  <link rel="icon" type="image/svg+xml" href="favicon.svg">
</head>
<body><script src="flutter_bootstrap.js" async></script></body>
</html>
''';
    files['web/manifest.json'] = jsonEncode({
      'name': projectName, 'short_name': projectName, 'start_url': '.',
      'display': 'standalone', 'background_color': '#ffffff',
      'theme_color': '#172554', 'description': descriptionInput.trim(),
    });
    files['web/favicon.svg'] = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
<rect width="64" height="64" rx="14" fill="#172554"/>
<path d="M18 18h8v28h-8zm20 0h8v28h-8zM26 28h12v8H26z" fill="#fff"/>
</svg>
''';
    files['README_WEB.md'] = 'Flutter Web starter. Use the Flutter Web preview/build target in Bisho IDE.\n';
    final appTitle = jsonEncode(projectName);
    switch (templateId) {
      case 'web_landing':
        files['lib/main.dart'] = '''
import 'package:flutter/material.dart';
void main() => runApp(const WebStarter());
class WebStarter extends StatelessWidget {
  const WebStarter({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title: $appTitle, debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3157D5)), useMaterial3: true),
    home: const LandingPage(),
  );
}
class LandingPage extends StatelessWidget {
  const LandingPage({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title'), actions: const [Padding(padding: EdgeInsets.all(16), child: Text('Features  ·  About  ·  Contact'))]),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: ListView(padding: const EdgeInsets.all(28), children: [
      const SizedBox(height: 55),
      Text('Build something remarkable', textAlign: TextAlign.center, style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 18), const Text('A clean, responsive starting point for your next idea.', textAlign: TextAlign.center),
      const SizedBox(height: 28), Center(child: FilledButton(onPressed: () {}, child: const Text('Get started'))),
      const SizedBox(height: 60),
      const Wrap(alignment: WrapAlignment.center, spacing: 18, runSpacing: 18, children: [
        _FeatureCard(title: 'Fast', detail: 'A focused experience'),
        _FeatureCard(title: 'Responsive', detail: 'Adapts to every screen'),
        _FeatureCard(title: 'Flexible', detail: 'Ready to customize'),
      ]),
    ]))),
  );
}
class _FeatureCard extends StatelessWidget {
  final String title; final String detail;
  const _FeatureCard({required this.title, required this.detail});
  @override Widget build(BuildContext context) => SizedBox(width: 260, child: Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.auto_awesome, size: 30), const SizedBox(height: 14), Text(title, style: Theme.of(context).textTheme.titleLarge), Text(detail)]))));
}
''';
        break;
      case 'web_dashboard':
        files['lib/main.dart'] = '''
import 'package:flutter/material.dart';
void main() => runApp(const DashboardApp());
class DashboardApp extends StatelessWidget {
  const DashboardApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title: $appTitle, debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087E8B)), useMaterial3: true),
    home: const DashboardPage(),
  );
}
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});
  @override Widget build(BuildContext context) {
    final items = const [('Visitors', '12,480', Icons.people_alt_outlined), ('Revenue', r'\$8,240', Icons.payments_outlined), ('Orders', '384', Icons.shopping_bag_outlined), ('Growth', '+18.6%', Icons.trending_up)];
    return Scaffold(appBar: AppBar(title: const Text('$projectName Dashboard')),
      body: LayoutBuilder(builder: (context, constraints) => GridView.count(
        padding: const EdgeInsets.all(24),
        crossAxisCount: constraints.maxWidth > 900 ? 4 : constraints.maxWidth > 560 ? 2 : 1,
        childAspectRatio: 1.8, crossAxisSpacing: 16, mainAxisSpacing: 16,
        children: [for (final item in items) Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Icon(item.\$3, size: 28), Text(item.\$1), Text(item.\$2, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold))])))],
      )));
  }
}
''';
        break;
      case 'web_portfolio':
        files['lib/main.dart'] = '''
import 'package:flutter/material.dart';
void main() => runApp(const PortfolioApp());
class PortfolioApp extends StatelessWidget {
  const PortfolioApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title: $appTitle, debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C3AED)), useMaterial3: true),
    home: const PortfolioPage(),
  );
}
class PortfolioPage extends StatelessWidget {
  const PortfolioPage({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$projectName'), actions: const [Padding(padding: EdgeInsets.all(16), child: Text('Work  ·  About  ·  Contact'))]),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1050), child: ListView(padding: const EdgeInsets.all(28), children: [
      Text('Hello, I am a creator.', style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 12), const Text('A portfolio space to present your best work and ideas.'),
      const SizedBox(height: 28),
      Wrap(spacing: 16, runSpacing: 16, children: [for (var i = 1; i <= 6; i++) SizedBox(width: 280, child: Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Container(height: 130, color: Colors.deepPurple.withValues(alpha: .10), child: const Center(child: Icon(Icons.image_outlined, size: 42))), Padding(padding: const EdgeInsets.all(16), child: Text('Project 0\$i', style: Theme.of(context).textTheme.titleMedium))])))])
    ]))),
  );
}
''';
        break;
      case 'web_store':
        files['lib/main.dart'] = '''
import 'package:flutter/material.dart';
void main() => runApp(const StoreApp());
class StoreApp extends StatelessWidget {
  const StoreApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title: $appTitle, debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E)), useMaterial3: true),
    home: const StorePage(),
  );
}
class StorePage extends StatelessWidget {
  const StorePage({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$projectName'), actions: const [Icon(Icons.search), SizedBox(width: 18), Icon(Icons.shopping_cart_outlined), SizedBox(width: 20)]),
    body: GridView.extent(maxCrossAxisExtent: 260, padding: const EdgeInsets.all(22), mainAxisSpacing: 18, crossAxisSpacing: 18, childAspectRatio: .78,
      children: [for (var i = 1; i <= 8; i++) Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: Container(color: Colors.teal.withValues(alpha: .09), child: const Icon(Icons.shopping_bag_outlined, size: 48))), Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Product 0\$i', style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: 5), const Text(r'\$29.00'), const SizedBox(height: 8), const FilledButton(onPressed: null, child: Text('Add to cart'))]))]))],
    )),
  );
}
''';
        break;
      case 'web_blog':
        files['lib/main.dart'] = '''
import 'package:flutter/material.dart';
void main() => runApp(const BlogApp());
class BlogApp extends StatelessWidget {
  const BlogApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title: $appTitle, debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB45309)), useMaterial3: true),
    home: const BlogPage(),
  );
}
class BlogPage extends StatelessWidget {
  const BlogPage({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$projectName')),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 850), child: ListView(padding: const EdgeInsets.all(22), children: [
      Text('Stories & ideas', style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8), const Text('A simple home for articles, notes and updates.'),
      const SizedBox(height: 20),
      for (var i = 1; i <= 8; i++) Card(child: ListTile(contentPadding: const EdgeInsets.all(16), leading: const CircleAvatar(child: Icon(Icons.article_outlined)), title: Text('Article headline 0\$i'), subtitle: const Text('A short introduction to this article and what readers will discover.'), trailing: const Icon(Icons.arrow_forward))),
    ]))),
  );
}
''';
        break;
    }
    return files;
  }

  static String _htmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
