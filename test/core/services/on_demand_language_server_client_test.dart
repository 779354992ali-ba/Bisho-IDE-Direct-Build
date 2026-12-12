import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/on_demand_language_server_client.dart';

void main() {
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

    test('rejects frames larger than configured safety limit', () {
      final decoder = LspMessageFramer(maxMessageBytes: 8);
      final frame = ascii.encode('Content-Length: 9\r\n\r\n123456789');
      expect(() => decoder.add(frame), throwsFormatException);
    });
  });
}
