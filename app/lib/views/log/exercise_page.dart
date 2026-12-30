import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/services/rest_timer.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log/set_fields.dart';
import 'package:repiq/views/log/suggestion_card.dart';
import 'package:repiq/views/widgets/app_card.dart';
import 'package:repiq/views/widgets/set_row.dart';
import 'package:repiq/views/widgets/tell_if_not_saved.dart';

/// Logs sets of one exercise for today.
class ExercisePage extends StatefulWidget {
  final SessionExercise exercise;
  const ExercisePage({super.key, required this.exercise});

  @override
  State<ExercisePage> createState() => _ExercisePageState();
}

class _ExercisePageState extends State<ExercisePage> {
  late final _draft = SetDraft(
    exercise: widget.exercise.exercise,
    category: widget.exercise.category,
  );
  bool _suggested = false;
  bool _saving = false;

  /// The suggestion is worked out in the background and can arrive after the
  /// page opens. It never replaces a number the user has changed.
  void _useSuggestion() {
    final rec = widget.exercise.recommendation;
    if (_suggested || _draft.touched || rec == null) return;
    _suggested = true;
    _draft.suggest(rec.weight, rec.reps);
  }

  Future<void> _save() async {
    final set = _draft.toSet(DateTime.now());
    if (set == null || _saving) return;
    setState(() => _saving = true);
    final timer = context.read<RestTimer>();
    final saved = await tellIfNotSaved(
      context,
      context.read<LogViewModel>().logSet(widget.exercise, set),
    );
    if (saved && timer.autoStartEnabled) timer.start();
    if (!mounted) return;
    if (saved) _draft.note.clear();
    setState(() => _saving = false);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<LogViewModel>();
    final ex = widget.exercise;
    final index = vm.session.indexOf(ex);
    if (index == -1) {
      // Put away at midnight or removed, so there is nothing to log to.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.pop(context);
      });
      return const Scaffold();
    }
    _useSuggestion();

    return Scaffold(
      appBar: AppBar(title: Text(ex.exercise)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SuggestionCard(ex),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SetFields(_draft),
            ),
          ),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _draft,
            builder: (context, _) => FilledButton(
              onPressed: _saving || _draft.toSet(DateTime.now()) == null
                  ? null
                  : _save,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                switch (_draft.type) {
                  ExerciseType.strength => 'Save Set',
                  ExerciseType.cardio => 'Save Lap',
                  ExerciseType.passive => 'Save Session',
                },
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          if (ex.sets.isNotEmpty) ...[
            const SizedBox(height: 24),
            const SectionHeader('Logged today'),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                child: Column(
                  children: [
                    for (final (i, s) in ex.sets.indexed)
                      SetRow(number: i + 1, set: s),
                  ],
                ),
              ),
            ),
          ],
          if (_draft.type == ExerciseType.strength) ...[
            const SizedBox(height: 24),
            const SectionHeader('How to progress'),
            _ProgressSettings(ex, index),
          ],
        ],
      ),
    );
  }
}

class _ProgressSettings extends StatelessWidget {
  final SessionExercise exercise;
  final int index;
  const _ProgressSettings(this.exercise, this.index);

  @override
  Widget build(BuildContext context) {
    final vm = context.read<LogViewModel>();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            SegmentedButton<TrainingMode>(
              segments: const [
                ButtonSegment(
                  value: TrainingMode.hypertrophy,
                  label: Text('Muscle, 8 to 12'),
                ),
                ButtonSegment(
                  value: TrainingMode.strength,
                  label: Text('Strength, 3 to 6'),
                ),
              ],
              showSelectedIcon: false,
              selected: {exercise.trainingMode},
              onSelectionChanged: (s) => vm.setTrainingMode(index, s.first),
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              title: const Text('Plateau breaker'),
              subtitle: const Text(
                'For a lift that keeps stalling. Heavy, moderate and light days '
                'in turn.',
              ),
              value:
                  exercise.progressionAlgorithm ==
                  ProgressionAlgorithm.plateauBreaker,
              onChanged: (on) => vm.setProgressionAlgorithm(
                index,
                on
                    ? ProgressionAlgorithm.plateauBreaker
                    : ProgressionAlgorithm.standard,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
