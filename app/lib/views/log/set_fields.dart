import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/theme/app_theme.dart';
import 'package:repiq/utils/duration_text.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';

/// What the user has filled in for one set, before it is saved.
class SetDraft extends ChangeNotifier {
  final String exercise;
  final String category;
  final ExerciseType type;

  double _weight = 0;
  int _reps = 8;
  String _distanceUnit = 'mi';
  final distance = TextEditingController();
  final duration = TextEditingController();
  final note = TextEditingController();

  /// True once the user has changed the weight or reps.
  bool touched = false;

  SetDraft({required this.exercise, required this.category, ExerciseType? type})
    : type = type ?? exerciseTypeOf(category) {
    for (final c in [distance, duration, note]) {
      c.addListener(notifyListeners);
    }
  }

  factory SetDraft.of(WorkoutSet set) =>
      SetDraft(
          exercise: set.exercise,
          category: set.category,
          // FitNotes can time a strength exercise, such as a dead hang.
          type: set.duration != null && set.reps == 0 && set.distance == null
              ? ExerciseType.passive
              : null,
        )
        .._weight = set.weight
        .._reps = set.reps
        .._distanceUnit = set.distanceUnit ?? 'mi'
        ..distance.text = set.distance?.toStringAsFixed(2) ?? ''
        ..duration.text = set.duration ?? ''
        ..note.text = set.comment;

  double get weight => _weight;
  int get reps => _reps;
  String get distanceUnit => _distanceUnit;

  void suggest(double weight, int reps) {
    _weight = weight;
    _reps = reps;
  }

  set weight(double v) => _change(() => _weight = v < 0 ? 0 : v);
  set reps(int v) => _change(() => _reps = v.clamp(0, 999));
  set distanceUnit(String v) => _change(() => _distanceUnit = v);

  void _change(VoidCallback change) {
    touched = true;
    change();
    notifyListeners();
  }

  /// The set as it would be saved, or null while something is missing.
  WorkoutSet? toSet(DateTime date) {
    final time = readDuration(duration.text);
    final far = double.tryParse(distance.text.trim());
    final complete = switch (type) {
      ExerciseType.strength => _reps > 0,
      ExerciseType.cardio => time != null && far != null && far > 0,
      ExerciseType.passive => time != null,
    };
    if (!complete) return null;
    final strength = type == ExerciseType.strength;
    final cardio = type == ExerciseType.cardio;
    return WorkoutSet(
      date: date,
      exercise: exercise,
      category: category,
      weight: strength ? _weight : 0,
      reps: strength ? _reps : 0,
      distance: cardio ? far : null,
      distanceUnit: cardio ? _distanceUnit : null,
      duration: strength && duration.text.isNotEmpty ? duration.text : time,
      comment: note.text.trim(),
    );
  }

  @override
  void dispose() {
    distance.dispose();
    duration.dispose();
    note.dispose();
    super.dispose();
  }
}

/// The inputs for one set. Which ones depends on the kind of exercise.
class SetFields extends StatelessWidget {
  final SetDraft draft;
  const SetFields(this.draft, {super.key});

  @override
  Widget build(BuildContext context) {
    final units = context.watch<UnitsController>();
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft.type == ExerciseType.strength) ...[
            _Stepper(
              label: 'Weight (${units.label})',
              value: units.format(draft.weight),
              caption: draft.weight == 0 ? 'Bodyweight, nothing added' : null,
              onStep: (by) => draft.weight = units.toLbs(
                units.toDisplay(draft.weight) + by * units.step,
              ),
              onTyped: (v) => draft.weight = units.toLbs(v),
            ),
            const SizedBox(height: 20),
            _Stepper(
              label: 'Reps',
              value: '${draft.reps}',
              onStep: (by) => draft.reps += by,
              onTyped: (v) => draft.reps = v.toInt(),
            ),
          ],
          if (draft.type == ExerciseType.cardio) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: draft.distance,
                    decoration: const InputDecoration(labelText: 'Distance'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: draft.distanceUnit,
                  items: const [
                    DropdownMenuItem(value: 'mi', child: Text('mi')),
                    DropdownMenuItem(value: 'km', child: Text('km')),
                  ],
                  onChanged: (v) => draft.distanceUnit = v!,
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (draft.type != ExerciseType.strength)
            TextField(
              controller: draft.duration,
              decoration: InputDecoration(
                labelText: 'Time',
                hintText: '20 or 20:30 or 1:05:00',
                errorText:
                    draft.duration.text.isNotEmpty &&
                        readDuration(draft.duration.text) == null
                    ? 'Use minutes, or minutes:seconds'
                    : null,
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: draft.note,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
            minLines: 1,
            maxLines: 3,
          ),
          if (draft.type == ExerciseType.strength) ...[
            const SizedBox(height: 8),
            _NoteChips(draft.note),
          ],
        ],
      ),
    );
  }
}

/// Adds or removes the words the suggestions look for, so nobody has to guess
/// them.
class _NoteChips extends StatelessWidget {
  static const _words = {
    'Bad form': 'form was off',
    'Tired': 'tired',
    'Warm-up': 'warm-up',
    'Drop set': 'drop set',
  };

  final TextEditingController note;
  const _NoteChips(this.note);

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final MapEntry(:key, :value) in _words.entries)
        FilterChip(
          label: Text(key),
          selected: _parts.contains(value),
          onSelected: (on) => note.text = [
            ..._parts.where((p) => p != value),
            if (on) value,
          ].join(', '),
        ),
    ],
  );

  List<String> get _parts => [
    for (final p in note.text.split(','))
      if (p.trim().isNotEmpty) p.trim(),
  ];
}

/// A large number between a minus and a plus button. Tap the number to type.
class _Stepper extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final ValueChanged<int> onStep;
  final ValueChanged<double> onTyped;
  const _Stepper({
    required this.label,
    required this.value,
    required this.onStep,
    required this.onTyped,
    this.caption,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: muted,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            _button(context, Icons.remove, 'Less', () => onStep(-1)),
            Expanded(
              child: Semantics(
                button: true,
                label: 'Type a value for $label',
                child: InkWell(
                  onTap: () => _type(context),
                  child: Text(
                    value,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
            _button(context, Icons.add, 'More', () => onStep(1)),
          ],
        ),
        if (caption != null)
          Center(
            child: Text(caption!, style: TextStyle(color: muted, fontSize: 14)),
          ),
      ],
    );
  }

  Widget _button(
    BuildContext context,
    IconData icon,
    String word,
    VoidCallback onTap,
  ) => IconButton(
    icon: Icon(icon, size: 24),
    tooltip: '$word ${label.toLowerCase()}',
    style: IconButton.styleFrom(
      backgroundColor: Theme.of(context).extension<AppPalette>()!.raisedSurface,
      fixedSize: const Size(56, 56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    onPressed: onTap,
  );

  Future<void> _type(BuildContext context) async {
    final typed = await showDialog<double>(
      context: context,
      builder: (_) => _NumberDialog(label: label, initial: value),
    );
    if (typed != null) onTyped(typed);
  }
}

class _NumberDialog extends StatefulWidget {
  final String label;
  final String initial;
  const _NumberDialog({required this.label, required this.initial});

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final value = double.tryParse(_text.text.trim());
    if (value == null || !value.isFinite || value < 0) {
      setState(() => _error = 'Enter a number, 0 or more');
    } else {
      Navigator.pop(context, value);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.label),
    content: TextField(
      controller: _text,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(errorText: _error),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(onPressed: _done, child: const Text('OK')),
    ],
  );
}
