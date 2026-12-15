import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/on_demand_language_server_client.dart';

void main() {
  group('LSP workspace edit handler', () {
    test('rejects edits when no persistence handler is configured', () async {
      final client = OnDemandLanguageServerClient();
      final result = await client.applyWorkspaceEdit(<String, Object?>{
        'edit': <String, Object?>{'changes': <String, Object?>{}},
      });
      expect(result['applied'], isFalse);
      expect(client.canApplyWorkspaceEdits, isFalse);
      await client.dispose();
    });

    test('reports success only after the editor handler confirms persistence', () async {
      final client = OnDemandLanguageServerClient();
      var received = false;
      client.workspaceEditHandler = (edit) async {
        received = edit.containsKey('changes');
        return received;
      };
      final result = await client.applyWorkspaceEdit(<String, Object?>{
        'edit': <String, Object?>{'changes': <String, Object?>{'file:///a.dart': []}},
      });
      expect(client.canApplyWorkspaceEdits, isTrue);
      expect(received, isTrue);
      expect(result['applied'], isTrue);
      await client.dispose();
    });

    test('converts persistence errors into a rejected edit response', () async {
      final client = OnDemandLanguageServerClient();
      client.workspaceEditHandler = (_) async => throw StateError('rollback failed');
      final result = await client.applyWorkspaceEdit(<String, Object?>{
        'edit': <String, Object?>{'changes': <String, Object?>{}},
      });
      expect(result['applied'], isFalse);
      expect(result['failureReason'], contains('rollback failed'));
      await client.dispose();
    });
  });

  group('LspMessageFramer', () {
    test('encodes UTF-8 byte length rather than character count', () {
      final frame = LspMessageFramer.encode(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'window/logMessage',
        'params': <String, Object?>{'message': 'مرحبا'},
      });
      final text = ascii.decode(frame, allowInvalid: true);
      final headerEnd = text.indexOf('\r\n\r\n');
      final header = text.substring(0, headerEnd);
      final bodyBytes = frame.sublist(headerEnd + 4);
      expect(header, contains('Content-Length: ${bodyBytes.length}'));
      expect(jsonDecode(utf8.decode(bodyBytes))['params']['message'], 'مرحبا');
    });

    test('decodes partial and concatenated JSON-RPC frames', () {
      final first = LspMessageFramer.encode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'result': <String, Object?>{'capabilities': <String, Object?>{}},
      });
      final second = LspMessageFramer.encode(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'textDocument/publishDiagnostics',
        'params': <String, Object?>{'diagnostics': <Object>[]},
      });
      final decoder = LspMessageFramer();
      expect(decoder.add(first.sublist(0, 9)), isEmpty);
      expect(decoder.add(<int>[...first.sublist(9), ...second]), hasLength(2));
    });

    test('rejects duplicate Content-Length headers', () {
      final decoder = LspMessageFramer();
      final frame = ascii.encode(
        'Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}',
      );
      expect(() => decoder.add(frame), throwsFormatException);
    });

    test('clears a malformed frame before accepting the next valid frame', () {
      final decoder = LspMessageFramer();
      final malformed = ascii.encode('Content-Length: 1\r\n\r\n{');
      expect(() => decoder.add(malformed), throwsFormatException);

      final valid = LspMessageFramer.encode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 7,
        'result': true,
      });
      expect(decoder.add(valid).single['id'], 7);
    });

    test('requires a positive maximum message size', () {
      expect(
        () => LspMessageFramer(maxMessageBytes: 0),
        throwsArgumentError,
      );
    });

    test('rejects frames larger than configured safety limit', () {
      final decoder = LspMessageFramer(maxMessageBytes: 8);
      final frame = ascii.encode('Content-Length: 9\r\n\r\n123456789');
      expect(() => decoder.add(frame), throwsFormatException);
    });
  });
}
