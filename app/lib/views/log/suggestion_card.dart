import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/models/weight_unit.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/utils/date_format.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';

/// What to do next, why, and what was done last time.
class SuggestionCard extends StatelessWidget {
  final SessionExercise exercise;
  const SuggestionCard(this.exercise, {super.key});

  @override
  Widget build(BuildContext context) {
    final units = context.watch<UnitsController>();
    final last = context.read<LogViewModel>().lastTime(exercise.exercise);
    final rec = exercise.recommendation;
    final error = exercise.recError;
    if (rec == null && error == null && last.isEmpty) {
      return const SizedBox.shrink();
    }
    final muted = TextStyle(
      fontSize: 14,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rec != null) ...[
              Text(
                _target(rec, units),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(rec.reason, style: const TextStyle(fontSize: 15)),
              if (rec.note.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(rec.note, style: muted),
              ],
            ],
            if (error != null) Text(error, style: muted),
            if (last.isNotEmpty) ...[
              if (rec != null || error != null) const SizedBox(height: 12),
              Text(lastTimeText(last, units.unit), style: muted),
            ],
          ],
        ),
      ),
    );
  }

  static String _target(Recommendation rec, UnitsController units) {
    if (rec.kind == SuggestionKind.newExercise) return 'No suggestion yet';
    final weight = rec.weight == 0
        ? 'Bodyweight'
        : '${units.format(rec.weight)} ${units.label}';
    final sets = switch (rec.sets) {
      null => '',
      1 => ', 1 set',
      final n => ', $n sets',
    };
    return '$weight × ${rec.reps} reps$sets';
  }
}

/// "Last time, Dec 22: 135 lbs × 9, 9, 8", with one part for each weight.
String lastTimeText(List<WorkoutSet> sets, WeightUnit unit) {
  final parts = <String>[];
  String? before;
  for (final s in sets) {
    final text = s.displayTextIn(unit);
    final split = text.lastIndexOf('× ');
    final weight = split == -1 ? text : text.substring(0, split);
    if (split != -1 && weight == before) {
      parts.last += ', ${s.reps}';
    } else {
      parts.add(text);
    }
    before = weight;
  }
  final day = sets.first.date;
  return 'Last time, ${monthAbbrev(day.month)} ${day.day}: ${parts.join('; ')}';
}
