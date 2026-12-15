import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'project_template_marketplace.dart';
import 'reusable_component_library.dart';
import 'daily_challenge_engine.dart';

/// Durable local persistence for offline-first feature data.
/// Keys are namespaced and schema versions are owned by each codec.
class LocalFeatureStore {
  LocalFeatureStore({SharedPreferences? preferences}) : _preferences = preferences;
  final SharedPreferences? _preferences;

  static const _templatesKey = 'bisho_marketplace_templates_v1';
  static const _componentsKey = 'bisho_reusable_components_v1';
  static const _challengeProgressKey = 'bisho_daily_challenge_progress_v1';

  Future<SharedPreferences> get _prefs async =>
      _preferences ?? await SharedPreferences.getInstance();

  Future<List<ProjectTemplate>> readTemplates() async {
    final source = (await _prefs).getString(_templatesKey);
    if (source == null || source.isEmpty) return const [];
    final decoded = jsonDecode(source);
    if (decoded is! List) throw const FormatException('فهرس القوالب المحلية تالف.');
    const marketplace = ProjectTemplateMarketplace();
    final result = <ProjectTemplate>[];
    final ids = <String>{};
    for (final raw in decoded) {
      if (raw is! Map) throw const FormatException('سجل قالب محلي غير صالح.');
      final item = ProjectTemplate.fromJson(Map<String, dynamic>.from(raw));
      marketplace.validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف قالب محلي مكرر.');
      result.add(item);
    }
    return List.unmodifiable(result);
  }

  Future<void> writeTemplates(Iterable<ProjectTemplate> templates) async {
    const marketplace = ProjectTemplateMarketplace();
    final items = templates.toList();
    final ids = <String>{};
    for (final item in items) {
      marketplace.validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف قالب محلي مكرر.');
    }
    await (await _prefs).setString(
      _templatesKey, jsonEncode(items.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> writeTemplate(ProjectTemplate template) async {
    const marketplace = ProjectTemplateMarketplace();
    marketplace.validate(template);
    final items = (await readTemplates()).where((item) => item.id != template.id).toList()
      ..add(template);
    await writeTemplates(items);
  }

  Future<bool> removeTemplate(String id) async {
    final items = (await readTemplates()).where((item) => item.id != id).toList();
    return (await _prefs).setString(_templatesKey, jsonEncode(items.map((item) => item.toJson()).toList()));
  }

  Future<List<ReusableComponent>> readComponents() async {
    final source = (await _prefs).getString(_componentsKey);
    if (source == null || source.isEmpty) return const [];
    final decoded = jsonDecode(source);
    if (decoded is! List) throw const FormatException('مكتبة المكونات المحلية تالفة.');
    const library = ReusableComponentLibrary();
    final result = <ReusableComponent>[];
    final ids = <String>{};
    for (final raw in decoded) {
      if (raw is! Map) throw const FormatException('سجل مكون محلي غير صالح.');
      final item = ReusableComponent.fromJson(Map<String, dynamic>.from(raw));
      library.validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف مكون محلي مكرر.');
      result.add(item);
    }
    return List.unmodifiable(result);
  }

  Future<void> writeComponents(Iterable<ReusableComponent> components) async {
    const library = ReusableComponentLibrary();
    final items = components.toList();
    final ids = <String>{};
    for (final item in items) {
      library.validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف مكون محلي مكرر.');
    }
    await (await _prefs).setString(
      _componentsKey, jsonEncode(items.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> writeComponent(ReusableComponent component) async {
    const library = ReusableComponentLibrary();
    library.validate(component);
    final items = (await readComponents()).where((item) => item.id != component.id).toList()
      ..add(component);
    await writeComponents(items);
  }

  Future<bool> removeComponent(String id) async {
    final items = (await readComponents()).where((item) => item.id != id).toList();
    return (await _prefs).setString(_componentsKey, jsonEncode(items.map((item) => item.toJson()).toList()));
  }

  Future<DailyChallengeProgress> readChallengeProgress() async {
    final source = (await _prefs).getString(_challengeProgressKey);
    return source == null || source.isEmpty
        ? DailyChallengeProgress()
        : DailyChallengeProgress.decode(source);
  }

  Future<void> writeChallengeProgress(DailyChallengeProgress progress) async {
    await (await _prefs).setString(_challengeProgressKey, progress.encode());
  }
}
