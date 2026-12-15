import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/visual_builder_model.dart';

void main() {
  test('adds, updates, removes and exports nodes', () {
    final doc = VisualBuilderDocument();
    expect(doc.add(VisualNode(id: 'screen', kind: VisualNodeKind.screen)), isTrue);
    expect(doc.add(VisualNode(id: 'title', kind: VisualNodeKind.text, text: 'Hello')), isTrue);
    expect(doc.add(VisualNode(id: 'title', kind: VisualNodeKind.text)), isFalse);
    expect(doc.update(doc.find('title')!.copyWith(text: 'مرحبا')), isTrue);
    expect(doc.find('title')!.text, 'مرحبا');
    expect(doc.exportJson(), hasLength(2));
    expect(doc.remove('title'), isTrue);
  });

  test('validates dimensions and missing children', () {
    final doc = VisualBuilderDocument(nodes: [
      VisualNode(id: 'screen', kind: VisualNodeKind.screen, children: ['missing']),
      VisualNode(id: 'bad', kind: VisualNodeKind.container, width: 0),
    ]);
    expect(doc.validate(), contains('screen: missing child missing'));
    expect(doc.validate(), contains('bad: invalid size'));
  });
}
