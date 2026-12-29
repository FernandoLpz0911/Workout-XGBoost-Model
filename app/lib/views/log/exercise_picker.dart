import 'package:flutter/material.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';

typedef PickedExercise = (String category, String name);

/// Full-screen search over every known exercise, recent ones first.
/// Returns the one picked, or null.
Future<PickedExercise?> pickExercise(BuildContext context, LogViewModel vm) =>
    Navigator.push<PickedExercise>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _ExercisePicker(vm),
      ),
    );

class _ExercisePicker extends StatefulWidget {
  final LogViewModel vm;
  const _ExercisePicker(this.vm);

  @override
  State<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExercisePickerState extends State<_ExercisePicker> {
  final _search = TextEditingController();
  String? _category;

  late final List<PickedExercise> _recent = widget.vm.recentExercises();
  late final List<PickedExercise> _all = [
    for (final c in widget.vm.allCategories)
      for (final e in widget.vm.exercisesFor(c)) (c, e),
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Every typed word must appear, in any order: "press inc" finds
  /// "Incline Bench Press".
  bool _matches(PickedExercise e) {
    if (_category != null && e.$1 != _category) return false;
    final text = '${e.$2} ${e.$1}'.toLowerCase();
    return _typed.toLowerCase().split(' ').every(text.contains);
  }

  String get _typed => _search.text.trim();

  @override
  Widget build(BuildContext context) {
    final recent = _recent.where(_matches).toList();
    final rest = _all.where((e) => _matches(e) && !recent.contains(e)).toList();
    final isNew =
        _typed.isNotEmpty &&
        !_all.any((e) => e.$2.toLowerCase() == _typed.toLowerCase());

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _search,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Search exercises',
            border: InputBorder.none,
          ),
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final c in widget.vm.allCategories)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(c),
                      selected: c == _category,
                      onSelected: (on) =>
                          setState(() => _category = on ? c : null),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                if (isNew)
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: Text('Add "$_typed"'),
                    subtitle: Text(
                      _category == null
                          ? 'Pick a category above first'
                          : 'New $_category exercise',
                    ),
                    enabled: _category != null,
                    onTap: () => Navigator.pop(context, (_category!, _typed)),
                  ),
                for (final (title, list) in [
                  ('Recent', recent),
                  (recent.isEmpty ? '' : 'All', rest),
                ])
                  if (list.isNotEmpty) ...[
                    if (title.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    for (final e in list)
                      ListTile(
                        title: Text(e.$2),
                        subtitle: Text(e.$1),
                        onTap: () => Navigator.pop(context, e),
                      ),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
