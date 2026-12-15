import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/project_template_marketplace.dart';
import 'package:bisho_ide/core/services/reusable_component_library.dart';
import 'package:bisho_ide/core/services/daily_challenge_engine.dart';
import 'package:bisho_ide/core/services/offline_capability_registry.dart';
import 'package:bisho_ide/core/services/automatic_backup_policy.dart';

void main() {
  group('Project template marketplace', () {
    const marketplace = ProjectTemplateMarketplace();
    final template = ProjectTemplate(
      id: 'flutter-login', title: 'Login', description: 'Starter login screen',
      category: 'authentication', version: 1,
      files: const {'lib/main.dart': 'void main() {}'},
      tags: const ['flutter', 'auth'],
    );

    test('searches, exports and imports a validated template', () {
      expect(marketplace.search([template], query: 'AUTH').single.id, template.id);
      final imported = marketplace.importTemplate(marketplace.exportTemplate(template));
      expect(imported.files['lib/main.dart'], 'void main() {}');
    });

    test('rejects path traversal before a template can be installed', () {
      final unsafe = ProjectTemplate(
        id: 'unsafe-template', title: 'Unsafe', description: '', category: 'test',
        version: 1, files: const {'../outside.txt': 'bad'},
      );
      expect(() => marketplace.validate(unsafe), throwsFormatException);
    });
  });

  group('Reusable component library', () {
    const library = ReusableComponentLibrary();
    final component = ReusableComponent(
      id: 'primary-button', name: 'Primary Button', kind: 'button',
      tree: {'type': 'button', 'properties': {'text': 'Continue'}, 'children': []},
      tags: const ['action'],
    );

    test('round trips portable component packages', () {
      final result = library.importPackage(library.exportPackage([component]));
      expect(result.single.tree['type'], 'button');
      expect(library.search(result, query: 'primary').length, 1);
    });

    test('rejects duplicate component ids', () {
      expect(() => library.exportPackage([component, component]), throwsFormatException);
    });
  });

  group('Daily challenge engine', () {
    const engine = DailyChallengeEngine();
    const challenge = DailyChallenge(
      id: 'loops-01', title: 'Loops', prompt: 'Write a loop',
      language: 'Dart', points: 20, validatorId: 'dart-loop-v1',
    );
    final date = DateTime(2026, 12, 15);

    test('awards points only after validation and never twice per day', () {
      final empty = DailyChallengeProgress();
      final rejected = engine.submit(
        challenge: challenge, now: date, validationPassed: false, progress: empty,
      );
      expect(rejected.totalPoints, 0);
      final completed = engine.submit(
        challenge: challenge, now: date, validationPassed: true, progress: rejected,
      );
      final repeated = engine.submit(
        challenge: challenge, now: date, validationPassed: true, progress: completed,
      );
      expect(repeated.totalPoints, 20);
      expect(repeated.completions.length, 1);
      expect(DailyChallengeProgress.decode(repeated.encode()).totalPoints, 20);
    });

    test('selects a stable challenge for a calendar date', () {
      final challenges = [
        challenge,
        const DailyChallenge(id: 'arrays-01', title: 'Arrays', prompt: 'Array',
          language: 'Dart', points: 10, validatorId: 'array-v1'),
      ];
      expect(engine.forDate(challenges, date).id, engine.forDate(challenges, date).id);
    });
  });

  group('Offline capability registry', () {
    const registry = OfflineCapabilityRegistry();

    test('distinguishes local tools from network services', () {
      expect(registry.status(BishoCapability.bundledLessons, connected: false).availableOffline, isTrue);
      expect(registry.status(BishoCapability.githubSync, connected: false).availableOffline, isFalse);
      expect(registry.all(connected: true).length, BishoCapability.values.length);
    });
  });

  group('Automatic backup policy', () {
    const policy = AutomaticBackupPolicy();
    const settings = AutomaticBackupSettings(
      minimumSaveInterval: Duration(minutes: 5),
      periodicInterval: Duration(hours: 6),
      minimumFreeBytes: 1024,
    );
    final now = DateTime(2026, 12, 15, 12);

    test('backs up changed projects on the configured schedule only', () {
      expect(policy.decide(settings: settings, now: now, projectChanged: false, availableBytes: 4096), isNull);
      expect(policy.decide(settings: settings, now: now, projectChanged: true, availableBytes: 4096), BackupTrigger.onSave);
      expect(policy.decide(settings: settings, now: now, lastBackupAt: now.subtract(const Duration(minutes: 2)),
        projectChanged: true, availableBytes: 4096), isNull);
      expect(policy.decide(settings: settings, now: now, lastBackupAt: now.subtract(const Duration(hours: 7)),
        projectChanged: true, availableBytes: 4096), BackupTrigger.onSave);
      expect(policy.decide(settings: settings, now: now, projectChanged: true, availableBytes: 1), isNull);
    });

    test('retains newest snapshots without mutating the source list', () {
      final source = [now, now.subtract(const Duration(days: 1)), now.subtract(const Duration(hours: 1))];
      final kept = policy.retainNewest(source, (value) => value, 2);
      expect(kept, [now, now.subtract(const Duration(hours: 1))]);
      expect(source.length, 3);
    });
  });
}
