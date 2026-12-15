import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/debug_session_model.dart';

void main() {
  test('classifies runtime logs and extracts source locations', () {
    final model = DebugSessionModel();
    model.appendLog('WARN lib/main.dart:12:4: deprecated API');
    model.appendLog('ERROR lib/app.dart:9:2: failed');
    model.appendLog('OUT build complete');

    final messages = model.snapshot.messages;
    expect(messages[0].level, DebugMessageLevel.warning);
    expect(messages[0].location?.line, 12);
    expect(messages[1].level, DebugMessageLevel.error);
    expect(messages[2].level, DebugMessageLevel.output);
  });

  test('does not claim pause or breakpoints when unsupported', () {
    final model = DebugSessionModel();
    model.start();
    model.pause();
    expect(model.snapshot.state, DebugSessionState.running);
    expect(model.toggleBreakpoint(
      const DebugLocation(path: 'lib/main.dart', line: 4),
    ), isFalse);
    expect(model.snapshot.breakpoints, isEmpty);
  });

  test('supports breakpoint lifecycle when capability is available', () {
    final model = DebugSessionModel(supportsBreakpoints: true);
    final location = const DebugLocation(path: 'lib/main.dart', line: 4);
    expect(model.toggleBreakpoint(location), isTrue);
    model.start();
    model.pause();
    expect(model.snapshot.state, DebugSessionState.paused);
    model.resume();
    expect(model.snapshot.state, DebugSessionState.running);
    expect(model.toggleBreakpoint(location), isFalse);
  });
}
