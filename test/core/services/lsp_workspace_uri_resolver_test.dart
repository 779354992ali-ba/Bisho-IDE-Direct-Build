import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/lsp_workspace_uri_resolver.dart';

void main() {
  group('LspWorkspaceUriResolver', () {
    test('resolves a file URI under the staged project workspace', () {
      expect(
        LspWorkspaceUriResolver.relativePathFor(
          'file:///workspace/project/lib/src/main.dart',
        ),
        'lib/src/main.dart',
      );
    });

    test('preserves encoded spaces in project file names', () {
      expect(
        LspWorkspaceUriResolver.relativePathFor(
          'file:///workspace/project/lib/my%20file.dart',
        ),
        'lib/my file.dart',
      );
    });

    test('rejects external paths and other URI schemes', () {
      expect(
        LspWorkspaceUriResolver.relativePathFor('file:///tmp/outside.dart'),
        isNull,
      );
      expect(
        LspWorkspaceUriResolver.relativePathFor('content://provider/document/1'),
        isNull,
      );
    });

    test('rejects traversal and malformed relative paths', () {
      expect(
        LspWorkspaceUriResolver.relativePathFor(
          'file:///workspace/project/../outside.dart',
        ),
        isNull,
      );
      expect(
        LspWorkspaceUriResolver.relativePathFor(
          'file:///workspace/project/lib//main.dart',
        ),
        isNull,
      );
      expect(
        LspWorkspaceUriResolver.relativePathFor(
          'file:///workspace/project/',
        ),
        isNull,
      );
    });
  });
}
