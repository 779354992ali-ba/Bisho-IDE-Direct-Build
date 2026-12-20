import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/core/services/bundled_daily_challenges.dart';
import 'package:bisho_ide/core/services/daily_challenge_engine.dart';
import 'package:bisho_ide/core/services/learning_achievements.dart';
import 'package:bisho_ide/core/services/local_feature_store.dart';
import 'package:bisho_ide/core/services/project_template_marketplace.dart';
import 'package:bisho_ide/core/services/remote_template_catalog_service.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('bundled daily challenges have unique ids and executable test cases', () {
    final ids = bundledDailyChallenges.map((item) => item.challenge.id).toSet();
    expect(ids.length, bundledDailyChallenges.length);
    for (final item in bundledDailyChallenges) {
      expect(item.testCases, isNotEmpty);
      expect(item.challenge.points, greaterThan(0));
      expect(item.challenge.validatorId, 'stdin-stdout-v1');
    }
  });

  test('offline catalog returns bundled and cached templates without a request', () async {
    final store = LocalFeatureStore();
    await store.writeTemplate(const ProjectTemplate(
      id: 'my-local-template', title: 'My Template', description: 'Local',
      category: 'custom', version: 1, files: {'main.dart': 'void main() {}'},
    ));
    final service = RemoteTemplateCatalogService(
      store: store,
      client: MockClient((_) async => throw StateError('network must not be called')),
    );
    final result = await service.load(allowNetwork: false);
    expect(result.updatedFromNetwork, isFalse);
    expect(result.templates.any((item) => item.id == 'flutter-login-offline'), isTrue);
    expect(result.templates.any((item) => item.id == 'my-local-template'), isTrue);
    service.close();
  });

  test('remote catalog requires HTTPS and caches validated entries', () async {
    const remoteTemplate = ProjectTemplate(
      id: 'remote-example', title: 'Remote Example', description: 'Remote',
      category: 'examples', version: 1, files: {'README.md': 'hello'},
    );
    final client = MockClient((request) async => http.Response(
      jsonEncode({
        'format': 'bisho-template-catalog',
        'schemaVersion': 1,
        'templates': [remoteTemplate.toJson()],
      }),
      200,
      headers: {'content-type': 'application/json'},
    ));
    final store = LocalFeatureStore();
    final service = RemoteTemplateCatalogService(store: store, client: client);
    final rejected = await service.load(
      catalogUri: Uri.parse('http://example.test/catalog.json'), allowNetwork: true,
    );
    expect(rejected.updatedFromNetwork, isFalse);
    expect(rejected.updateError, contains('HTTPS'));
    final result = await service.load(
      catalogUri: Uri.parse('https://example.test/catalog.json'), allowNetwork: true,
    );
    expect(result.updatedFromNetwork, isTrue);
    expect(result.templates.any((item) => item.id == remoteTemplate.id), isTrue);
    expect((await store.readTemplates()).single.id, remoteTemplate.id);
    service.close();
  });

  test('certificate HTML escapes learner-supplied markup', () {
    final progress = DailyChallengeProgress(completions: List.generate(10, (index) =>
      ChallengeCompletion(
        challengeId: 'challenge-' + index.toString(),
        dayKey: '2026-12-' + (index + 1).toString().padLeft(2, '0'),
        pointsAwarded: 10,
        completedAt: DateTime(2026, 12, index + 1),
      ),
    ));
    final certificate = const LearningAchievementEngine().issueCertificate(
      progress: progress,
      issuedAt: DateTime(2026, 12, 15),
      learnerLabel: '<script>alert(1)</script>',
    )!;
    final html = certificate.toPrintableHtml();
    expect(html, contains('&lt;script&gt;'));
    expect(html, isNot(contains('<script>alert(1)</script>')));
    expect(html, contains('dir="rtl"'));
  });
}
