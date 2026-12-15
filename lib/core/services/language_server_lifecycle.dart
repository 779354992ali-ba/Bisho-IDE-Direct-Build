enum LanguageServerState { unavailable, installed, starting, running, stopping, stopped, failed }

class LanguageServerIdlePolicy {
  const LanguageServerIdlePolicy({
    this.idleTimeout = const Duration(minutes: 5),
    this.memoryLimitBytes = 256 * 1024 * 1024,
  });

  final Duration idleTimeout;
  final int memoryLimitBytes;

  bool shouldStop({
    required DateTime now,
    required DateTime lastActivity,
    required int? memoryBytes,
  }) {
    if (memoryBytes != null && memoryBytes >= memoryLimitBytes) return true;
    return now.difference(lastActivity) >= idleTimeout;
  }
}

class LanguageServerLifecycle {
  LanguageServerLifecycle({
    required this.serverId,
    this.state = LanguageServerState.unavailable,
  });

  final String serverId;
  LanguageServerState state;
  DateTime? lastActivity;
  int? memoryBytes;

  void markInstalled() => state = LanguageServerState.installed;
  void start(DateTime now) {
    if (state != LanguageServerState.installed &&
        state != LanguageServerState.stopped) {
      return;
    }
    state = LanguageServerState.starting;
    lastActivity = now;
  }

  void markRunning(DateTime now) {
    if (state == LanguageServerState.starting) state = LanguageServerState.running;
    touch(now);
  }

  void touch(DateTime now) {
    lastActivity = now;
  }

  bool evaluateIdle(DateTime now, LanguageServerIdlePolicy policy) {
    if (state != LanguageServerState.running || lastActivity == null) return false;
    if (!policy.shouldStop(
      now: now,
      lastActivity: lastActivity!,
      memoryBytes: memoryBytes,
    )) {
      return false;
    }
    state = LanguageServerState.stopping;
    return true;
  }

  void markStopped() => state = LanguageServerState.stopped;
  void markFailed() => state = LanguageServerState.failed;
}
