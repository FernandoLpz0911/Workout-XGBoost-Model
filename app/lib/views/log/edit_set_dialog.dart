import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log/set_fields.dart';
import 'package:repiq/views/widgets/tell_if_not_saved.dart';

Future<void> showEditSetDialog(BuildContext context, WorkoutSet set) =>
    showDialog<void>(
      context: context,
      builder: (_) => _EditSetDialog(
        set: set,
        onSave: (updated) => tellIfNotSaved(
          context,
          context.read<LogViewModel>().updateSet(set, updated),
        ),
      ),
    );

class _EditSetDialog extends StatefulWidget {
  final WorkoutSet set;
  final Future<bool> Function(WorkoutSet) onSave;
  const _EditSetDialog({required this.set, required this.onSave});

  @override
  State<_EditSetDialog> createState() => _EditSetDialogState();
}

class _EditSetDialogState extends State<_EditSetDialog> {
  late final _draft = SetDraft.of(widget.set);

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save(WorkoutSet updated) async {
    final saved = await widget.onSave(updated);
    if (saved && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Edit ${widget.set.exercise}'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(child: SetFields(_draft)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ListenableBuilder(
        listenable: _draft,
        builder: (context, _) {
          final updated = _draft.toSet(widget.set.date);
          return ElevatedButton(
            onPressed: updated == null ? null : () => _save(updated),
            child: const Text('Save'),
          );
        },
      ),
    ],
  );
}
