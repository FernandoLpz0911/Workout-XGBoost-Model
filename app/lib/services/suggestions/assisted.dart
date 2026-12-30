import 'dart:math';

import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/services/suggestions/set_notes.dart';
import 'package:repiq/models/workout_set.dart';

/// Assistance machines, such as "Assisted Pull Up". The logged weight is help,
/// so progress means less of it and a one-rep max makes no sense.
abstract final class Assisted {
  static bool matches(String exercise) =>
      exercise.toLowerCase().contains('assisted');

  static Recommendation suggest(
    List<List<WorkoutSet>> days, {
    required TrainingMode mode,
    required double plate,
  }) {
    final strength = mode == TrainingMode.strength;
    final startReps = strength ? 5 : 8;
    final goal = strength ? 8 : 12;

    final last = days.last;
    // The set with the least help is the hardest one.
    final help = last.map((s) => s.weight).reduce(min);
    final average =
        last.map((s) => s.reps).reduce((a, b) => a + b) / last.length;
    final done = average.round();

    if (last.any((s) => SetNotes.isFormIssue(s.comment))) {
      return Recommendation(
        kind: SuggestionKind.form,
        weight: help,
        reps: startReps,
        reason: 'Your notes mention form, so repeat this level of help.',
      );
    }
    if (help <= 0) {
      return Recommendation(
        kind: SuggestionKind.bodyweight,
        weight: 0,
        reps: average >= goal ? done + 2 : max(startReps, done + 1),
        reason: 'You need no help now, so aim for more reps.',
      );
    }
    if (average >= goal) {
      return Recommendation(
        kind: SuggestionKind.lessHelp,
        weight: max(0, help - 2 * plate),
        reps: startReps,
        reason: 'You averaged $done reps, so use less help.',
      );
    }
    return Recommendation(
      kind: SuggestionKind.moreReps,
      weight: help,
      reps: min(goal, done + 1),
      reason: 'You averaged $done reps. Use less help once you reach $goal.',
    );
  }
}
