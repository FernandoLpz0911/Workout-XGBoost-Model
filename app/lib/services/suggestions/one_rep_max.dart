import 'dart:math';

/// Estimates a one-rep max from one set.
///
/// Brzycki up to 10 reps, where it meets Epley, and Mayhew from 15. In between,
/// Epley and Mayhew are mixed. Switching at once made 12 reps worth less than 11.
double oneRepMax(double weight, int reps) {
  if (reps <= 0) return 0;
  if (reps <= 10) return weight / (1.0278 - 0.0278 * reps);
  final epley = weight * (1 + 0.0333 * reps);
  final mayhew = 100 * weight / (52.2 + 41.9 * exp(-0.055 * reps));
  final share = min((reps - 11) / 4, 1.0);
  return (1 - share) * epley + share * mayhew;
}
