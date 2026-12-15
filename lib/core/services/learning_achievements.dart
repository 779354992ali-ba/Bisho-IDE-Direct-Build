import 'dart:convert';

import 'daily_challenge_engine.dart';

class LearningAchievement {
  const LearningAchievement({
    required this.id, required this.title, required this.description,
    this.minimumPoints = 0, this.minimumChallenges = 0,
  });
  final String id, title, description;
  final int minimumPoints, minimumChallenges;
}

class LearningCertificate {
  const LearningCertificate({
    required this.id, required this.title, required this.issuedAt,
    required this.completedChallenges, required this.totalPoints,
    this.learnerLabel = 'متعلم Bisho IDE',
  });
  final String id, title, learnerLabel;
  final DateTime issuedAt;
  final int completedChallenges, totalPoints;

  Map<String, Object?> toJson() => {
    'format': 'bisho-learning-certificate', 'schemaVersion': 1,
    'id': id, 'title': title, 'learnerLabel': learnerLabel,
    'issuedAt': issuedAt.toUtc().toIso8601String(),
    'completedChallenges': completedChallenges, 'totalPoints': totalPoints,
    'accreditation': 'شهادة إنجاز تعليمية داخل التطبيق وليست اعتماداً أكاديمياً خارجياً.',
  };
  String exportJson() => jsonEncode(toJson());
}

class LearningAchievementEngine {
  const LearningAchievementEngine();

  static const achievements = <LearningAchievement>[
    LearningAchievement(id: 'first-step', title: 'الخطوة الأولى', description: 'أكمل أول تحدٍ.', minimumChallenges: 1),
    LearningAchievement(id: 'consistent-coder', title: 'مبرمج مثابر', description: 'أكمل خمسة تحديات.', minimumChallenges: 5),
    LearningAchievement(id: 'challenge-master', title: 'خبير التحديات', description: 'أكمل عشرين تحدياً.', minimumChallenges: 20),
    LearningAchievement(id: 'hundred-points', title: 'مئة نقطة', description: 'اجمع 100 نقطة.', minimumPoints: 100),
    LearningAchievement(id: 'thousand-points', title: 'ألف نقطة', description: 'اجمع 1000 نقطة.', minimumPoints: 1000),
  ];

  List<LearningAchievement> earned(DailyChallengeProgress progress) =>
      List.unmodifiable(achievements.where((item) =>
        progress.completions.length >= item.minimumChallenges &&
        progress.totalPoints >= item.minimumPoints));

  LearningCertificate? issueCertificate({
    required DailyChallengeProgress progress,
    required DateTime issuedAt,
    String learnerLabel = 'متعلم Bisho IDE',
    int requiredChallenges = 10,
    int requiredPoints = 100,
  }) {
    if (requiredChallenges < 1 || requiredPoints < 0 ||
        progress.completions.length < requiredChallenges ||
        progress.totalPoints < requiredPoints) return null;
    final idSource = [
      learnerLabel.trim(), issuedAt.toUtc().toIso8601String(),
      progress.completions.length.toString(), progress.totalPoints.toString(),
    ].join('|');
    var hash = 0x811C9DC5;
    for (final unit in idSource.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final id = 'BISHO-' + hash.toRadixString(16).padLeft(8, '0').toUpperCase();
    return LearningCertificate(
      id: id, title: 'إتمام تحديات البرمجة',
      learnerLabel: learnerLabel.trim().isEmpty ? 'متعلم Bisho IDE' : learnerLabel.trim(),
      issuedAt: issuedAt, completedChallenges: progress.completions.length,
      totalPoints: progress.totalPoints,
    );
  }
}
