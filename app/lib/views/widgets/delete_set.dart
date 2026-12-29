import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';

/// Deletes a set and offers to put it back, because the button is small and
/// easy to hit by mistake.
void deleteSetWithUndo(BuildContext context, WorkoutSet set) {
  final vm = context.read<LogViewModel>();
  vm.deleteHistorySet(set);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('${set.exercise} set deleted'),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => vm.restoreHistorySet(set),
        ),
      ),
    );
}
