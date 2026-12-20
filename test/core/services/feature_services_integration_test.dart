import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/core/services/automatic_backup_policy.dart';
import 'package:bisho_ide/core/services/automatic_backup_settings_store.dart';
import 'package:bisho_ide/core/services/bundled_project_templates.dart';
import 'package:bisho_ide/core/services/challenge_execution_validator.dart';
import 'package:bisho_ide/core/services/daily_challenge_engine.dart';
import 'package:bisho_ide/core/services/offline_capability_registry.dart';
import 'package:bisho_ide/core/services/project_template_installer.dart';
import 'package:bisho_ide/core/services/project_template_marketplace.dart';
import 'package:bisho_ide/core/services/reusable_component_instantiator.dart';
import 'package:bisho_ide/core/services/reusable_component_library.dart';

class _InstallAdapter implements ProjectTemplateInstallAdapter {
  final events = <String>[];
  bool failOnWrite = false;
  @override
  Future<void> createProject(String projectName) async => events.add('project:$projectName');
  @override
  Future<void> createDirectory(String relativePath) async => events.add('dir:$relativePath');
  @override
  Future<void> writeFile(String relativePath, List<int> bytes) async {
    events.add('file:$relativePath');
    if (failOnWrite) throw StateError('write failed');
  }
  @override
  Future<void> rollbackCreatedProject() async => events.add('rollback');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('bundled starter projects are valid and offline-ready', () {
    const marketplace = ProjectTemplateMarketplace();
    expect(bundledProjectTemplates.length, greaterThanOrEqualTo(5));
    for (final template in bundledProjectTemplates) {
      marketplace.validate(template);
      expect(template.offline, isTrue);
      expect(template.files.values.join(), isNot(contains('https://')));
    }
  });

  test('template installer creates folders before files', () async {
    const installer = ProjectTemplateInstaller();
    final adapter = _InstallAdapter();
    final template = bundledProjectTemplates.first;
    final result = await installer.install(
      template: template, projectName: 'New Project', appVersion: '1.0.410', adapter: adapter,
    );
    expect(result.fileCount, template.files.length);
    expect(adapter.events.first, 'project:New Project');
    expect(adapter.events.last, 'file:pubspec.yaml');
  });

  test('template installer rolls back its partial project on failure', () async {
    const installer = ProjectTemplateInstaller();
    final adapter = _InstallAdapter()..failOnWrite = true;
    await expectLater(
      installer.install(
        template: bundledProjectTemplates.first,
        projectName: 'Broken Project',
        appVersion: '1.0.410',
        adapter: adapter,
      ),
      throwsStateError,
    );
    expect(adapter.events.last, 'rollback');
  });

  test('component insertion assigns fresh ids and clears old page links', () {
    const component = ReusableComponent(
      id: 'navigation-card', name: 'Navigation Card', kind: 'container',
      tree: {
        'id': 1,
        'type': 'container',
        'properties': {'actionTargetPageId': 99},
        'children': [{'id': 2, 'type': 'button', 'children': []}],
      },
    );
    var next = 100;
    final result = const ReusableComponentInstantiator().instantiate(
      component, nextId: () => next++,
    );
    expect(result['id'], 100);
    expect((result['properties'] as Map)['actionTargetPageId'], isNull);
    expect((result['children'] as List).single['id'], 101);
  });

  test('backup settings survive application restarts', () async {
    final store = AutomaticBackupSettingsStore();
    const settings = AutomaticBackupSettings(
      enabled: false,
      onSave: false,
      minimumSaveInterval: Duration(minutes: 12),
      periodicInterval: Duration(hours: 8),
      retentionCount: 12,
      minimumFreeBytes: 4096,
    );
    await store.write(settings);
    final restored = await AutomaticBackupSettingsStore().read();
    expect(restored.enabled, isFalse);
    expect(restored.onSave, isFalse);
    expect(restored.minimumSaveInterval, const Duration(minutes: 12));
    expect(restored.periodicInterval, const Duration(hours: 8));
    expect(restored.retentionCount, 12);
    expect(restored.minimumFreeBytes, 4096);
  });

  test('offline status does not claim uninstalled runtimes are available', () {
    const registry = OfflineCapabilityRegistry();
    expect(registry.status(BishoCapability.installedLanguageRuntimes,
      connected: false).availableOffline, isFalse);
    expect(registry.status(BishoCapability.installedLanguageRuntimes,
      connected: false, hasInstalledLanguageRuntime: true).availableOffline, isTrue);
  });

  test('challenge validation runs every supplied case and compares outputs', () async {
    const validator = ChallengeExecutionValidator();
    const challenge = DailyChallenge(
      id: 'echo-v1', title: 'Echo', prompt: 'Return input',
      language: 'Python', points: 10, validatorId: 'runtime',
    );
    var calls = 0;
    final result = await validator.validate(
      challenge: challenge,
      source: 'print(input())',
      cases: const [
        ChallengeTestCase(name: 'first', input: 'alpha', expectedOutput: 'alpha'),
        ChallengeTestCase(name: 'second', input: 'beta', expectedOutput: 'beta'),
      ],
      runner: ({required language, required source, required input}) async {
        calls++;
        return ChallengeRunResult(exitCode: 0, stdout: input);
      },
    );
    expect(result.passed, isTrue);
    expect(result.passedCases, 2);
    expect(calls, 2);
  });
}
