import 'dart:convert';

class ProjectTemplate {
  const ProjectTemplate({
    required this.id, required this.title, required this.description,
    required this.category, required this.version, required this.files,
    this.tags = const <String>[], this.minimumAppVersion = '1.0.0', this.offline = true,
  });
  final String id, title, description, category, minimumAppVersion;
  final int version;
  final Map<String, String> files;
  final List<String> tags;
  final bool offline;
  int get totalBytes => utf8.encode(files.values.join()).length;

  factory ProjectTemplate.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    if (rawFiles is! Map) throw const FormatException('ملفات القالب غير صالحة.');
    return ProjectTemplate(
      id: json['id']?.toString() ?? '', title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '', category: json['category']?.toString() ?? '',
      version: (json['version'] as num?)?.toInt() ?? 0,
      minimumAppVersion: json['minimumAppVersion']?.toString() ?? '1.0.0',
      offline: json['offline'] != false,
      tags: (json['tags'] as List? ?? const []).map((e) => e.toString()).toList(),
      files: rawFiles.map((key, value) => MapEntry(key.toString(), value.toString())),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id, 'title': title, 'description': description, 'category': category,
    'version': version, 'minimumAppVersion': minimumAppVersion,
    'offline': offline, 'tags': tags, 'files': files,
  };
}

class ProjectTemplateMarketplace {
  const ProjectTemplateMarketplace({this.maxFiles = 2000, this.maxBytes = 32 * 1024 * 1024});
  final int maxFiles, maxBytes;

  List<ProjectTemplate> search(Iterable<ProjectTemplate> templates, {
    String query = '', String? category, bool offlineOnly = false, String? appVersion,
  }) {
    final q = query.trim().toLowerCase();
    return List.unmodifiable(templates.where((item) {
      if (category != null && item.category != category) return false;
      if (offlineOnly && !item.offline) return false;
      if (appVersion != null && !isCompatible(item, appVersion)) return false;
      return q.isEmpty || <String>[item.title, item.description, item.category, ...item.tags]
          .join(' ').toLowerCase().contains(q);
    }));
  }

  bool isCompatible(ProjectTemplate template, String appVersion) {
    final minimum = _parseVersion(template.minimumAppVersion);
    final current = _parseVersion(appVersion);
    if (minimum == null || current == null) return false;
    for (var i = 0; i < 3; i++) {
      if (current[i] > minimum[i]) return true;
      if (current[i] < minimum[i]) return false;
    }
    return true;
  }

  void validate(ProjectTemplate template) {
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{1,79}$').hasMatch(template.id)) {
      throw const FormatException('معرّف القالب غير صالح.');
    }
    if (template.title.trim().isEmpty || template.category.trim().isEmpty || template.version < 1 ||
        _parseVersion(template.minimumAppVersion) == null) {
      throw const FormatException('بيانات القالب الأساسية أو إصدار التطبيق غير صالحة.');
    }
    if (template.files.isEmpty || template.files.length > maxFiles) {
      throw const FormatException('عدد ملفات القالب غير مسموح.');
    }
    var bytes = 0;
    for (final entry in template.files.entries) {
      _validateRelativePath(entry.key);
      bytes += utf8.encode(entry.value).length;
      if (bytes > maxBytes) throw const FormatException('حجم القالب يتجاوز الحد المسموح.');
    }
  }

  String exportTemplate(ProjectTemplate template) {
    validate(template);
    return jsonEncode({'format': 'bisho-project-template', 'schemaVersion': 1, 'template': template.toJson()});
  }

  ProjectTemplate importTemplate(String source) {
    if (utf8.encode(source).length > maxBytes * 2) {
      throw const FormatException('ملف القالب أكبر من الحد المسموح.');
    }
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['format'] != 'bisho-project-template' ||
        decoded['schemaVersion'] != 1 || decoded['template'] is! Map) {
      throw const FormatException('صيغة ملف القالب غير مدعومة.');
    }
    final template = ProjectTemplate.fromJson(Map<String, dynamic>.from(decoded['template'] as Map));
    validate(template);
    return template;
  }

  List<int>? _parseVersion(String raw) {
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+[0-9A-Za-z.-]+)?$').firstMatch(raw);
    if (match == null) return null;
    return [int.parse(match.group(1)!), int.parse(match.group(2)!), int.parse(match.group(3)!)];
  }

  void _validateRelativePath(String raw) {
    final path = raw.replaceAll(r'\', '/');
    if (path.isEmpty || path.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(path) || path.contains('\u0000')) {
      throw FormatException('مسار قالب غير آمن: $raw');
    }
    if (path.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw FormatException('مسار قالب غير آمن: $raw');
    }
  }
}
