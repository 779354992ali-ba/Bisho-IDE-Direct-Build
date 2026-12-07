import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_run_target_resolver.dart';

void main() {
  const root = 'saf://project';
  ProjectRunFile file(String name, {String? parent}) => ProjectRunFile(
    name: name,
    uri: '$root/$name',
    parentUri: parent ?? root,
  );

  group('ProjectRunTargetResolver', () {
    test('recognizes Flutter only from the root pubspec manifest', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('main.dart'), file('pubspec.yaml')],
        pubspecContent: 'dependencies:\n  flutter:\n    sdk: flutter\n',
      );
      expect(result.kind, ProjectRunTargetKind.flutter);
    });

    test('does not classify a plain Dart package as Flutter from its flutter section', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('pubspec.yaml'), file('main.dart')],
        pubspecContent: 'name: sample\nflutter:\n  uses-material-design: true\n',
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
    });

    test('prefers the root web index over nested documentation HTML', () {
      final index = file('index.html');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [
          file('guide.html', parent: '$root/docs'),
          index,
          file('main.py'),
        ],
      );
      expect(result.kind, ProjectRunTargetKind.web);
      expect(result.entry?.uri, index.uri);
    });

    test('uses the active Python file when no conventional entrypoint exists', () {
      final active = file('worker.py', parent: '$root/src');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [active, file('README.md')],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, active.uri);
    });

    test('keeps the active Python file ahead of nested conventional examples', () {
      final active = file('worker.py');
      final nestedExample = file('main.py', parent: '$root/examples');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nestedExample, active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, active.uri);
    });

    test('prefers conventional Python entrypoint over unrelated source files', () {
      final main = file('main.py', parent: '$root/src');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('helper.py'), main],
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, main.uri);
    });

    test('prefers a root Python entrypoint over a nested one', () {
      final nested = file('main.py', parent: '$root/src');
      final rootMain = file('app.py');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nested, rootMain],
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, rootMain.uri);
    });

    test('prefers a root language entrypoint over nested examples', () {
      final nested = file('main.js', parent: '$root/examples');
      final rootMain = file('server.js');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nested, rootMain],
      );
      expect(result.kind, ProjectRunTargetKind.language);
      expect(result.entry?.uri, rootMain.uri);
    });

    test('routes the active JavaScript file to the WebView runner, not Node', () {
      final active = file('worker.js');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('main.go'), active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.webCode);
      expect(result.entry?.uri, active.uri);
    });

    test('uses a conventional root JavaScript entrypoint when no file is active', () {
      final entry = file('main.js');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('README.md'), entry],
      );
      expect(result.kind, ProjectRunTargetKind.webCode);
      expect(result.entry?.uri, entry.uri);
    });

    test('uses the active supported language file before fallback discovery', () {
      final active = file('worker.go');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('main.js'), active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.language);
      expect(result.entry?.uri, active.uri);
    });

    test('does not treat a file with unknown parent as a root entry', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [
          const ProjectRunFile(
            name: 'index.html',
            uri: 'saf://orphan/index.html',
            parentUri: null,
          ),
        ],
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
    });

    test('does not mistake nested pubspec or unsupported files for a project', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [
          file('pubspec.yaml', parent: '$root/example'),
          file('main.dart'),
        ],
        pubspecContent: null,
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
      expect(result.entry, isNull);
    });
  });
}
