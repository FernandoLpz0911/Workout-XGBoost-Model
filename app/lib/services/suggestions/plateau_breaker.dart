import 'dart:math';

import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/services/suggestions/one_rep_max.dart';
import 'package:repiq/services/suggestions/session.dart';
import 'package:repiq/services/suggestions/standard.dart';

/// For lifts that keep stalling. Repeats a heavy, a moderate and a light session
/// around the average weight of the last three, until strength is up 6%.
abstract final class PlateauBreaker {
  static const _exitGain = 0.06;

  /// The heavy session stays under this share of the last estimated max.
  static const _heavyLimit = 0.95;

  static const _waves = [
    (
      name: 'Heavy',
      weight: 1.10,
      reps: 5,
      reason: 'Heavy day: low reps with more weight than usual.',
    ),
    (
      name: 'Moderate',
      weight: 1.0,
      reps: 10,
      reason: 'Moderate day: your usual weight and reps.',
    ),
    (
      name: 'Light',
      weight: 0.675,
      reps: 18,
      reason: 'Light day: high reps with less weight.',
    ),
  ];

  /// [startedAt] is how many sessions there were when this was switched on, so
  /// the waves start at the heavy day.
  static Recommendation suggest(
    List<Session> sessions, {
    required TrainingMode mode,
    required double plate,
    required int startedAt,
  }) {
    if (sessions.length < 3) {
      return Standard.suggest(sessions, mode: mode, plate: plate);
    }
    final last = sessions.last;

    // Three sessions against the three before, because one good or bad day
    // should not end the cycle.
    final recent = [for (final s in lastOf(sessions, 6)) s.oneRM];
    final before = _average(recent.sublist(0, 3));
    final gain = before == 0 ? 0.0 : _average(lastOf(recent, 3)) / before - 1;
    if (gain >= _exitGain && slope(recent) > 0) {
      // The light days would look like the weight to build on, so leave them out.
      final top = lastOf(sessions, 3).map((s) => s.weight).reduce(max);
      final next = Standard.suggest(
        sessions.where((s) => s.weight >= 0.8 * top).toList(),
        mode: mode,
        plate: plate,
      );
      return Recommendation(
        kind: next.kind,
        weight: next.weight,
        reps: next.reps,
        sets: next.sets,
        reason:
            'The plateau is broken: your estimated max is up '
            '${(gain * 100).round()}%. ${next.reason}',
        note: next.note,
      );
    }

    if (last.formIssue || last.weight == 0) {
      return Standard.suggest(sessions, mode: mode, plate: plate);
    }

    final done = max(0, sessions.length - startedAt);
    final wave = _waves[done % 3];
    final usual = _average([for (final s in lastOf(sessions, 3)) s.weight]);
    var weight = toPlates(usual * wave.weight, plate);
    if (wave.name == 'Heavy') {
      final limit = _heavyLimit * last.oneRM / oneRepMax(1, wave.reps);
      weight = min(weight, (limit / plate).floor() * plate);
    }
    return Recommendation(
      kind: SuggestionKind.wave,
      weight: weight > 0 ? weight : last.weight,
      reps: wave.reps,
      reason: wave.reason,
      note: [
        'Plateau breaker, session ${done % 3 + 1} of 3.',
        if (last.fatigue)
          'You noted fatigue last time. An extra rest day may help.',
        if (done >= 12)
          'Twelve sessions without a 6% gain. Try a different version of this '
              'exercise, or look at sleep and food.',
      ].join(' '),
    );
  }

  static double _average(List<double> values) =>
      values.reduce((a, b) => a + b) / values.length;
}
