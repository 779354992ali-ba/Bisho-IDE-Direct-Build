/// Splits the Flutter source produced by the Visual Designer into a
/// conventional main library and one part file per screen.
class VisualFlutterProjectLayout {
  const VisualFlutterProjectLayout();

  Map<String, String> split(String source, List<int> screenIds) {
    if (screenIds.isEmpty) {
      throw const FormatException('A Flutter export needs at least one screen.');
    }
    final markers = <int>[];
    for (final id in screenIds) {
      final marker = 'class VisualScreen$id extends StatefulWidget';
      final index = source.indexOf(marker);
      if (index < 0 || source.indexOf(marker, index + marker.length) >= 0) {
        throw FormatException('Missing or duplicate generated screen class: $id');
      }
      markers.add(index);
    }
    if (markers.toSet().length != markers.length) {
      throw const FormatException('Screen ids must be unique.');
    }
    final ordered = List<int>.from(markers)..sort();
    final mainEntry = source.indexOf('Future<void> main() async {');
    if (mainEntry < 0 || ordered.first < mainEntry) {
      throw const FormatException('Generated Flutter entry point is malformed.');
    }
    final directives = screenIds
        .map((id) => "part 'screens/visual_screen_$id.dart';")
        .join('\n');
    final mainSource = source.substring(0, mainEntry) +
        directives + '\n\n' + source.substring(mainEntry, ordered.first);
    final files = <String, String>{'lib/main.dart': mainSource};
    for (var i = 0; i < ordered.length; i++) {
      final start = ordered[i];
      final end = i + 1 < ordered.length ? ordered[i + 1] : source.length;
      final id = screenIds[markers.indexOf(start)];
      files['lib/screens/visual_screen_$id.dart'] =
          "part of '../main.dart';\n\n" + source.substring(start, end).trim() + '\n';
    }
    return Map.unmodifiable(files);
  }
}
