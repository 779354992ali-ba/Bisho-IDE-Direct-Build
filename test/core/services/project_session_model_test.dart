import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_session_model.dart';

void main() {
  test('tracks files, target and dirty close protection', () {
    final session = ProjectSession(projectId: 'demo', rootPath: '/workspace/demo');
    expect(session.openFile('lib/main.dart'), isTrue);
    expect(session.openFile('lib/main.dart'), isFalse);
    expect(session.activeFile, 'lib/main.dart');
    session.setBuildTarget('android-arm64');
    session.markDirty();
    expect(session.closeFile('lib/main.dart'), isFalse);
    expect(session.closeFile('lib/main.dart', discardChanges: true), isTrue);
    expect(session.hasUnsavedChanges, isFalse);
    expect(session.buildTarget, 'android-arm64');
  });
}
