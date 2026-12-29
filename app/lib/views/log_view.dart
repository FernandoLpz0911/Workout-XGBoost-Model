import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log/exercise_page.dart';
import 'package:repiq/views/log/exercise_picker.dart';
import 'package:repiq/views/widgets/app_card.dart';
import 'package:repiq/views/widgets/day_metadata_dialogs.dart';
import 'package:repiq/views/widgets/tell_if_not_saved.dart';

/// Main log tab. Shows today's exercises as a tappable list.
/// Tap an exercise to open its detail page and log sets.
class LogView extends StatelessWidget {
  const LogView({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<LogViewModel>(
      builder: (context, vm, _) {
        if (vm.isDictLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        return Scaffold(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: DayMetaBanner(
                  dateKey: LogViewModel.fmtDate(DateTime.now()),
                ),
              ),
              Expanded(
                child: vm.session.isEmpty
                    ? _EmptySessionView(
                        onAdd: () => _showAddExercise(context, vm),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        itemCount: vm.session.length,
                        itemBuilder: (context, i) {
                          final ex = vm.session[i];
                          final setCount = ex.sets.length;
                          final cs = Theme.of(context).colorScheme;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              leading: IconAvatar(
                                icon: _exerciseIcon(
                                  exerciseTypeOf(ex.category),
                                ),
                                color: cs.secondary,
                              ),
                              title: Text(
                                ex.exercise,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 16,
                                ),
                              ),
                              subtitle: Text(
                                setCount == 0
                                    ? ex.category
                                    : '${ex.category}  ·  $setCount ${setCount == 1 ? "set" : "sets"}',
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.close,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                  size: 20,
                                ),
                                tooltip: 'Remove exercise',
                                onPressed: () =>
                                    _confirmRemove(context, vm, ex),
                              ),
                              onTap: () => _open(context, ex),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _showAddExercise(context, vm),
            icon: const Icon(Icons.fitness_center),
            label: const Text('Add Exercise'),
          ),
        );
      },
    );
  }

  static void _open(BuildContext context, SessionExercise ex) => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => ExercisePage(exercise: ex)),
  );

  static Future<void> _showAddExercise(
    BuildContext context,
    LogViewModel vm,
  ) async {
    final picked = await pickExercise(context, vm);
    if (picked == null) return;
    vm.addExercise(picked.$1, picked.$2);
    if (!context.mounted) return;
    _open(
      context,
      vm.session.firstWhere(
        (e) => e.category == picked.$1 && e.exercise == picked.$2,
      ),
    );
  }

  static IconData _exerciseIcon(ExerciseType type) => switch (type) {
    ExerciseType.strength => Icons.fitness_center,
    ExerciseType.cardio => Icons.directions_run,
    ExerciseType.passive => Icons.self_improvement,
  };

  static void _confirmRemove(
    BuildContext context,
    LogViewModel vm,
    SessionExercise ex,
  ) {
    final errorColor = Theme.of(context).colorScheme.error;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove exercise?'),
        content: Text(
          '${ex.exercise} and the ${ex.sets.length} sets you logged today will be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              tellIfNotSaved(context, vm.removeExercise(ex));
            },
            child: Text('Remove', style: TextStyle(color: errorColor)),
          ),
        ],
      ),
    );
  }
}

/// Shown when no exercises have been added for the current day.
class _EmptySessionView extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptySessionView({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dateStr = '${_weekday(now.weekday)}, ${_month(now.month)} ${now.day}';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            dateStr,
            style: TextStyle(
              fontSize: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          IconAvatar(
            icon: Icons.fitness_center,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            radius: 40,
          ),
          const SizedBox(height: 16),
          const Text(
            'No exercises yet',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            'Tap the button below to start logging.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 32),
          ElevatedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Add First Exercise'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            ),
          ),
        ],
      ),
    );
  }
}

String _weekday(int d) =>
    ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d - 1];
String _month(int m) => [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
][m - 1];
