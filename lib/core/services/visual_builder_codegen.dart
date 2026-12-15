import 'visual_builder_model.dart';

class VisualBuilderCodeGenerator {
  const VisualBuilderCodeGenerator();

  String generate(VisualBuilderDocument document) {
    final errors = document.validate();
    if (errors.isNotEmpty) {
      throw ArgumentError('Invalid visual document: ${errors.join('; ')}');
    }
    final roots = document.nodes.where((node) =>
        !document.nodes.any((parent) => parent.children.contains(node.id)));
    final body = roots.map((node) => _emit(node, document, 2)).join(',\n');
    return 'import \'package:flutter/material.dart\';\n\n'
        'class GeneratedScreen extends StatelessWidget {\n'
        '  const GeneratedScreen({super.key});\n\n'
        '  @override\n'
        '  Widget build(BuildContext context) => Scaffold(\n'
        '    body: Column(children: [\n$body\n    ]),\n'
        '  );\n'
        '}\n';
  }

  String _emit(VisualNode node, VisualBuilderDocument document, int indent) {
    final pad = ' ' * indent;
    final children = node.children
        .map((id) => document.find(id))
        .whereType<VisualNode>()
        .map((child) => _emit(child, document, indent + 2))
        .join(',\n');
    switch (node.kind) {
      case VisualNodeKind.text:
        return '$pad const Text(${_quote(node.text)})';
      case VisualNodeKind.button:
        return '$pad ElevatedButton(onPressed: () {}, child: Text(${_quote(node.text)}))';
      case VisualNodeKind.image:
        return '$pad const Placeholder()';
      case VisualNodeKind.row:
        return '$pad Row(children: [\n$children\n$pad ])';
      case VisualNodeKind.column:
      case VisualNodeKind.container:
      case VisualNodeKind.screen:
        return '$pad Column(children: [\n$children\n$pad ])';
    }
  }

  String _quote(String value) =>
      "'${value.replaceAll('\\', '\\\\').replaceAll("'", "\\'")}'";
}
