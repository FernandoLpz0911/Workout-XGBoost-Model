import 'package:repiq/models/weight_unit.dart';
import 'package:repiq/models/workout_set.dart';

/// Reads and writes the CSV format of the FitNotes app.
String writeFitNotesCsv(List<WorkoutSet> sets) => [
  'Date,Exercise,Category,Weight,Weight Unit,Reps,Distance,Distance Unit,Time,Comment',
  for (final s in sets) s.toCsvRow(),
  '',
].join('\n');

/// Returns the sets in [text], and how many rows could not be read.
({List<WorkoutSet> sets, int skipped}) readFitNotesCsv(String text) {
  final sets = <WorkoutSet>[];
  final perDay = <DateTime, int>{};
  var skipped = 0;
  for (final row in _parseCsv(text.replaceAll('\r\n', '\n')).skip(1)) {
    if (row.every((cell) => cell.trim().isEmpty)) continue;
    final set = _readRow(row, perDay);
    if (set == null) {
      skipped++;
    } else {
      sets.add(set);
    }
  }
  return (sets: sets, skipped: skipped);
}

/// [perDay] counts the rows seen for each day. FitNotes only writes the day, so
/// each row gets one more millisecond to keep the sets in the order of the file.
WorkoutSet? _readRow(List<String> row, Map<DateTime, int> perDay) {
  String cell(int i) => i < row.length ? row[i].trim() : '';
  double? number(int i) => cell(i).isEmpty ? 0 : double.tryParse(cell(i));

  var date = DateTime.tryParse(cell(0));
  final typed = number(3), reps = number(5), distance = number(6);
  if (date == null || typed == null || reps == null || distance == null) {
    return null;
  }
  final duration = cell(8).isEmpty ? null : cell(8);
  final empty = typed <= 0 && reps <= 0 && distance <= 0 && duration == null;
  if (cell(1).isEmpty || empty) return null;

  if (date == DateTime(date.year, date.month, date.day)) {
    final nth = perDay.update(date, (n) => n + 1, ifAbsent: () => 0);
    date = date.add(Duration(milliseconds: nth));
  }
  // FitNotes writes "kgs" for metric users. Sets are stored in lbs.
  final kg = cell(4).toLowerCase().startsWith('kg');
  return WorkoutSet(
    date: date,
    exercise: cell(1),
    category: cell(2),
    weight: kg ? displayToLbs(typed, WeightUnit.kg) : typed,
    reps: reps.toInt(),
    distance: cell(6).isEmpty ? null : distance,
    distanceUnit: cell(7).isEmpty ? null : cell(7),
    duration: duration,
    comment: cell(9),
  );
}

final _rowStart = RegExp(r'\d{4}-\d{2}-\d{2}');

/// Splits the whole text at once, because a quoted note can contain a
/// line break. A line that starts with a date is always a new row, so one
/// unclosed quote cannot swallow the rest of the file.
List<List<String>> _parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;

  void endField() {
    row.add(buf.toString());
    buf.clear();
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '"') {
      if (inQuotes && i + 1 < text.length && text[i + 1] == '"') {
        buf.write('"');
        i++;
      } else if (inQuotes || buf.isEmpty) {
        inQuotes = !inQuotes;
      } else {
        buf.write(c);
      }
    } else if (c == ',' && !inQuotes) {
      endField();
    } else if (c == '\n' && (!inQuotes || text.startsWith(_rowStart, i + 1))) {
      inQuotes = false;
      endField();
      rows.add(row);
      row = [];
    } else {
      buf.write(c);
    }
  }
  if (buf.isNotEmpty || row.isNotEmpty) {
    endField();
    rows.add(row);
  }
  return rows;
}
