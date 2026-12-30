import 'dart:math';

import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/services/suggestions/session.dart';

/// The normal way forward: add reps, then weight, and take an easy session when
/// the lift stops moving. rules.py has the same rules, and both are tested with
/// shared/suggestion_cases.json.
abstract final class Standard {
  static const _plateauGain = 0.02;
  static const _plateauSessions = 4;

  /// A deload is one session with fewer sets at a slightly lower weight.
  static const _deloadWeight = 0.9;
  static const _deloadVolume = 0.7;

  static Recommendation suggest(
    List<Session> sessions, {
    required TrainingMode mode,
    required double plate,
  }) {
    final (training, before) = sinceDeload(sessions);
    final plan = training.isEmpty
        ? Recommendation(
            kind: SuggestionKind.comeBack,
            weight: before!.weight,
            reps: min(mode.restartReps, before.avgReps.round()),
            reason:
                'The easy session is done, so go back to your usual weight.',
          )
        : _next(training, mode, plate);

    final trend = slope([for (final s in lastOf(training, 3)) s.oneRM]);
    return Recommendation(
      kind: plan.kind,
      weight: plan.weight,
      reps: plan.reps,
      sets: plan.sets,
      reason: plan.reason,
      note: [
        if (sessions.last.fatigue)
          'You noted fatigue last time. A grip aid or an extra rest day may help.',
        if (trend < -2) 'Your estimated max has been falling.',
        if (trend > 5) 'Your estimated max is climbing.',
      ].join(' '),
    );
  }

  static Recommendation _next(
    List<Session> training,
    TrainingMode mode,
    double plate,
  ) {
    final last = training.last;
    final done = last.avgReps.round();

    if (last.formIssue) {
      return Recommendation(
        kind: SuggestionKind.form,
        weight: last.weight,
        reps: mode.restartReps,
        reason:
            'Your notes mention form, so repeat the weight and get it clean.',
      );
    }
    if (last.weight == 0) {
      return Recommendation(
        kind: SuggestionKind.bodyweight,
        weight: 0,
        reps: done + (last.avgReps >= mode.addWeightAt ? 2 : 1),
        reason: 'No added weight, so aim for more reps.',
      );
    }
    if (_needsDeload(training)) {
      return Recommendation(
        kind: SuggestionKind.deload,
        weight: toPlates(last.weight * _deloadWeight, plate),
        reps: min(mode.restartReps, done),
        sets: (last.sets / 2).ceil(),
        reason:
            'No real gain in four sessions. Do one easy session, then come '
            'back to your usual weight.',
      );
    }
    if (last.minReps < 0.5 * last.avgReps) {
      return Recommendation(
        kind: SuggestionKind.repDrop,
        weight: last.weight,
        reps: mode.restartReps,
        reason:
            'Your reps fell a lot between sets, so keep the weight and even '
            'them out.',
      );
    }
    if (last.avgReps >= mode.addWeightAt) {
      return Recommendation(
        kind: SuggestionKind.addWeight,
        weight: last.weight + mode.plates * plate,
        reps: mode.restartReps,
        reason: 'You averaged $done reps, so add weight.',
      );
    }
    return Recommendation(
      kind: SuggestionKind.moreReps,
      weight: last.weight,
      reps: min(mode.addWeightAt, done + 1),
      reason:
          'You averaged $done reps. Add weight once you reach '
          '${mode.addWeightAt}.',
    );
  }

  /// The sessions since the last deload, and the one right before that deload.
  ///
  /// Without this a deload looks like one more flat session, so the advice would
  /// be to deload again from the lighter weight, and again after that.
  static (List<Session>, Session?) sinceDeload(List<Session> sessions) {
    var training = <Session>[];
    Session? before;
    for (final s in sessions) {
      if (training.isNotEmpty &&
          _needsDeload(training) &&
          _isDeload(s, training.last)) {
        before = training.last;
        training = [];
      } else {
        training.add(s);
      }
    }
    return (training, before);
  }

  static bool _isDeload(Session s, Session before) =>
      s.weight < before.weight ||
      (s.weight == before.weight && s.volume <= _deloadVolume * before.volume);

  static bool _needsDeload(List<Session> training) {
    if (training.length < _plateauSessions || training.last.formIssue) {
      return false;
    }
    final maxes = [for (final s in lastOf(training, _plateauSessions)) s.oneRM];
    return maxes.first > 0 &&
        maxes.reduce(max) / maxes.first - 1 < _plateauGain;
  }
}
