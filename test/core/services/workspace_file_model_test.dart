import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/workspace_file_model.dart';

void main() {
  test('protects dirty tabs and keeps active selection valid', () {
    final model = WorkspaceFileModel([
      const WorkspaceTab(path: 'a.dart', content: 'a'),
      const WorkspaceTab(path: 'b.dart', content: 'b', dirty: true),
    ]);
    model.select('b.dart');
    expect(model.close('b.dart'), isFalse);
    expect(model.close('b.dart', discardDirty: true), isTrue);
    expect(model.active?.path, 'a.dart');
  });

  test('previews and applies replacements across tabs', () {
    final model = WorkspaceFileModel([
      const WorkspaceTab(path: 'a.dart', content: 'Foo foo'),
      const WorkspaceTab(path: 'b.dart', content: 'none'),
    ]);
    final changes = model.previewReplace('foo', 'bar', caseSensitive: false);
    expect(changes.single.count, 2);
    expect(changes.single.after, 'bar bar');
    model.apply(changes);
    expect(model.tabs.first.content, 'bar bar');
    expect(model.tabs.first.dirty, isTrue);
  });
}
