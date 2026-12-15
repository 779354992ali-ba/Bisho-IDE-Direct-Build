class GitCommitPlan {
  GitCommitPlan({
    required Iterable<String> files,
    this.message = '',
  }) : files = List.unmodifiable(files.toSet());

  final List<String> files;
  final String message;

  static const _blocked = <String>[
    'proot', 'rootfs', 'runtime_packs', 'runtime-pack', 'compiler',
  ];

  List<String> validate() {
    final errors = <String>[];
    if (files.isEmpty) errors.add('at least one file is required');
    if (message.trim().isEmpty) errors.add('commit message is required');
    for (final path in files) {
      final normalized = path.toLowerCase().replaceAll('\\', '/');
      if (normalized == 'main' || normalized.startsWith('main/')) {
        errors.add('$path: main branch metadata is protected');
      }
      if (_blocked.any(normalized.contains)) {
        errors.add('$path: protected execution files cannot be committed by this plan');
      }
    }
    return List.unmodifiable(errors);
  }

  bool get isValid => validate().isEmpty;
}
