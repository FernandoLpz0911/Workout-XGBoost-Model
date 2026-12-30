import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/exercise_detail_view.dart';
import 'package:repiq/views/widgets/app_card.dart';
import 'package:repiq/views/widgets/body_area.dart';
import 'package:repiq/views/widgets/set_row.dart';

/// Displays the full workout history grouped by date, then by exercise.
class HistoryView extends StatelessWidget {
  const HistoryView({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<LogViewModel>(
      builder: (context, vm, _) {
        if (vm.isHistoryLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (vm.history.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconAvatar(
                  icon: Icons.history,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  radius: 40,
                ),
                SizedBox(height: 16),
                Text(
                  'No workout history yet.',
                  style: TextStyle(
                    fontSize: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'Finish a session or import a FitNotes CSV in Settings.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }

        final byDate = vm.historyByDate;
        final dates = byDate.keys.toList(); // already sorted desc in VM

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: dates.length,
          itemBuilder: (context, i) {
            final date = dates[i];
            final sets = byDate[date]!;
            return _DayCard(date: date, sets: sets);
          },
        );
      },
    );
  }
}

/// Collapsible card showing all exercises and sets logged on a single day.
class _DayCard extends StatelessWidget {
  final String date;
  final List<WorkoutSet> sets;
  const _DayCard({required this.date, required this.sets});

  @override
  Widget build(BuildContext context) {
    final byExercise = <String, List<WorkoutSet>>{};
    for (final s in sets) {
      byExercise.putIfAbsent(s.exercise, () => []).add(s);
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        title: Row(
          children: [
            Text(
              date,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(width: 8),
            BodyAreaDots(sets.map((s) => s.category)),
          ],
        ),
        subtitle: Text(
          '${byExercise.length} exercise${byExercise.length == 1 ? '' : 's'}'
          '  ·  ${sets.length} set${sets.length == 1 ? '' : 's'}',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
        children: byExercise.entries
            .map((e) => ExerciseHistorySection(exercise: e.key, sets: e.value))
            .toList(),
      ),
    );
  }
}

/// Exercise name with its logged set rows for one day. Shared by the History
/// tab's day cards and [DayDetailView].
class ExerciseHistorySection extends StatelessWidget {
  final String exercise;
  final List<WorkoutSet> sets;
  const ExerciseHistorySection({
    super.key,
    required this.exercise,
    required this.sets,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ExerciseDetailView(
                  exercise: exercise,
                  category: sets.first.category,
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    sets.first.category,
                    style: TextStyle(fontSize: 11, color: primary),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    exercise,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          for (final (i, s) in sets.indexed) SetRow(number: i + 1, set: s),
          const Divider(height: 16),
        ],
      ),
    );
  }
}
