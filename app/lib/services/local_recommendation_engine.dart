import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/suggestions/assisted.dart';
import 'package:repiq/services/suggestions/plateau_breaker.dart';
import 'package:repiq/services/suggestions/session.dart';
import 'package:repiq/services/suggestions/standard.dart';

/// Suggests the next session from the logged sets. Fixed rules, no network.
abstract final class LocalRecommendationEngine {
  static List<WorkoutSet> _of(String exercise, List<WorkoutSet> history) =>
      history.where((s) => s.exercise == exercise).toList();

  /// How many sessions of [exercise] count towards a suggestion so far.
  static int qualifyingSessionCount(
    String exercise,
    List<WorkoutSet> history,
  ) => workingDays(_of(exercise, history)).length;

  /// [plate] is the smallest weight step in lbs.
  static Recommendation recommend({
    required String exercise,
    required List<WorkoutSet> allHistory,
    TrainingMode mode = TrainingMode.hypertrophy,
    ProgressionAlgorithm algorithm = ProgressionAlgorithm.standard,
    int plateauBreakerCycleStart = 0,
    double plate = 2.5,
  }) {
    final sets = _of(exercise, allHistory);
    final days = workingDays(sets);
    if (days.isEmpty) {
      return Recommendation(
        kind: SuggestionKind.newExercise,
        weight: 0,
        reps: mode.restartReps,
        reason: 'Nothing logged yet. Start light and build up.',
      );
    }
    if (Assisted.matches(exercise)) {
      return Assisted.suggest(days, mode: mode, plate: plate);
    }
    final sessions = sessionsOf(sets);
    return algorithm == ProgressionAlgorithm.plateauBreaker
        ? PlateauBreaker.suggest(
            sessions,
            mode: mode,
            plate: plate,
            startedAt: plateauBreakerCycleStart,
          )
        : Standard.suggest(sessions, mode: mode, plate: plate);
  }
}
