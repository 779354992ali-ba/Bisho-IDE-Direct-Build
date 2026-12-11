import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/terminal/terminal_command_parser.dart';

void main() {
  group('parseBishoTerminalCommand', () {
    test('splits arguments and preserves spaces inside quotes', () {
      expect(
        parseBishoTerminalCommand('write file.txt "hello world"'),
        ['write', 'file.txt', 'hello world'],
      );
    });

    test('converts escaped newline, carriage return and tab in double quotes', () {
      expect(
        parseBishoTerminalCommand(r'write file.txt "first\nsecond\r\tend"'),
        ['write', 'file.txt', 'first\nsecond\r\tend'],
      );
    });

    test('supports escaped quote and backslash in double quotes', () {
      expect(
        parseBishoTerminalCommand(r'write file.txt "say \"hi\" \\ done"'),
        ['write', 'file.txt', 'say "hi" \\ done'],
      );
    });

    test('preserves backslashes in single-quoted strings', () {
      expect(
        parseBishoTerminalCommand(r"write file.txt 'C:\\project\\main.kt'"),
        ['write', 'file.txt', r'C:\\project\\main.kt'],
      );
    });

    test('rejects an unclosed quote', () {
      expect(
        () => parseBishoTerminalCommand('write file.txt "unfinished'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
