enum BuildStage { queued, resolving, compiling, packaging, verifying, completed, failed, cancelled }

class BuildStageEvent {
  const BuildStageEvent({
    required this.stage,
    required this.message,
    required this.timestamp,
  });

  final BuildStage stage;
  final String message;
  final DateTime timestamp;
}

class BuildArtifactInfo {
  const BuildArtifactInfo({
    required this.path,
    required this.packageName,
    required this.version,
    required this.versionCode,
    required this.sizeBytes,
    required this.sha256,
    required this.release,
  });

  final String path;
  final String packageName;
  final String version;
  final int versionCode;
  final int sizeBytes;
  final String sha256;
  final bool release;
}

class BuildStudioResult {
  const BuildStudioResult({
    required this.stage,
    required this.events,
    this.artifact,
    this.error,
  });

  final BuildStage stage;
  final List<BuildStageEvent> events;
  final BuildArtifactInfo? artifact;
  final String? error;

  bool get succeeded => stage == BuildStage.completed && artifact != null;
  bool get failed => stage == BuildStage.failed;
}

class BuildStudioLog {
  BuildStudioLog() : _events = <BuildStageEvent>[];

  final List<BuildStageEvent> _events;
  BuildStage _stage = BuildStage.queued;

  BuildStage get stage => _stage;
  List<BuildStageEvent> get events => List.unmodifiable(_events);

  void record(BuildStage stage, String message, {DateTime? at}) {
    _stage = stage;
    _events.add(BuildStageEvent(
      stage: stage,
      message: message.trim(),
      timestamp: at ?? DateTime.now(),
    ));
  }

  BuildStudioResult complete(BuildArtifactInfo artifact) {
    record(BuildStage.completed, 'Artifact verified');
    return BuildStudioResult(
      stage: _stage,
      events: events,
      artifact: artifact,
    );
  }

  BuildStudioResult fail(String message) {
    record(BuildStage.failed, message);
    return BuildStudioResult(
      stage: _stage,
      events: events,
      error: message,
    );
  }

  BuildStudioResult cancel() {
    record(BuildStage.cancelled, 'Build cancelled');
    return BuildStudioResult(stage: _stage, events: events);
  }
}
