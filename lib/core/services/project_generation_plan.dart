class GeneratedProjectFile {
  const GeneratedProjectFile({required this.path, required this.content});
  final String path;
  final String content;
}

class ProjectGenerationPlan {
  const ProjectGenerationPlan({
    required this.summary,
    required this.files,
    this.overwriteExisting = false,
  });

  final String summary;
  final List<GeneratedProjectFile> files;
  final bool overwriteExisting;

  List<String> validate() {
    final errors = <String>[];
    final seen = <String>{};
    for (final file in files) {
      final path = file.path.replaceAll('\\', '/');
      if (path.isEmpty || path.startsWith('/') || path.contains('..')) {
        errors.add('${file.path}: unsafe path');
      }
      if (!seen.add(path)) errors.add('$path: duplicate path');
      if (file.content.length > 1024 * 1024) {
        errors.add('$path: file exceeds 1 MiB');
      }
    }
    if (files.isEmpty) errors.add('at least one generated file is required');
    return List.unmodifiable(errors);
  }

  bool get isValid => validate().isEmpty;
}

class ProjectGenerator {
  const ProjectGenerator();

  ProjectGenerationPlan fromDescription(String description) {
    final text = description.trim();
    if (text.isEmpty) {
      return const ProjectGenerationPlan(summary: 'Empty project request', files: []);
    }
    final wantsReadme = text.toLowerCase().contains('readme') ||
        text.toLowerCase().contains('مشروع');
    final files = <GeneratedProjectFile>[
      const GeneratedProjectFile(
        path: 'lib/main.dart',
        content: "import 'package:flutter/material.dart';\n\n"
            'void main() => runApp(const GeneratedApp());\n\n'
            'class GeneratedApp extends StatelessWidget {\n'
            '  const GeneratedApp({super.key});\n\n'
            '  @override\n'
            '  Widget build(BuildContext context) => const MaterialApp(\n'
            '    home: Scaffold(body: Center(child: Text(\'Generated project\'))),\n'
            '  );\n'
            '}\n',
      ),
      if (wantsReadme)
        GeneratedProjectFile(
          path: 'README.md',
          content: '# Generated Project\n\n$text\n',
        ),
    ];
    return ProjectGenerationPlan(
      summary: 'Generated a Flutter starter project from the description',
      files: List.unmodifiable(files),
    );
  }
}
