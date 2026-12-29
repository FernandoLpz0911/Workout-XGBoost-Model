import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log/edit_set_dialog.dart';
import 'package:repiq/views/widgets/note_indicator.dart';
import 'package:repiq/views/widgets/tell_if_not_saved.dart';

/// One logged set with its number, text, and edit and delete buttons.
class SetRow extends StatelessWidget {
  final int number;
  final WorkoutSet set;
  const SetRow({super.key, required this.number, required this.set});

  @override
  Widget build(BuildContext context) {
    final units = context.watch<UnitsController>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Text(
          '${set.category == 'Cardio' ? 'Lap' : 'Set'} $number',
          style: TextStyle(color: muted, fontSize: 14),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            set.displayTextIn(units.unit),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
        ),
        NoteIndicator(comment: set.comment),
        IconButton(
          icon: Icon(Icons.edit_outlined, size: 20, color: muted),
          tooltip: 'Edit',
          onPressed: () => showEditSetDialog(context, set),
        ),
        IconButton(
          icon: Icon(Icons.delete_outline, size: 20, color: muted),
          tooltip: 'Delete',
          onPressed: () => _deleteWithUndo(context),
        ),
      ],
    );
  }

  Future<void> _deleteWithUndo(BuildContext context) async {
    final vm = context.read<LogViewModel>();
    final messenger = ScaffoldMessenger.of(context);
    if (!await tellIfNotSaved(context, vm.deleteSet(set))) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${set.exercise} set deleted'),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => vm.restoreSet(set).then((saved) {
              if (saved) return;
              messenger.showSnackBar(
                const SnackBar(content: Text('Could not put the set back.')),
              );
            }),
          ),
        ),
      );
  }
}
