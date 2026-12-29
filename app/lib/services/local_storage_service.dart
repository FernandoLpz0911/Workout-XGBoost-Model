import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/models/day_metadata.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/fitnotes_csv.dart';
import 'package:repiq/services/local_database.dart';

/// Stores everything the user enters in a SQLite database on the phone.
class LocalStorageService {
  static const _migratedKey = 'sqflite_migrated_v1';

  LocalStorageService({String? dbPath}) : _dbPath = dbPath;
  final String? _dbPath;

  Future<Database>? _opening;
  Database? _db;

  Future<Database> get _database => _opening ??= _open();

  Future<Database> _open() async {
    try {
      return _db = await openLocalDatabase(_dbPath);
    } catch (_) {
      _opening = null; // Try again next time.
      rethrow;
    }
  }

  /// One-time migration from the SharedPreferences JSON blob.
  Future<void> _migrateIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_migratedKey) == true) return;

    final raw = prefs.getString('workout_sets_v1');
    if (raw != null && raw.isNotEmpty) {
      final list = jsonDecode(raw) as List<dynamic>;
      final sets = list
          .map((e) => WorkoutSet.fromJson(e as Map<String, dynamic>))
          .toList();
      if (sets.isNotEmpty) await appendSets(sets);
      await prefs.remove('workout_sets_v1');
    }
    await prefs.setBool(_migratedKey, true);
  }

  /// All sets, oldest first. Imported sets of one day keep the order of the file.
  Future<List<WorkoutSet>> loadAll() async {
    await _migrateIfNeeded();
    final db = await _database;
    final rows = await db.query('sets', orderBy: 'date_iso, id');
    return rows.map(_rowToSet).toList();
  }

  /// Adds the sets that are not stored yet, so importing a file twice is safe.
  ///
  /// Three equal sets in a row are normal, so this compares how many there are:
  /// a day with two stored and three in the file gets one more.
  Future<void> appendSets(List<WorkoutSet> newSets) async {
    if (newSets.isEmpty) return;
    final db = await _database;
    await db.transaction((txn) async {
      final stored = <Object, int>{};
      for (final row in await txn.query('sets')) {
        stored.update(
          _sameSet(_rowToSet(row)),
          (n) => n + 1,
          ifAbsent: () => 1,
        );
      }
      final batch = txn.batch();
      for (final s in newSets) {
        final left = stored[_sameSet(s)] ?? 0;
        if (left > 0) {
          stored[_sameSet(s)] = left - 1;
        } else {
          batch.insert('sets', _setToRow(s));
        }
      }
      await batch.commit(noResult: true);
    });
  }

  /// What two sets must share to count as the same one. The time of day is left
  /// out because FitNotes does not export it.
  static Object _sameSet(WorkoutSet s) => (
    WorkoutSet.fmtDateStatic(s.date),
    s.exercise,
    s.category,
    (s.weight, s.reps),
    (s.distance, s.distanceUnit),
    s.duration,
    s.comment,
  );

  Future<int> count() async {
    final db = await _database;
    final result = await db.rawQuery('SELECT COUNT(*) AS cnt FROM sets');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Deletes everything the user has entered. Theme and units stay.
  Future<void> clear() async {
    final db = await _database;
    await db.transaction((txn) async {
      for (final table in [
        'sets',
        'body_measurements',
        'days',
        'exercise_settings',
      ]) {
        await txn.delete(table);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    for (final key in oldPreferenceKeys) {
      await prefs.remove(key);
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
  }

  /// Saves a set and returns it with its id.
  Future<WorkoutSet> addSet(WorkoutSet set) async {
    final db = await _database;
    return set.withId(await db.insert('sets', _setToRow(set)));
  }

  /// Deletes all of [targets], or none if one of them fails.
  Future<void> deleteSets(List<WorkoutSet> targets) async {
    final db = await _database;
    await db.transaction((txn) async {
      for (final s in targets) {
        await txn.delete('sets', where: 'id = ?', whereArgs: [s.id!]);
      }
    });
  }

  /// Changes the stored set [id] and returns the new one.
  Future<WorkoutSet> updateSet(int id, WorkoutSet updated) async {
    final db = await _database;
    await db.update(
      'sets',
      _setToRow(updated),
      where: 'id = ?',
      whereArgs: [id],
    );
    return updated.withId(id);
  }

  /// Adds the sets of a FitNotes CSV that are not stored yet. [skipped] counts
  /// the rows that could not be read.
  Future<({int added, int skipped})> importFromCsvText(String text) async {
    final (:sets, :skipped) = readFitNotesCsv(text);
    final before = await count();
    if (sets.isNotEmpty) await appendSets(sets);
    return (added: await count() - before, skipped: skipped);
  }

  Future<Uint8List> exportAsCsvBytes() async =>
      utf8.encode(writeFitNotesCsv(await loadAll()));

  Future<Map<String, String>> loadTrainingModes() =>
      _loadSetting<String>('training_mode');

  Future<void> saveTrainingModes(Map<String, String> modes) =>
      _saveSetting('training_mode', modes);

  Future<Map<String, String>> loadProgressionAlgorithms() =>
      _loadSetting<String>('algorithm');

  Future<void> saveProgressionAlgorithms(Map<String, String> algorithms) =>
      _saveSetting('algorithm', algorithms);

  /// How many sessions an exercise had when the plateau breaker was switched on.
  Future<Map<String, int>> loadPlateauBreakerCycleStart() =>
      _loadSetting<int>('cycle_start');

  Future<void> savePlateauBreakerCycleStart(Map<String, int> starts) =>
      _saveSetting('cycle_start', starts);

  Future<Map<String, T>> _loadSetting<T>(String column) async {
    final db = await _database;
    final rows = await db.query(
      'exercise_settings',
      where: '$column IS NOT NULL',
    );
    return {for (final r in rows) r['exercise'] as String: r[column] as T};
  }

  /// Replaces one setting for every exercise.
  Future<void> _saveSetting(String column, Map<String, Object> values) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.update('exercise_settings', {column: null});
      for (final MapEntry(:key, :value) in values.entries) {
        await txn.insert('exercise_settings', {
          'exercise': key,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.update(
          'exercise_settings',
          {column: value},
          where: 'exercise = ?',
          whereArgs: [key],
        );
      }
    });
  }

  /// Day notes and workout times, by "yyyy-MM-dd".
  Future<Map<String, DayMetadata>> loadDayMetadata() async {
    final db = await _database;
    return {
      for (final r in await db.query('days', orderBy: 'day'))
        r['day'] as String: DayMetadata(
          comment: r['comment'] as String,
          startTime: r['start_time'] as String?,
          endTime: r['end_time'] as String?,
        ),
    };
  }

  /// Saves the note of one day. An empty one is removed.
  Future<void> saveDayMetadata(String day, DayMetadata note) async {
    final db = await _database;
    if (note.isEmpty) {
      await db.delete('days', where: 'day = ?', whereArgs: [day]);
      return;
    }
    await db.insert('days', {
      'day': day,
      'comment': note.comment,
      'start_time': note.startTime,
      'end_time': note.endTime,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<BodyMeasurement>> loadBodyMeasurements() async {
    final db = await _database;
    final rows = await db.query('body_measurements', orderBy: 'date_iso ASC');
    return rows
        .map(
          (r) => BodyMeasurement(
            id: r['id'] as int,
            date: DateTime.parse(r['date_iso'] as String),
            type: (r['type'] as String) == 'bodyFat'
                ? BodyMeasurementType.bodyFat
                : BodyMeasurementType.weight,
            value: (r['value'] as num).toDouble(),
          ),
        )
        .toList();
  }

  /// Inserts a new reading and returns its assigned row id.
  Future<int> addBodyMeasurement(BodyMeasurement m) async {
    final db = await _database;
    return db.insert('body_measurements', {
      'date_iso': m.date.toIso8601String(),
      'type': m.type.name,
      'value': m.value,
    });
  }

  Future<void> deleteBodyMeasurement(int id) async {
    final db = await _database;
    await db.delete('body_measurements', where: 'id = ?', whereArgs: [id]);
  }

  static Map<String, Object?> _setToRow(WorkoutSet s) => {
    'date_iso': s.date.toIso8601String(),
    'exercise': s.exercise,
    'category': s.category,
    'weight': s.weight,
    'reps': s.reps,
    'distance': s.distance,
    'distance_unit': s.distanceUnit,
    'duration': s.duration,
    'comment': s.comment,
  };

  static WorkoutSet _rowToSet(Map<String, dynamic> row) => WorkoutSet(
    id: row['id'] as int,
    date: DateTime.parse(row['date_iso'] as String),
    exercise: row['exercise'] as String,
    category: row['category'] as String,
    weight: (row['weight'] as num).toDouble(),
    reps: row['reps'] as int,
    distance: (row['distance'] as num?)?.toDouble(),
    distanceUnit: row['distance_unit'] as String?,
    duration: row['duration'] as String?,
    comment: row['comment'] as String? ?? '',
  );
}
