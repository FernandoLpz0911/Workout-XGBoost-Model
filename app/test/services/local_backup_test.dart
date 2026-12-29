import 'package:flutter_test/flutter_test.dart';
import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/models/day_metadata.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_backup.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalStorageService storage;
  final day = DateTime(2026, 3, 1, 18);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage = LocalStorageService(dbPath: inMemoryDatabasePath);
  });
  tearDown(() => storage.close());

  Future<void> fill() async {
    // Straight sets are equal except for the time.
    for (var i = 0; i < 3; i++) {
      await storage.addSet(
        WorkoutSet(
          date: day.add(Duration(minutes: i)),
          exercise: 'Squat',
          category: 'Legs',
          weight: 225,
          reps: 5,
          comment: 'said "easy", twice',
        ),
      );
    }
    await storage.addBodyMeasurement(
      BodyMeasurement(date: day, type: BodyMeasurementType.bodyFat, value: 18),
    );
    await storage.saveDayMetadata(
      '2026-03-01',
      const DayMetadata(comment: 'Leg day'),
    );
    await storage.saveTrainingModes({'Squat': 'strength'});
    await storage.saveProgressionAlgorithms({'Squat': 'plateauBreaker'});
    await storage.savePlateauBreakerCycleStart({'Squat': 4});
  }

  test('a cleared app gets everything back', () async {
    await fill();
    final backup = LocalBackup(storage);
    final file = await backup.write();
    await storage.clear();
    expect(await backup.restore(file), 3);
    expect(await backup.write(), file);
  });

  test('restoring twice adds nothing', () async {
    await fill();
    final backup = LocalBackup(storage);
    final file = await backup.write();
    expect(await backup.restore(file), 0);
    expect(await backup.write(), file);
  });

  test('newer notes and settings are kept', () async {
    await fill();
    final backup = LocalBackup(storage);
    final file = await backup.write();
    await storage.saveDayMetadata(
      '2026-03-01',
      const DayMetadata(comment: 'Edited later'),
    );
    await storage.saveProgressionAlgorithms({'Squat': 'standard'});
    await storage.savePlateauBreakerCycleStart({});
    await backup.restore(file);
    final notes = await storage.loadDayMetadata();
    expect(notes['2026-03-01']!.comment, 'Edited later');
    expect(await storage.loadProgressionAlgorithms(), {'Squat': 'standard'});
    expect(await storage.loadPlateauBreakerCycleStart(), isEmpty);
  });

  const badFiles = {
    'text': 'not a RepIQ backup',
    '{"some": "json"}': 'not a RepIQ backup',
    '[]': 'damaged',
    '{"format": "repiq-backup", "version": 2}': 'newer RepIQ',
    '{"format": "repiq-backup", "version": 1, "sets": [{}]}': 'damaged',
    '{"format": "repiq-backup", "version": 1, "sets": [], '
            '"body": [{"date": "2026-01-01", "type": "height", "value": 1}]}':
        'damaged',
  };
  badFiles.forEach((text, message) {
    test('refuses $text', () async {
      await expectLater(
        LocalBackup(storage).restore(text),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
      expect(await storage.count(), 0);
    });
  });
}
