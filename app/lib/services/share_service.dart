import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';
import 'package:repiq/models/weight_unit.dart';
import 'package:repiq/models/workout_set.dart';

/// Formats one day's logged sets as shareable plain text and hands off to
/// the OS share sheet.
class ShareService {
  /// Opens the share sheet with a file, so the user picks where it goes.
  static Future<void> shareFile(Uint8List bytes, String extension) async {
    final day = DateTime.now().toIso8601String().substring(0, 10);
    final file = XFile.fromData(
      bytes,
      name: 'repiq_$day.$extension',
      mimeType: extension == 'csv' ? 'text/csv' : 'application/json',
    );
    await Share.shareXFiles([file], subject: 'RepIQ $day');
  }

  static Future<void> shareDay(
    String dateLabel,
    List<WorkoutSet> sets, {
    WeightUnit unit = WeightUnit.lbs,
  }) async {
    final byExercise = <String, List<WorkoutSet>>{};
    for (final s in sets) {
      byExercise.putIfAbsent(s.exercise, () => []).add(s);
    }

    final buf = StringBuffer()
      ..writeln(dateLabel)
      ..writeln();
    for (final entry in byExercise.entries) {
      buf.writeln(entry.key);
      for (final s in entry.value) {
        final note = s.comment.isNotEmpty ? ': "${s.comment}"' : '';
        buf.writeln('${s.displayTextIn(unit)}$note');
      }
      buf.writeln();
    }

    await Share.share(buf.toString().trim(), subject: 'Workout, $dateLabel');
  }
}
