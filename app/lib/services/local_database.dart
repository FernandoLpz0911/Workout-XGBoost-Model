import 'dart:convert';

import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// Opens the database and brings older ones up to date.
///
/// Version 1 had sets, version 2 added body readings. Both used a text built
/// from the set itself as its key. Version 3 gives every set an id and takes in
/// the day notes and exercise settings, which used to be JSON in the app's
/// preferences.
///
/// sqflite runs each upgrade in one transaction, so if anything fails the old
/// database stays as it was.
Future<Database> openLocalDatabase(String? path) async => openDatabase(
  path ?? join(await getDatabasesPath(), 'repiq.db'),
  version: 3,
  onCreate: (db, _) async {
    await db.execute(_bodyMeasurements);
    await _createVersion3(db);
  },
  onUpgrade: (db, from, _) async {
    if (from < 2) await db.execute(_bodyMeasurements);
    await db.execute('ALTER TABLE sets RENAME TO old_sets');
    await _createVersion3(db);
    await db.execute('''
      INSERT INTO sets ($_setColumns)
      SELECT $_setColumns FROM old_sets ORDER BY date_iso, rowid
    ''');
    await db.execute('DROP TABLE old_sets');
  },
);

const _setColumns =
    'date_iso, exercise, category, weight, reps, distance, distance_unit, '
    'duration, comment';

const _bodyMeasurements = '''
  CREATE TABLE body_measurements (
    id       INTEGER PRIMARY KEY AUTOINCREMENT,
    date_iso TEXT NOT NULL,
    type     TEXT NOT NULL,
    value    REAL NOT NULL
  )
''';

Future<void> _createVersion3(Database db) async {
  await db.execute('''
    CREATE TABLE sets (
      id            INTEGER PRIMARY KEY AUTOINCREMENT,
      date_iso      TEXT NOT NULL,
      exercise      TEXT NOT NULL,
      category      TEXT NOT NULL,
      weight        REAL NOT NULL DEFAULT 0,
      reps          INTEGER NOT NULL DEFAULT 0,
      distance      REAL,
      distance_unit TEXT,
      duration      TEXT,
      comment       TEXT NOT NULL DEFAULT ''
    )
  ''');
  await db.execute('CREATE INDEX sets_by_date ON sets (date_iso)');
  await db.execute('''
    CREATE TABLE days (
      day        TEXT PRIMARY KEY,
      comment    TEXT NOT NULL DEFAULT '',
      start_time TEXT,
      end_time   TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE exercise_settings (
      exercise      TEXT PRIMARY KEY,
      training_mode TEXT,
      algorithm     TEXT,
      cycle_start   INTEGER
    )
  ''');
  await _movePreferences(db);
}

const oldPreferenceKeys = [
  'day_metadata_v1',
  'training_modes_v1',
  'progression_algorithms_v1',
  'plateau_breaker_cycle_start_v1',
];

Future<void> _movePreferences(Database db) async {
  final prefs = await SharedPreferences.getInstance();
  final [days, modes, algorithms, starts] = [
    for (final key in oldPreferenceKeys) _readMap(prefs.getString(key)),
  ];
  for (final MapEntry(key: day, value: note) in days.entries) {
    await db.insert('days', {
      'day': day,
      'comment': note['comment'] ?? '',
      'start_time': note['startTime'],
      'end_time': note['endTime'],
    });
  }
  for (final e in {...modes.keys, ...algorithms.keys, ...starts.keys}) {
    await db.insert('exercise_settings', {
      'exercise': e,
      'training_mode': modes[e],
      'algorithm': algorithms[e],
      'cycle_start': starts[e],
    });
  }
}

/// A damaged preference must not keep the whole database from opening.
Map<String, dynamic> _readMap(String? json) {
  try {
    return jsonDecode(json ?? '{}') as Map<String, dynamic>;
  } on FormatException {
    return {};
  }
}
