import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_server_lifecycle.dart';

void main() {
  test('starts only after installation and stops after idle timeout', () {
    final lifecycle = LanguageServerLifecycle(serverId: 'dart');
    final policy = const LanguageServerIdlePolicy(
      idleTimeout: Duration(minutes: 5),
    );
    final start = DateTime.utc(2026, 1, 1);
    lifecycle.markInstalled();
    lifecycle.start(start);
    lifecycle.markRunning(start);
    expect(
      lifecycle.evaluateIdle(start.add(const Duration(minutes: 4, seconds: 59)), policy),
      isFalse,
    );
    expect(
      lifecycle.evaluateIdle(start.add(const Duration(minutes: 5)), policy),
      isTrue,
    );
    expect(lifecycle.state, LanguageServerState.stopping);
  });

  test('stops when memory limit is reached and ignores unsupported states', () {
    final lifecycle = LanguageServerLifecycle(serverId: 'typescript');
    final policy = const LanguageServerIdlePolicy(memoryLimitBytes: 100);
    final now = DateTime.utc(2026, 1, 1);
    expect(lifecycle.evaluateIdle(now, policy), isFalse);
    lifecycle.markInstalled();
    lifecycle.start(now);
    lifecycle.markRunning(now);
    lifecycle.memoryBytes = 100;
    expect(lifecycle.evaluateIdle(now, policy), isTrue);
  });
}
