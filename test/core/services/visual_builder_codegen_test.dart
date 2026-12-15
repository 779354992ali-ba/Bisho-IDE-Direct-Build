import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/visual_builder_codegen.dart';
import 'package:bisho_ide/core/services/visual_builder_model.dart';

void main() {
  test('generates Flutter widgets from a valid document', () {
    final doc = VisualBuilderDocument(nodes: [
      VisualNode(id: 'title', kind: VisualNodeKind.text, text: 'مرحبا'),
      VisualNode(id: 'save', kind: VisualNodeKind.button, text: 'Save'),
    ]);
    final code = const VisualBuilderCodeGenerator().generate(doc);
    expect(code, contains('class GeneratedScreen'));
    expect(code, contains("Text('مرحبا')"));
    expect(code, contains("ElevatedButton"));
  });

  test('rejects invalid visual documents', () {
    final doc = VisualBuilderDocument(nodes: [
      VisualNode(id: 'bad', kind: VisualNodeKind.container, width: 0),
    ]);
    expect(() => const VisualBuilderCodeGenerator().generate(doc),
        throwsArgumentError);
  });
}
