import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/models/weight_unit.dart';
import 'package:repiq/models/workout_set.dart';

/// Persists all local workout data in a SQLite database.
///
/// Sets are keyed by a deterministic [fingerprintFor] so duplicate imports are
/// silently ignored. Training mode preferences stay in SharedPreferences (they
/// are a tiny map and don't benefit from SQL).
///
/// Migration: on the first open after upgrading from the SharedPreferences-only
/// version, all existing sets are moved into SQLite and the old prefs key is
/// removed.
class LocalStorageService {
  static const _modesKey = 'training_modes_v1';
  static const _algorithmsKey = 'progression_algorithms_v1';
  static const _plateauBreakerCycleStartKey = 'plateau_breaker_cycle_start_v1';
  static const _dayMetadataKey = 'day_metadata_v1';
  static const _migratedKey = 'sqflite_migrated_v1';

  LocalStorageService({String? dbPath}) : _dbPath = dbPath;
  final String? _dbPath;

  Database? _db;

  Future<Database> get _database async {
    _db ??= await _openDb();
    return _db!;
  }

  static const _bodyMeasurementsTable = '''
    CREATE TABLE body_measurements (
      id       INTEGER PRIMARY KEY AUTOINCREMENT,
      date_iso TEXT NOT NULL,
      type     TEXT NOT NULL,
      value    REAL NOT NULL
    )
  ''';

  Future<Database> _openDb() async {
    final path = _dbPath ?? join(await getDatabasesPath(), 'repiq.db');
    return openDatabase(
      path,
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE sets (
            fingerprint   TEXT PRIMARY KEY,
            date_iso      TEXT NOT NULL,
            exercise      TEXT NOT NULL,
            category      TEXT NOT NULL,
            weight        REAL NOT NULL DEFAULT 0.0,
            reps          INTEGER NOT NULL DEFAULT 0,
            distance      REAL,
            distance_unit TEXT,
            duration      TEXT,
            comment       TEXT NOT NULL DEFAULT ""
          )
        ''');
        await db.execute(_bodyMeasurementsTable);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(_bodyMeasurementsTable);
        }
      },
    );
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

  Future<List<WorkoutSet>> loadAll() async {
    await _migrateIfNeeded();
    final db = await _database;
    // rowid tiebreaker: date_iso alone ties for every set imported from a
    // FitNotes CSV, which only has day-level dates. Without a deterministic
    // tiebreaker, same-day sets come back in whatever order SQLite's query
    // planner happens to pick rather than the order they were inserted in.
    final rows = await db.query('sets', orderBy: 'date_iso ASC, rowid ASC');
    return rows.map(_rowToSet).toList();
  }

  /// Inserts new sets, silently skipping any duplicates.
  ///
  /// [fingerprintFor] is intentionally day-level so re-importing the same
  /// FitNotes CSV is idempotent even without a real timestamp, but that
  /// means two genuinely separate sets that happen to share the same day,
  /// exercise, weight, and reps (an ordinary set of straight sets, e.g.
  /// three sets of 135 lbs × 8) would collide on that same fingerprint.
  /// Sets are inserted in list order, so a repeat occurrence within this
  /// batch gets a disambiguating suffix appended to its fingerprint instead
  /// of silently overwriting the earlier one, while the first occurrence
  /// of any signature keeps the exact same fingerprint as before, so
  /// already-imported history is unaffected.
  Future<void> appendSets(List<WorkoutSet> newSets) async {
    final db = await _database;
    final batch = db.batch();
    final seenCounts = <String, int>{};
    for (final s in newSets) {
      final base = fingerprintFor(s);
      final occurrence = seenCounts.update(
        base,
        (v) => v + 1,
        ifAbsent: () => 0,
      );
      batch.insert(
        'sets',
        _setToRow(s, occurrence: occurrence),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<int> count() async {
    final db = await _database;
    final result = await db.rawQuery('SELECT COUNT(*) AS cnt FROM sets');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Deletes everything the user has entered. Theme and units stay.
  Future<void> clear() async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete('sets');
      await txn.delete('body_measurements');
    });
    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      _dayMetadataKey,
      _modesKey,
      _algorithmsKey,
      _plateauBreakerCycleStartKey,
    ]) {
      await prefs.remove(key);
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// Saves one set the user just logged. Unlike [appendSets], a set equal to
  /// one already stored that day is kept, since 3 x 8 at one weight is normal.
  Future<void> addSet(WorkoutSet set) async {
    final db = await _database;
    await db.transaction((txn) => _insert(txn, set));
  }

  Future<void> deleteSet(WorkoutSet target) async {
    final db = await _database;
    await db.transaction((txn) => _delete(txn, target));
  }

  Future<void> updateSet(WorkoutSet old, WorkoutSet updated) async {
    final db = await _database;
    await db.transaction((txn) async {
      await _delete(txn, old);
      await _insert(txn, updated);
    });
  }

  /// Rows that share a fingerprint apart from its "dup" suffix, in suffix order.
  static Future<List<Map<String, Object?>>> _equalRows(
    Transaction txn,
    WorkoutSet s,
  ) {
    final values = <String, Object?>{
      'substr(date_iso, 1, 10)': s.date.toIso8601String().substring(0, 10),
      'exercise': s.exercise,
      'category': s.category,
      'weight': s.weight,
      'reps': s.reps,
      'distance': s.distance,
      'distance_unit': s.distanceUnit,
      'duration': s.duration,
      'comment': s.comment,
    };
    return txn.query(
      'sets',
      columns: ['fingerprint', 'date_iso'],
      // sqflite does not accept null as an argument.
      where: [
        for (final e in values.entries)
          e.value == null ? '${e.key} IS NULL' : '${e.key} = ?',
      ].join(' AND '),
      whereArgs: [...values.values.nonNulls],
      orderBy: 'length(fingerprint), fingerprint',
    );
  }

  static Future<void> _insert(Transaction txn, WorkoutSet s) async {
    final taken = {for (final r in await _equalRows(txn, s)) r['fingerprint']};
    var n = 0;
    while (taken.contains(fingerprintFor(s, occurrence: n))) {
      n++;
    }
    await txn.insert('sets', _setToRow(s, occurrence: n));
  }

  /// Deletes the row logged at the same time as [s], or the last equal one.
  /// The last equal row then takes over the freed fingerprint, so there is
  /// never a gap that would let a CSV import add the set a second time.
  static Future<void> _delete(Transaction txn, WorkoutSet s) async {
    final equal = await _equalRows(txn, s);
    if (equal.isEmpty) return;
    final last = equal.last['fingerprint'];
    final target = equal.firstWhere(
      (r) => r['date_iso'] == s.date.toIso8601String(),
      orElse: () => equal.last,
    )['fingerprint'];
    await txn.delete('sets', where: 'fingerprint = ?', whereArgs: [target]);
    if (target != last) {
      await txn.update(
        'sets',
        {'fingerprint': target},
        where: 'fingerprint = ?',
        whereArgs: [last],
      );
    }
  }

  Future<Uint8List> exportAsCsvBytes() async {
    final sets = await loadAll();
    const header =
        'Date,Exercise,Category,Weight,Weight Unit,Reps,Distance,Distance Unit,Time,Comment';
    final rows = sets.map((s) => s.toCsvRow()).join('\n');
    return const Utf8Encoder().convert('$header\n$rows\n');
  }

  /// Parses a FitNotes CSV and inserts only rows not already in the database.
  /// Returns the number of new sets added.
  ///
  /// FitNotes' Date column is day-level only: every row logged on the same
  /// day parses to the exact same midnight [DateTime]. Left alone, that
  /// makes the sets' relative order within a day undefined: SQL's
  /// `ORDER BY date_iso` has no tiebreaker, and in-memory `.sort()` calls
  /// elsewhere in the app aren't guaranteed stable on ties either, so
  /// same-day sets (and the exercises within them) can come back shuffled.
  /// CSV rows are otherwise in the order they were actually performed, so a
  /// per-day counter stamps each same-day row with an increasing
  /// millisecond offset: enough to make every set's timestamp unique and
  /// its relative order well-defined, without perturbing which calendar day
  /// it's grouped under.
  Future<int> importFromCsvText(String csvText) async {
    final rows = _parseCsv(csvText.replaceAll('\r\n', '\n'));
    if (rows.length < 2) return 0;

    final newSets = <WorkoutSet>[];
    final perDayOccurrence = <String, int>{};
    for (final p in rows.skip(1)) {
      try {
        if (p.length < 6) continue;

        final value = double.tryParse(p[3].trim()) ?? 0.0;
        // FitNotes writes "kgs" for metric users. Sets are stored in lbs.
        final weight = p[4].trim().toLowerCase().startsWith('kg')
            ? displayToLbs(value, WeightUnit.kg)
            : value;
        final reps = int.tryParse(p[5].trim()) ?? 0;
        final distance = p.length > 6 ? double.tryParse(p[6].trim()) : null;
        final distanceUnit = (p.length > 7 && p[7].trim().isNotEmpty)
            ? p[7].trim()
            : null;
        final duration = (p.length > 8 && p[8].trim().isNotEmpty)
            ? p[8].trim()
            : null;
        final comment = p.length > 9 ? p[9].trim() : '';

        final hasStrength = weight > 0 || reps > 0;
        final hasCardio = distance != null && distance > 0;
        final hasDuration = duration != null;
        if (!hasStrength && !hasCardio && !hasDuration) continue;

        final dateStr = p[0].trim();
        var date = DateTime.parse(dateStr);
        final isDateOnly =
            date.hour == 0 &&
            date.minute == 0 &&
            date.second == 0 &&
            date.millisecond == 0;
        if (isDateOnly) {
          final occurrence = perDayOccurrence.update(
            dateStr,
            (v) => v + 1,
            ifAbsent: () => 0,
          );
          date = date.add(Duration(milliseconds: occurrence));
        }

        newSets.add(
          WorkoutSet(
            date: date,
            exercise: p[1].trim(),
            category: p[2].trim(),
            weight: weight,
            reps: reps,
            distance: distance,
            distanceUnit: distanceUnit,
            duration: duration,
            comment: comment,
          ),
        );
      } catch (_) {
        continue;
      }
    }
    if (newSets.isEmpty) return 0;

    final before = await count();
    await appendSets(newSets);
    final after = await count();
    return after - before;
  }

  Future<Map<String, String>> loadTrainingModes() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_modesKey);
    if (raw == null || raw.isEmpty) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).cast<String, String>();
  }

  Future<void> saveTrainingModes(Map<String, String> modes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modesKey, jsonEncode(modes));
  }

  Future<Map<String, String>> loadProgressionAlgorithms() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_algorithmsKey);
    if (raw == null || raw.isEmpty) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).cast<String, String>();
  }

  Future<void> saveProgressionAlgorithms(Map<String, String> algorithms) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_algorithmsKey, jsonEncode(algorithms));
  }

  /// Per-exercise qualifying-session-count baseline recorded the moment an
  /// exercise's algorithm is switched to plateau-breaker, so its wave phase
  /// starts fresh from that point instead of the exercise's whole history.
  Future<Map<String, int>> loadPlateauBreakerCycleStart() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_plateauBreakerCycleStartKey);
    if (raw == null || raw.isEmpty) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).cast<String, int>();
  }

  Future<void> savePlateauBreakerCycleStart(Map<String, int> starts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_plateauBreakerCycleStartKey, jsonEncode(starts));
  }

  /// Loads whole-day metadata (comment, start/end time) keyed by "yyyy-MM-dd".
  Future<Map<String, Map<String, dynamic>>> loadDayMetadata() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_dayMetadataKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map((k, v) => MapEntry(k, (v as Map<String, dynamic>)));
  }

  Future<void> saveDayMetadata(Map<String, Map<String, dynamic>> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dayMetadataKey, jsonEncode(data));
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

  /// Day-level fingerprint used as the SQLite PRIMARY KEY and Firestore doc ID.
  /// Stable across CSV re-imports; intentionally day-level so duplicate imports
  /// are idempotent even when the original timestamp is unavailable.
  ///
  /// [occurrence] disambiguates multiple sets that would otherwise produce
  /// an identical fingerprint (same day, exercise, weight, reps, etc; e.g.
  /// a plain set of straight sets). 0 (the default) reproduces the original
  /// fingerprint exactly, so single-occurrence sets, the overwhelming
  /// majority, are unaffected; only the 2nd+ occurrence gets a suffix.
  static String fingerprintFor(WorkoutSet s, {int occurrence = 0}) {
    final d = s.date;
    final day =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final base =
        '$day|${s.exercise}|${s.category}|${s.weight}|${s.reps}'
        '|${s.distance}|${s.distanceUnit}|${s.duration}|${s.comment}';
    return occurrence == 0 ? base : '$base|dup$occurrence';
  }

  static Map<String, dynamic> _setToRow(WorkoutSet s, {int occurrence = 0}) => {
    'fingerprint': fingerprintFor(s, occurrence: occurrence),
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

  static final _rowStart = RegExp(r'\d{4}-\d{2}-\d{2}');

  /// Splits the whole text at once, because a quoted note can contain a
  /// line break. A line that starts with a date is always a new row, so one
  /// unclosed quote cannot swallow the rest of the file.
  static List<List<String>> _parseCsv(String text) {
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
      } else if (c == '\n' &&
          (!inQuotes || text.startsWith(_rowStart, i + 1))) {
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
}
