import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/workspace_restore_decoder.dart';

void main() {
  group('WorkspaceRestoreDecoder', () {
    test('decodes saved tab records', () async {
      final records = await WorkspaceRestoreDecoder.decode(
        jsonEncode([
          {'fileName': 'main.dart', 'language': 'Dart', 'code': 'void main() {}'},
        ]),
      );

      expect(records, hasLength(1));
      expect(records.single['fileName'], 'main.dart');
      expect(records.single['code'], 'void main() {}');
    });

    test('moves large saved snapshots through the isolate decoder', () async {
      final largeCode = List<String>.filled(70000, 'x').join();
      final records = await WorkspaceRestoreDecoder.decode(
        jsonEncode([
          {'fileName': 'large.dart', 'code': largeCode},
        ]),
      );

      expect(records.single['code'], largeCode);
    });

    test('rejects invalid saved workspace shapes', () async {
      await expectLater(
        WorkspaceRestoreDecoder.decode('{"fileName":"main.dart"}'),
        throwsFormatException,
      );
    });
  });
}
