import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_generation_applier.dart';
import 'package:bisho_ide/core/services/project_generation_plan.dart';

void main() {
  test('requires confirmation and writes approved files', () async {
    const plan = ProjectGenerationPlan(
      summary: 'demo',
      files: [GeneratedProjectFile(path: 'lib/main.dart', content: 'main')],
    );
    final written = <String, String>{};
    final applier = const ProjectGenerationApplier();
    expect(
      () => applier.apply(
        plan,
        read: (path) async => written[path],
        delete: (path) async => written.remove(path),
        write: (path, content) async => written[path] = content,
      ),
      throwsStateError,
    );
    final paths = await applier.apply(
      plan,
      confirmed: true,
      read: (path) async => written[path],
      delete: (path) async => written.remove(path),
      write: (path, content) async => written[path] = content,
    );
    expect(paths, ['lib/main.dart']);
    expect(written['lib/main.dart'], 'main');
  });

  test('blocks overwrite unless explicitly allowed', () async {
    const plan = ProjectGenerationPlan(
      summary: 'demo',
      files: [GeneratedProjectFile(path: 'lib/main.dart', content: 'new')],
    );
    expect(
      () => const ProjectGenerationApplier().apply(
        plan,
        confirmed: true,
        existingPaths: {'lib/main.dart'},
        read: (_) async => 'old',
        delete: (_) async {},
        write: (_, __) async {},
      ),
      throwsStateError,
    );
  });

  test('restores overwritten files and removes created files on write failure',
      () async {
    const plan = ProjectGenerationPlan(
      summary: 'transaction',
      files: [
        GeneratedProjectFile(path: 'lib/old.dart', content: 'replacement'),
        GeneratedProjectFile(path: 'lib/new.dart', content: 'new file'),
      ],
    );
    final files = <String, String>{'lib/old.dart': 'original'};
    var writeCount = 0;

    await expectLater(
      const ProjectGenerationApplier().apply(
        plan,
        confirmed: true,
        existingPaths: {'lib/old.dart'},
        read: (path) async => files[path],
        delete: (path) async => files.remove(path),
        write: (path, content) async {
          writeCount++;
          if (path == 'lib/new.dart') {
            // Simulate a partially-created file followed by an I/O failure.
            files[path] = 'partial';
            throw StateError('simulated disk failure');
          }
          files[path] = content;
        },
        allowOverwrite: true,
      ),
      throwsStateError,
    );

    expect(files, {'lib/old.dart': 'original'});
    expect(writeCount, 3); // first write, failed write, restoration
  });

  test('does not write if an existing file cannot be snapshotted', () async {
    const plan = ProjectGenerationPlan(
      summary: 'unsafe snapshot',
      files: [GeneratedProjectFile(path: 'lib/main.dart', content: 'new')],
    );
    var writes = 0;
    await expectLater(
      const ProjectGenerationApplier().apply(
        plan,
        confirmed: true,
        existingPaths: {'lib/main.dart'},
        read: (_) async => null,
        delete: (_) async {},
        write: (_, __) async => writes++,
        allowOverwrite: true,
      ),
      throwsStateError,
    );
    expect(writes, 0);
  });
}
