import 'dart:convert';

import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/models/day_metadata.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_storage_service.dart';

/// One file with everything the user has entered. The CSV only has the sets.
class LocalBackup {
  static const _format = 'repiq-backup';
  static const _version = 1;

  final LocalStorageService _storage;
  const LocalBackup(this._storage);

  Future<String> write() async => jsonEncode({
    'format': _format,
    'version': _version,
    'sets': [for (final s in await _storage.loadAll()) s.toJson()],
    'body': [
      for (final m in await _storage.loadBodyMeasurements())
        {
          'date': m.date.toIso8601String(),
          'type': m.type.name,
          'value': m.value,
        },
    ],
    'days': {
      for (final e in (await _storage.loadDayMetadata()).entries)
        e.key: e.value.toJson(),
    },
    'trainingModes': await _storage.loadTrainingModes(),
    'algorithms': await _storage.loadProgressionAlgorithms(),
    'cycleStarts': await _storage.loadPlateauBreakerCycleStart(),
  });

  /// Adds what is missing and never replaces or deletes, so restoring twice, or
  /// restoring an old file by mistake, does no harm. Returns the sets added.
  ///
  /// The whole file is read before anything is saved. Throws a
  /// [FormatException] if it is not a backup this version can read.
  Future<int> restore(String text) async {
    final Map<String, dynamic> file;
    final List<WorkoutSet> sets;
    final List<BodyMeasurement> body;
    final Map<String, DayMetadata> days;
    final Map<String, String> modes, algorithms;
    final Map<String, int> starts;
    try {
      file = jsonDecode(text) as Map<String, dynamic>;
      if (file['format'] != _format) throw const FormatException();
      if (file['version'] as int > _version) {
        throw const FormatException('This backup is from a newer RepIQ.');
      }
      sets = [
        for (final s in file['sets'] as List)
          WorkoutSet.fromJson(s as Map<String, dynamic>),
      ];
      body = [
        for (final m in file['body'] as List)
          BodyMeasurement(
            date: DateTime.parse(m['date'] as String),
            type: BodyMeasurementType.values.byName(m['type'] as String),
            value: (m['value'] as num).toDouble(),
          ),
      ];
      days = {
        for (final e in (file['days'] as Map<String, dynamic>).entries)
          e.key: DayMetadata.fromJson(e.value as Map<String, dynamic>),
      };
      modes = Map.from(file['trainingModes'] as Map);
      algorithms = Map.from(file['algorithms'] as Map);
      starts = Map.from(file['cycleStarts'] as Map);
    } on FormatException catch (e) {
      throw FormatException(
        e.message.startsWith('This backup')
            ? e.message
            : 'That file is not a RepIQ backup.',
      );
    } on TypeError {
      throw const FormatException('That backup is damaged.');
    } on ArgumentError {
      throw const FormatException('That backup is damaged.');
    }

    final before = await _storage.count();
    await _storage.appendSets(sets);

    final known = {
      for (final m in await _storage.loadBodyMeasurements())
        (m.date, m.type, m.value),
    };
    for (final m in body) {
      if (known.add((m.date, m.type, m.value))) {
        await _storage.addBodyMeasurement(m);
      }
    }
    final notes = await _storage.loadDayMetadata();
    for (final e in days.entries) {
      if (!notes.containsKey(e.key)) {
        await _storage.saveDayMetadata(e.key, e.value);
      }
    }
    await _storage.saveTrainingModes({
      ...modes,
      ...await _storage.loadTrainingModes(),
    });
    // Both or neither, because the start only means something with its setting.
    final kept = await _storage.loadProgressionAlgorithms();
    await _storage.savePlateauBreakerCycleStart({
      for (final e in starts.entries)
        if (!kept.containsKey(e.key)) e.key: e.value,
      ...await _storage.loadPlateauBreakerCycleStart(),
    });
    await _storage.saveProgressionAlgorithms({...algorithms, ...kept});
    return await _storage.count() - before;
  }
}
