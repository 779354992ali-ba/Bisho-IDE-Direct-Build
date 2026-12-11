/// Parses Bisho's project-terminal command line.
///
/// Whitespace separates arguments outside quotes. Double-quoted strings support
/// shell-like newline, carriage-return, tab, quote and backslash escapes.
/// Single-quoted strings preserve backslashes so Windows paths remain usable.
List<String> parseBishoTerminalCommand(String input) {
  final result = <String>[];
  final buffer = StringBuffer();
  String? quote;
  var escaped = false;
  var tokenStarted = false;

  for (final rune in input.runes) {
    final char = String.fromCharCode(rune);
    if (escaped) {
      if (quote == '"') {
        switch (char) {
          case 'n':
            buffer.write('\n');
            break;
          case 'r':
            buffer.write('\r');
            break;
          case 't':
            buffer.write('\t');
            break;
          case '\\':
            buffer.write('\\');
            break;
          case '"':
            buffer.write('"');
            break;
          default:
            buffer
              ..write('\\')
              ..write(char);
        }
      } else {
        buffer
          ..write('\\')
          ..write(char);
      }
      escaped = false;
      tokenStarted = true;
      continue;
    }
    if (char == '\\' && quote != null) {
      escaped = true;
      continue;
    }
    if (quote != null) {
      if (char == quote) {
        quote = null;
      } else {
        buffer.write(char);
      }
      tokenStarted = true;
      continue;
    }
    if (char == '"' || char == "'") {
      quote = char;
      tokenStarted = true;
    } else if (RegExp(r'\s').hasMatch(char)) {
      if (tokenStarted) {
        result.add(buffer.toString());
        buffer.clear();
        tokenStarted = false;
      }
    } else {
      buffer.write(char);
      tokenStarted = true;
    }
  }
  if (quote != null) throw const FormatException('علامة اقتباس غير مغلقة.');
  if (escaped) buffer.write('\\');
  if (tokenStarted) result.add(buffer.toString());
  return result;
}
