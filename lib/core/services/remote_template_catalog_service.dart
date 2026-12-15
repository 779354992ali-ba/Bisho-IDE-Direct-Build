import 'dart:convert';

import 'package:http/http.dart' as http;

import 'bundled_project_templates.dart';
import 'local_feature_store.dart';
import 'project_template_marketplace.dart';

class TemplateCatalogResult {
  const TemplateCatalogResult({required this.templates, required this.updatedFromNetwork});
  final List<ProjectTemplate> templates;
  final bool updatedFromNetwork;
}

class RemoteTemplateCatalogService {
  RemoteTemplateCatalogService({
    required this.store, http.Client? client,
    this.maxResponseBytes = 5 * 1024 * 1024,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final LocalFeatureStore store;
  final http.Client _client;
  final int maxResponseBytes;
  final Duration timeout;

  Future<TemplateCatalogResult> load({Uri? catalogUri, required bool allowNetwork}) async {
    final local = await store.readTemplates();
    if (!allowNetwork || catalogUri == null) {
      return TemplateCatalogResult(
        templates: _merge(bundledProjectTemplates, local), updatedFromNetwork: false,
      );
    }
    if (catalogUri.scheme != 'https' || catalogUri.host.isEmpty || catalogUri.userInfo.isNotEmpty) {
      throw const FormatException('يجب أن يستخدم عنوان سوق القوالب اتصال HTTPS آمناً.');
    }
    final response = await _client.get(catalogUri).timeout(timeout);
    if (response.statusCode != 200) {
      throw StateError('تعذر تحديث سوق القوالب؛ رمز الاستجابة: ' + response.statusCode.toString() + '.');
    }
    if (response.bodyBytes.length > maxResponseBytes) {
      throw const FormatException('ملف فهرس السوق أكبر من الحد المسموح.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic> || decoded['format'] != 'bisho-template-catalog' ||
        decoded['schemaVersion'] != 1 || decoded['templates'] is! List) {
      throw const FormatException('صيغة فهرس سوق القوالب غير مدعومة.');
    }
    const marketplace = ProjectTemplateMarketplace();
    final remote = <ProjectTemplate>[];
    final ids = <String>{};
    for (final raw in decoded['templates'] as List) {
      if (raw is! Map) throw const FormatException('سجل قالب بعيد غير صالح.');
      final template = ProjectTemplate.fromJson(Map<String, dynamic>.from(raw));
      marketplace.validate(template);
      if (!ids.add(template.id)) throw const FormatException('السوق يحتوي معرّف قالب مكرراً.');
      remote.add(template);
    }
    // Validate the entire remote catalog before mutating the local cache.
    for (final template in remote) {
      await store.writeTemplate(template);
    }
    return TemplateCatalogResult(
      templates: _merge(bundledProjectTemplates, await store.readTemplates()),
      updatedFromNetwork: true,
    );
  }

  List<ProjectTemplate> _merge(Iterable<ProjectTemplate> bundled, Iterable<ProjectTemplate> local) {
    final byId = <String, ProjectTemplate>{};
    for (final item in bundled) { byId[item.id] = item; }
    for (final item in local) { byId[item.id] = item; }
    return List.unmodifiable(byId.values);
  }

  void close() => _client.close();
}
