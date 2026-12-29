import 'package:flutter/material.dart';

/// Waits for a write and shows a message if it failed. Returns whether it worked.
Future<bool> tellIfNotSaved(BuildContext context, Future<bool> write) async {
  final messenger = ScaffoldMessenger.of(context);
  final saved = await write;
  if (!saved) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Your phone could not save that, so nothing changed. '
            'Check that it has free space and try again.',
          ),
          duration: Duration(seconds: 8),
        ),
      );
  }
  return saved;
}
