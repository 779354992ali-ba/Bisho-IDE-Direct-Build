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

  /// Self-contained printable certificate. The app can save this HTML offline
  /// or open it in a browser for printing; no remote fonts or images are used.
  String toPrintableHtml() {
    final learner = _escapeHtml(learnerLabel);
    final certificateId = _escapeHtml(id);
    final date = _escapeHtml(issuedAt.toLocal().toIso8601String().split('T').first);
    final certificateTitle = _escapeHtml(title);
    return '''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$certificateTitle</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#eef2f7;color:#172554;font-family:Tahoma,Arial,sans-serif}
.sheet{max-width:900px;margin:32px auto;padding:56px;background:#fff;border:10px double #64748b;text-align:center}
.brand{font-size:16px;letter-spacing:2px;color:#475569}.title{font-size:38px;margin:32px 0 18px}
.name{font-size:32px;color:#0f766e;font-weight:bold;margin:28px 0}
.meta{display:flex;justify-content:space-around;gap:20px;margin:40px 0;font-size:18px}
.id{font-size:12px;color:#64748b;margin-top:30px}
@media print{body{background:#fff}.sheet{margin:0;max-width:none;min-height:100vh;border:10px double #64748b;page-break-inside:avoid}}
</style>
</head>
<body><main class="sheet">
<div class="brand">BISHO IDE · ACADEMY</div>
<h1 class="title">$certificateTitle</h1>
<p>تشهد أكاديمية Bisho IDE بأن المتعلم</p>
<div class="name">$learner</div>
<p>قد أتم متطلبات الإنجاز التعليمي بنجاح.</p>
<div class="meta">
<div><strong>$completedChallenges</strong><br>تحدياً مكتملاً</div>
<div><strong>$totalPoints</strong><br>نقطة مكتسبة</div>
<div><strong>$date</strong><br>تاريخ الإصدار</div>
</div>
<div class="id">رقم الشهادة: $certificateId</div>
<p class="id">شهادة إنجاز داخل التطبيق وليست اعتماداً أكاديمياً خارجياً.</p>
</main></body></html>''';
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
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
