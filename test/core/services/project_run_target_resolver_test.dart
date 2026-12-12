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
    test('detects Flutter from the root Flutter dependency manifest', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('pubspec.yaml'), file('main.dart')],
        pubspecContent: 'dependencies:\n  flutter:\n    sdk: flutter\n',
      );
      expect(result.kind, ProjectRunTargetKind.flutter);
    });

    test('detects Flutter dependencies with valid inline YAML comments', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('pubspec.yaml'), file('main.dart')],
        pubspecContent:
            'dependencies:\n  flutter: # Flutter SDK dependency\n    sdk: flutter # use the installed SDK\n',
      );
      expect(result.kind, ProjectRunTargetKind.flutter);
    });

    test('does not classify a plain Dart package as Flutter', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('pubspec.yaml'), file('main.dart')],
        pubspecContent: 'name: sample\nflutter:\n  uses-material-design: true\n',
      );
      expect(result.kind, ProjectRunTargetKind.language);
      expect(result.runtimeId, 'dart');
      expect(result.entry?.name, 'main.dart');
    });

    test('prefers root web index over nested documentation pages', () {
      final index = file('index.html');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('guide.html', parent: '$root/docs'), index, file('main.py')],
      );
      expect(result.kind, ProjectRunTargetKind.web);
      expect(result.entry?.uri, index.uri);
    });

    test('does not select a nested HTML file as a root project entry', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('docs.html', parent: '$root/docs')],
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
    });


    test('prefers the active Python file over a root web entry when requested', () {
      final index = file('index.html');
      final active = file('worker.py');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [index, active],
        activeFileUri: active.uri,
        preferActiveFile: true,
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, active.uri);
    });

    test('keeps Flutter project routing ahead of active-file preference', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('pubspec.yaml'), file('worker.py')],
        activeFileUri: file('worker.py').uri,
        pubspecContent: 'dependencies:\n  flutter:\n    sdk: flutter\n',
        preferActiveFile: true,
      );
      expect(result.kind, ProjectRunTargetKind.flutter);
    });


    test('rejects active-file routing when the file is outside the project', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('index.html')],
        activeFileUri: 'saf://outside/worker.py',
        preferActiveFile: true,
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
      expect(result.message, contains('ليس داخل مجلد المشروع'));
    });

    test('uses active HTML only when it belongs to the project', () {
      final active = file('page.html', parent: '$root/pages');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.web);
      expect(result.entry?.uri, active.uri);
    });

    test('uses active Python file when no conventional entry exists', () {
      final active = file('worker.py', parent: '$root/src');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [active, file('README.md')],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.python);
      expect(result.entry?.uri, active.uri);
    });

    test('prefers a root Python entry over nested examples', () {
      final nested = file('main.py', parent: '$root/examples');
      final rootMain = file('app.py');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nested, rootMain],
      );
      expect(result.entry?.uri, rootMain.uri);
    });


    test('prefers a root Python source over a nested example entry', () {
      final rootHelper = file('helper.py');
      final nestedMain = file('main.py', parent: '$root/examples');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nestedMain, rootHelper],
      );
      expect(result.entry?.uri, rootHelper.uri);
    });

    test('prefers a root native source over a nested conventional example', () {
      final rootWorker = file('worker.go');
      final nestedMain = file('Main.java', parent: '$root/examples');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nestedMain, rootWorker],
      );
      expect(result.entry?.uri, rootWorker.uri);
      expect(result.runtimeId, 'go');
    });

    test('prefers active Python file to a nested example entry', () {
      final active = file('worker.py');
      final nested = file('main.py', parent: '$root/examples');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [nested, active],
        activeFileUri: active.uri,
      );
      expect(result.entry?.uri, active.uri);
    });

    test('selects root JavaScript entry when no file is active', () {
      final entry = file('main.js');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('README.md'), entry],
      );
      expect(result.kind, ProjectRunTargetKind.webCode);
      expect(result.entry?.uri, entry.uri);
    });

    test('routes active JavaScript through WebView', () {
      final active = file('worker.js');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('main.go'), active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.webCode);
      expect(result.entry?.uri, active.uri);
    });


    test('uses a root JavaScript file even when it has no conventional name', () {
      final entry = file('client.mjs');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [entry],
      );
      expect(result.kind, ProjectRunTargetKind.webCode);
      expect(result.entry?.uri, entry.uri);
    });

    test('uses active supported language before fallback discovery', () {
      final active = file('worker.go');
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('Main.java'), active],
        activeFileUri: active.uri,
      );
      expect(result.kind, ProjectRunTargetKind.language);
      expect(result.runtimeId, 'go');
      expect(result.entry?.uri, active.uri);
    });

    test('maps supported language extensions to runtime ids', () {
      expect(ProjectRunTargetResolver.runtimeIdForFile('Main.java'), 'java');
      expect(ProjectRunTargetResolver.runtimeIdForFile('main.dart'), 'dart');
      expect(ProjectRunTargetResolver.runtimeIdForFile('main.cpp'), 'clang');
      expect(ProjectRunTargetResolver.runtimeIdForFile('main.go'), 'go');
    });

    test('ignores active files outside the selected project tree', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('README.md')],
        activeFileUri: 'saf://other/main.py',
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
    });

    test('does not treat an orphan file as a root entry', () {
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

    test('returns an actionable unsupported result for unknown projects', () {
      final result = ProjectRunTargetResolver.resolve(
        rootUri: root,
        files: [file('README.md')],
      );
      expect(result.kind, ProjectRunTargetKind.unsupported);
      expect(result.message, contains('نقطة تشغيل'));
    });
  });
}
