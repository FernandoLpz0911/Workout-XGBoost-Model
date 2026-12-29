import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The tables exactly as version 2 of the app made them.
const _version2 = [
  '''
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
  ''',
  '''
  CREATE TABLE body_measurements (
    id       INTEGER PRIMARY KEY AUTOINCREMENT,
    date_iso TEXT NOT NULL,
    type     TEXT NOT NULL,
    value    REAL NOT NULL
  )
  ''',
];

void main() {
  late Directory folder;
  late String path;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('repiq');
    path = '${folder.path}/repiq.db';
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => folder.delete(recursive: true));

  /// An old database with [version]'s tables, 200 lifts, 20 rides and a reading.
  Future<void> oldDatabase({int version = 2}) async {
    final db = await openDatabase(
      path,
      version: version,
      onCreate: (db, _) async {
        for (final table in _version2.take(version)) {
          await db.execute(table);
        }
      },
    );
    final batch = db.batch();
    for (var i = 0; i < 200; i++) {
      final day = DateTime(2025, 1, 1 + i ~/ 4).toIso8601String();
      batch.insert('sets', {
        'fingerprint': '$day|Squat|${i % 4 == 0 ? '' : 'dup${i % 4}'}',
        'date_iso': day,
        'exercise': 'Squat',
        'category': 'Legs',
        'weight': 100.0 + i ~/ 4,
        'reps': 5,
        'comment': 'set $i, "fine"',
      });
    }
    for (var i = 0; i < 20; i++) {
      batch.insert('sets', {
        'fingerprint': 'ride $i',
        'date_iso': DateTime(2025, 6, 1 + i, 18).toIso8601String(),
        'exercise': 'Cycling',
        'category': 'Cardio',
        'distance': 5.5,
        'distance_unit': 'mi',
        'duration': '0:20:00',
      });
    }
    if (version >= 2) {
      batch.insert('body_measurements', {
        'date_iso': '2025-01-01T08:00:00.000',
        'type': 'weight',
        'value': 180.0,
      });
    }
    await batch.commit(noResult: true);
    await db.close();
  }

  for (final version in [1, 2]) {
    test('version $version keeps every set, in order', () async {
      await oldDatabase(version: version);
      final storage = LocalStorageService(dbPath: path);
      addTearDown(storage.close);
      final sets = await storage.loadAll();
      expect(sets, hasLength(220));
      expect(sets.map((s) => s.id).toSet(), hasLength(220));
      expect(sets.take(200).map((s) => s.comment), [
        for (var i = 0; i < 200; i++) 'set $i, "fine"',
      ]);
      expect(
        sets.fold(0.0, (sum, s) => sum + s.weight * s.reps),
        [
          for (var i = 0; i < 200; i++) (100.0 + i ~/ 4) * 5,
        ].reduce((a, b) => a + b),
      );
      expect(
        [sets.last.distance, sets.last.distanceUnit, sets.last.duration],
        [5.5, 'mi', '0:20:00'],
      );
      expect(
        await storage.loadBodyMeasurements(),
        hasLength(version == 1 ? 0 : 1),
      );
    });
  }

  test(
    'day notes and exercise settings move in from the preferences',
    () async {
      await oldDatabase();
      SharedPreferences.setMockInitialValues({
        'day_metadata_v1': jsonEncode({
          '2025-01-01': {'comment': 'Leg day', 'startTime': '18:00'},
        }),
        'training_modes_v1': jsonEncode({'Squat': 'strength'}),
        'progression_algorithms_v1': jsonEncode({'Curl': 'plateauBreaker'}),
        'plateau_breaker_cycle_start_v1': jsonEncode({'Curl': 7}),
      });
      var storage = LocalStorageService(dbPath: path);
      final note = (await storage.loadDayMetadata())['2025-01-01']!;
      expect(
        [note.comment, note.startTime, note.endTime],
        ['Leg day', '18:00', null],
      );
      expect(await storage.loadTrainingModes(), {'Squat': 'strength'});
      expect(await storage.loadProgressionAlgorithms(), {
        'Curl': 'plateauBreaker',
      });
      expect(await storage.loadPlateauBreakerCycleStart(), {'Curl': 7});

      // The old copy is read once, so it cannot undo a later change.
      await storage.saveTrainingModes({});
      await storage.close();
      storage = LocalStorageService(dbPath: path);
      addTearDown(storage.close);
      expect(await storage.loadTrainingModes(), isEmpty);
    },
  );

  test('a damaged preference does not lock the user out', () async {
    await oldDatabase();
    SharedPreferences.setMockInitialValues({'day_metadata_v1': '{"2025'});
    final storage = LocalStorageService(dbPath: path);
    addTearDown(storage.close);
    expect(await storage.count(), 220);
  });

  test('a failed upgrade leaves the old database as it was', () async {
    await oldDatabase();
    final blocker = await openDatabase(path);
    await blocker.execute('CREATE TABLE days (unexpected TEXT)');
    await blocker.close();
    await expectLater(
      LocalStorageService(dbPath: path).count(),
      throwsA(isA<DatabaseException>()),
    );
    final db = await openDatabase(path);
    expect(await db.getVersion(), 2);
    expect(await db.query('sets'), hasLength(220));
    await db.close();
  });
}
