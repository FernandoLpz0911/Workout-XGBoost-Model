import 'dart:math';

import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/suggestions/one_rep_max.dart';
import 'package:repiq/services/suggestions/set_notes.dart';

/// One exercise on one day, without warm-ups and drop sets.
class Session {
  /// The weight most sets were done at, the heavier one if tied. One heavy
  /// single on top of lighter sets is not the weight to repeat.
  final double weight;

  /// Average and lowest reps at [weight].
  final double avgReps;
  final int minReps;

  /// Sets at [weight].
  final int sets;

  final double oneRM;
  final bool formIssue;
  final bool fatigue;

  const Session({
    required this.weight,
    required this.avgReps,
    required this.minReps,
    required this.sets,
    required this.oneRM,
    this.formIssue = false,
    this.fatigue = false,
  });

  double get volume => weight * avgReps * sets;

  factory Session.from(List<WorkoutSet> all) {
    final counts = <double, int>{};
    for (final s in all) {
      counts[s.weight] = (counts[s.weight] ?? 0) + 1;
    }
    final weight = counts.keys.reduce((a, b) {
      final byCount = counts[a]!.compareTo(counts[b]!);
      return byCount > 0 || (byCount == 0 && a > b) ? a : b;
    });
    final reps = [
      for (final s in all)
        if (s.weight == weight) s.reps,
    ];
    return Session(
      weight: weight,
      avgReps: reps.reduce((a, b) => a + b) / reps.length,
      minReps: reps.reduce(min),
      sets: reps.length,
      oneRM: all.map((s) => oneRepMax(s.weight, s.reps)).reduce(max),
      formIssue: all.any((s) => SetNotes.isFormIssue(s.comment)),
      fatigue: all.any((s) => SetNotes.isFatigue(s.comment)),
    );
  }
}

/// [sets] grouped by day, oldest first, without warm-ups and drop sets.
///
/// Today is left out, so the suggestion does not change while it is being
/// followed. If today is all there is, it is used.
List<List<WorkoutSet>> workingDays(List<WorkoutSet> sets, {DateTime? now}) {
  final today = _day(now ?? DateTime.now());
  final working = [
    for (final s in sets)
      if (!SetNotes.isDropSet(s.comment) && !SetNotes.isWarmup(s.comment)) s,
  ];
  final earlier = working.where((s) => _day(s.date) != today).toList();
  final days = <DateTime, List<WorkoutSet>>{};
  for (final s in earlier.isEmpty ? working : earlier) {
    days.putIfAbsent(_day(s.date), () => []).add(s);
  }
  return [for (final d in days.keys.toList()..sort()) days[d]!];
}

/// Every earlier session of one exercise, oldest first. Sets under 60% of the
/// day's top weight count as warm-ups.
List<Session> sessionsOf(List<WorkoutSet> sets, {DateTime? now}) => [
  for (final day in workingDays(sets, now: now))
    Session.from(() {
      final top = day.map((s) => s.weight).reduce(max);
      return day.where((s) => s.weight >= 0.6 * top).toList();
    }()),
];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

double toPlates(double weight, double plate) =>
    (weight / plate).roundToDouble() * plate;

/// Least-squares slope through evenly spaced [values].
double slope(List<double> values) {
  if (values.length < 2) return 0;
  final mean = values.reduce((a, b) => a + b) / values.length;
  final middle = (values.length - 1) / 2;
  var top = 0.0, bottom = 0.0;
  for (var i = 0; i < values.length; i++) {
    top += (i - middle) * (values[i] - mean);
    bottom += (i - middle) * (i - middle);
  }
  return top / bottom;
}

List<T> lastOf<T>(List<T> items, int n) =>
    items.length <= n ? items : items.sublist(items.length - n);
