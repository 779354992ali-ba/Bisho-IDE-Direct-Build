import 'dart:convert';

import 'package:xml/xml.dart';

class EditorFormatResult {
  const EditorFormatResult({
    required this.text,
    required this.changed,
    required this.message,
    required this.usedLanguageFormatter,
  });

  final String text;
  final bool changed;
  final String message;
  final bool usedLanguageFormatter;
}

/// Safe one-tap formatting. Structured parsers are used where the IDE has a
/// real parser; other languages receive whitespace-only cleanup rather than
/// risky heuristic re-indentation that could change program behavior.
class EditorCodeFormatter {
  const EditorCodeFormatter._();

  static EditorFormatResult format(String source, String language) {
    final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    var formatted = normalized;
    var structured = false;
    var message = 'تم تنظيف المسافات ونهايات الأسطر فقط؛ لا يتوفر منسّق لغوي كامل لهذه اللغة حالياً.';

    try {
      switch (language.toLowerCase()) {
        case 'json':
          formatted = const JsonEncoder.withIndent('  ').convert(jsonDecode(normalized));
          structured = true;
          message = 'تم تنسيق JSON والتحقق من صحته.';
          break;
        case 'xml':
          formatted = XmlDocument.parse(normalized).toXmlString(pretty: true, indent: '  ');
          structured = true;
          message = 'تم تنسيق XML والتحقق من بنيته.';
          break;
        default:
          formatted = _cleanWhitespace(normalized);
      }
    } on FormatException catch (error) {
      return EditorFormatResult(
        text: source,
        changed: false,
        message: 'تعذر التنسيق: \${error.message}',
        usedLanguageFormatter: false,
      );
    } on XmlException catch (error) {
      return EditorFormatResult(
        text: source,
        changed: false,
        message: 'تعذر تنسيق XML: \$error',
        usedLanguageFormatter: false,
      );
    } catch (error) {
      return EditorFormatResult(
        text: source,
        changed: false,
        message: 'تعذر التنسيق بأمان: \$error',
        usedLanguageFormatter: false,
      );
    }

    return EditorFormatResult(
      text: formatted,
      changed: formatted != source,
      message: formatted == source ? 'الكود منسق بالفعل.' : message,
      usedLanguageFormatter: structured,
    );
  }

  static String _cleanWhitespace(String source) {
    final lines = source.split('\n')
        .map((line) => line.replaceFirst(RegExp(r'[ \t]+$'), ''))
        .toList();
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    if (lines.isEmpty) return '';
    return '\${lines.join('\n')}\n';
  }

  /// Keeps the caret on the same logical line/column after formatting.
  static int mapOffsetByLineColumn(String before, String after, int offset) {
    final safe = offset.clamp(0, before.length).toInt();
    final prefix = before.substring(0, safe);
    final line = '\n'.allMatches(prefix).length;
    final previousNewline = prefix.lastIndexOf('\n');
    final column = safe - previousNewline - 1;
    final lines = after.split('\n');
    if (line >= lines.length) return after.length;
    final targetColumn = column.clamp(0, lines[line].length).toInt();
    var targetOffset = 0;
    for (var i = 0; i < line; i++) {
      targetOffset += lines[i].length + 1;
    }
    return (targetOffset + targetColumn).clamp(0, after.length).toInt();
  }
}
