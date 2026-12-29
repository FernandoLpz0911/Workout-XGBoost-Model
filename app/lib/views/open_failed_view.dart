import 'package:flutter/material.dart';

/// Shown instead of an empty app when the saved workouts cannot be opened.
class OpenFailedView extends StatelessWidget {
  final VoidCallback onRetry;
  const OpenFailedView({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Your workouts could not be opened',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'Nothing was deleted. Check that your phone has free space, then '
            'try again.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}
