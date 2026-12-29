/// Whether an exercise is trained for muscle growth or maximum strength.
/// Sets the rep range and how much weight is added at a time.
enum TrainingMode {
  /// 8-12 reps, one plate step at a time.
  hypertrophy(addWeightAt: 12, restartReps: 10, plates: 1),

  /// 3-6 reps, two plate steps at a time.
  strength(addWeightAt: 6, restartReps: 5, plates: 2);

  const TrainingMode({
    required this.addWeightAt,
    required this.restartReps,
    required this.plates,
  });

  /// Average reps that earn more weight.
  final int addWeightAt;

  /// Reps to aim for after adding weight.
  final int restartReps;

  final int plates;
}

/// How the next session is worked out for a strength exercise.
enum ProgressionAlgorithm {
  /// Add weight at the rep target, otherwise add reps.
  standard,

  /// For lifts that keep stalling: heavy, moderate and light sessions in turn.
  plateauBreaker,
}

/// What a suggestion asks for. The names match rules.py.
enum SuggestionKind {
  newExercise('new'),
  form('form'),
  bodyweight('bodyweight'),
  deload('deload'),
  comeBack('come_back'),
  repDrop('rep_drop'),
  addWeight('add_weight'),
  moreReps('more_reps'),
  lessHelp('less_help'),
  wave('wave');

  const SuggestionKind(this.id);
  final String id;
}

/// The suggested next session for one exercise.
class Recommendation {
  final SuggestionKind kind;

  /// Weight in lbs. For assisted machines this is the help, not the load.
  final double weight;

  final int reps;

  /// Only set when the number of sets matters, as in a deload.
  final int? sets;

  /// One sentence that says why.
  final String reason;

  /// Anything else worth knowing, or an empty string.
  final String note;

  const Recommendation({
    required this.kind,
    required this.weight,
    required this.reps,
    required this.reason,
    this.sets,
    this.note = '',
  });
}
