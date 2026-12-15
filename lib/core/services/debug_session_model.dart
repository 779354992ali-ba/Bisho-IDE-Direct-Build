enum DebugSessionState { idle, running, paused, stopped, failed }

enum DebugMessageLevel { info, warning, error, output }

class DebugLocation {
  const DebugLocation({required this.path, required this.line, this.column = 1});
  final String path;
  final int line;
  final int column;
}

class DebugMessage {
  const DebugMessage({
    required this.level,
    required this.text,
    this.location,
  });
  final DebugMessageLevel level;
  final String text;
  final DebugLocation? location;
}

class DebugBreakpoint {
  const DebugBreakpoint({
    required this.location,
    this.enabled = true,
  });
  final DebugLocation location;
  final bool enabled;

  DebugBreakpoint copyWith({bool? enabled}) =>
      DebugBreakpoint(location: location, enabled: enabled ?? this.enabled);
}

class DebugSessionSnapshot {
  const DebugSessionSnapshot({
    required this.state,
    required this.messages,
    required this.breakpoints,
  });

  final DebugSessionState state;
  final List<DebugMessage> messages;
  final List<DebugBreakpoint> breakpoints;
}

class DebugSessionModel {
  DebugSessionModel({this.supportsBreakpoints = false});

  final bool supportsBreakpoints;
  DebugSessionState _state = DebugSessionState.idle;
  final List<DebugMessage> _messages = <DebugMessage>[];
  final List<DebugBreakpoint> _breakpoints = <DebugBreakpoint>[];

  DebugSessionSnapshot get snapshot => DebugSessionSnapshot(
        state: _state,
        messages: List.unmodifiable(_messages),
        breakpoints: List.unmodifiable(_breakpoints),
      );

  void start() {
    if (_state == DebugSessionState.running) return;
    _state = DebugSessionState.running;
  }

  void pause() {
    if (_state == DebugSessionState.running && supportsBreakpoints) {
      _state = DebugSessionState.paused;
    }
  }

  void resume() {
    if (_state == DebugSessionState.paused && supportsBreakpoints) {
      _state = DebugSessionState.running;
    }
  }

  void stop() => _state = DebugSessionState.stopped;

  void fail(String message) {
    _messages.add(DebugMessage(level: DebugMessageLevel.error, text: message));
    _state = DebugSessionState.failed;
  }

  void appendLog(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    final match = RegExp(r'^(ERROR|WARN|WARNING|INFO|OUT)\s*:?\s*(.*)$',
            caseSensitive: false)
        .firstMatch(trimmed);
    final tag = match?.group(1)?.toUpperCase();
    final text = match?.group(2)?.trim() ?? trimmed;
    final level = switch (tag) {
      'ERROR' => DebugMessageLevel.error,
      'WARN' || 'WARNING' => DebugMessageLevel.warning,
      'OUT' => DebugMessageLevel.output,
      _ => DebugMessageLevel.info,
    };
    final locationMatch =
        RegExp(r'^(.+?):(\d+)(?::(\d+))?(?::\s|$)').firstMatch(text);
    final location = locationMatch == null
        ? null
        : DebugLocation(
            path: locationMatch.group(1)!.trim(),
            line: int.parse(locationMatch.group(2)!),
            column: int.tryParse(locationMatch.group(3) ?? '1') ?? 1,
          );
    _messages.add(DebugMessage(
      level: level,
      text: text,
      location: location,
    ));
  }

  bool toggleBreakpoint(DebugLocation location) {
    if (!supportsBreakpoints) return false;
    final index = _breakpoints.indexWhere((item) =>
        item.location.path == location.path &&
        item.location.line == location.line &&
        item.location.column == location.column);
    if (index >= 0) {
      _breakpoints.removeAt(index);
      return false;
    }
    _breakpoints.add(DebugBreakpoint(location: location));
    return true;
  }
}
