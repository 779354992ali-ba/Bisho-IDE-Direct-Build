enum AssistantActionKind { explain, fix, refactor, secure }

class AssistantAction {
  const AssistantAction({
    required this.id,
    required this.kind,
    required this.title,
    required this.description,
    required this.filePath,
    this.startLine,
    this.endLine,
    this.replacement,
    this.confidence = 0,
  });

  final String id;
  final AssistantActionKind kind;
  final String title;
  final String description;
  final String filePath;
  final int? startLine;
  final int? endLine;
  final String? replacement;
  final double confidence;

  bool get canApply =>
      replacement != null && startLine != null && endLine != null &&
      startLine! > 0 && endLine! >= startLine!;
}

class AssistantActionPlan {
  const AssistantActionPlan(Iterable<AssistantAction> actions)
      : actions = List.unmodifiable(actions);

  final List<AssistantAction> actions;

  List<AssistantAction> forFile(String path) =>
      actions.where((action) => action.filePath == path).toList(growable: false);

  List<AssistantAction> applicable({double minimumConfidence = 0.7}) =>
      actions.where((action) =>
          action.canApply && action.confidence >= minimumConfidence).toList(growable: false);
}
