import 'dart:convert';

class DailyChallenge {
  const DailyChallenge({required this.id, required this.title, required this.prompt,
    required this.language, required this.points, required this.validatorId});
  final String id, title, prompt, language, validatorId;
  final int points;
}

class ChallengeCompletion {
  const ChallengeCompletion({required this.challengeId, required this.dayKey,
    required this.pointsAwarded, required this.completedAt});
  final String challengeId, dayKey;
  final int pointsAwarded;
  final DateTime completedAt;
  Map<String, Object?> toJson() => {
    'challengeId': challengeId, 'dayKey': dayKey, 'pointsAwarded': pointsAwarded,
    'completedAt': completedAt.toUtc().toIso8601String(),
  };
}

class DailyChallengeProgress {
  DailyChallengeProgress({Iterable<ChallengeCompletion> completions = const []})
      : completions = List.unmodifiable(completions);
  final List<ChallengeCompletion> completions;
  int get totalPoints => completions.fold(0, (sum, item) => sum + item.pointsAwarded);
  bool isCompleted(String challengeId, DateTime day) =>
      completions.any((item) => item.challengeId == challengeId && item.dayKey == _dayKey(day));

  DailyChallengeProgress complete(DailyChallenge challenge, DateTime now) {
    if (challenge.id.trim().isEmpty || challenge.points < 0) {
      throw const FormatException('بيانات التحدي أو النقاط غير صالحة.');
    }
    final key = _dayKey(now);
    if (completions.any((item) => item.challengeId == challenge.id && item.dayKey == key)) return this;
    return DailyChallengeProgress(completions: [...completions, ChallengeCompletion(
      challengeId: challenge.id, dayKey: key, pointsAwarded: challenge.points, completedAt: now,
    )]);
  }

  String encode() => jsonEncode({'format': 'bisho-challenge-progress', 'schemaVersion': 1,
    'completions': completions.map((item) => item.toJson()).toList()});

  factory DailyChallengeProgress.decode(String source) {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic> || value['format'] != 'bisho-challenge-progress' ||
        value['schemaVersion'] != 1 || value['completions'] is! List) {
      throw const FormatException('سجل التحديات غير مدعوم.');
    }
    final records = <ChallengeCompletion>[];
    final keys = <String>{};
    for (final raw in value['completions'] as List) {
      if (raw is! Map) throw const FormatException('سجل إنجاز غير صالح.');
      final id = raw['challengeId'], day = raw['dayKey'], points = raw['pointsAwarded'];
      final date = DateTime.tryParse(raw['completedAt']?.toString() ?? '');
      final dayDate = day is String ? DateTime.tryParse(day) : null;
      if (id is! String || id.trim().isEmpty || day is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2} {
        throw const FormatException('بيانات إنجاز غير صالحة.');
      }
      if (!keys.add('$day:$id')) throw const FormatException('إنجاز مكرر في سجل النقاط.');
      records.add(ChallengeCompletion(challengeId: id, dayKey: day, pointsAwarded: points, completedAt: date));
    }
    return DailyChallengeProgress(completions: records);
  }
}

class DailyChallengeEngine {
  const DailyChallengeEngine();

  DailyChallenge forDate(List<DailyChallenge> challenges, DateTime date) {
    if (challenges.isEmpty) throw ArgumentError('يجب توفير تحدٍ واحد على الأقل.');
    final ordered = [...challenges]..sort((a, b) => a.id.compareTo(b.id));
    if (ordered.any((item) => item.id.trim().isEmpty || item.points < 0) ||
        ordered.map((item) => item.id).toSet().length != ordered.length) {
      throw const FormatException('قائمة التحديات تحتوي بيانات أو معرّفات غير صالحة.');
    }
    final day = DateTime(date.year, date.month, date.day);
    final index = day.difference(DateTime(2020, 1, 1)).inDays % ordered.length;
    return ordered[index];
  }

  DailyChallengeProgress submit({required DailyChallenge challenge, required DateTime now,
    required bool validationPassed, required DailyChallengeProgress progress}) {
    if (!validationPassed) return progress;
    return progress.complete(challenge, now);
  }
}

String _dayKey(DateTime date) =>
    date.year.toString().padLeft(4, '0') + '-' +
    date.month.toString().padLeft(2, '0') + '-' +
    date.day.toString().padLeft(2, '0');
).hasMatch(day) || dayDate == null ||
          dayDate.toIso8601String().substring(0, 10) != day || points is! int || points < 0 || date == null) {
        throw const FormatException('بيانات إنجاز غير صالحة.');
      }
      if (!keys.add('$day:$id')) throw const FormatException('إنجاز مكرر في سجل النقاط.');
      records.add(ChallengeCompletion(challengeId: id, dayKey: day, pointsAwarded: points, completedAt: date));
    }
    return DailyChallengeProgress(completions: records);
  }
}

class DailyChallengeEngine {
  const DailyChallengeEngine();

  DailyChallenge forDate(List<DailyChallenge> challenges, DateTime date) {
    if (challenges.isEmpty) throw ArgumentError('يجب توفير تحدٍ واحد على الأقل.');
    final ordered = [...challenges]..sort((a, b) => a.id.compareTo(b.id));
    if (ordered.any((item) => item.id.trim().isEmpty || item.points < 0) ||
        ordered.map((item) => item.id).toSet().length != ordered.length) {
      throw const FormatException('قائمة التحديات تحتوي بيانات أو معرّفات غير صالحة.');
    }
    final day = DateTime(date.year, date.month, date.day);
    final index = day.difference(DateTime(2020, 1, 1)).inDays % ordered.length;
    return ordered[index];
  }

  DailyChallengeProgress submit({required DailyChallenge challenge, required DateTime now,
    required bool validationPassed, required DailyChallengeProgress progress}) {
    if (!validationPassed) return progress;
    return progress.complete(challenge, now);
  }
}

String _dayKey(DateTime date) =>
    date.year.toString().padLeft(4, '0') + '-' +
    date.month.toString().padLeft(2, '0') + '-' +
    date.day.toString().padLeft(2, '0');
