import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:repiq/models/day_metadata.dart';
import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_backup.dart';
import 'package:repiq/services/local_recommendation_engine.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:repiq/services/notification_service.dart';

export '../models/recommendation_models.dart'
    show TrainingMode, ProgressionAlgorithm;

class _RecParams {
  final String exercise;
  final List<Map<String, dynamic>> setsJson;
  final String mode;
  final String algorithm;
  final int cycleStart;
  final double plate;
  const _RecParams(
    this.exercise,
    this.setsJson,
    this.mode,
    this.algorithm,
    this.cycleStart,
    this.plate,
  );
}

Recommendation _computeRec(_RecParams p) {
  final sets = p.setsJson.map(WorkoutSet.fromJson).toList();
  return LocalRecommendationEngine.recommend(
    exercise: p.exercise,
    allHistory: sets,
    mode: p.mode == 'strength'
        ? TrainingMode.strength
        : TrainingMode.hypertrophy,
    algorithm: p.algorithm == 'plateauBreaker'
        ? ProgressionAlgorithm.plateauBreaker
        : ProgressionAlgorithm.standard,
    plateauBreakerCycleStart: p.cycleStart,
    plate: p.plate,
  );
}

/// Categorizes an exercise so the UI shows the right input fields and the
/// recommendation engine knows which algorithm to apply.
enum ExerciseType { strength, cardio, passive }

/// Maps a category string to [ExerciseType]. Defaults to [ExerciseType.strength]
/// for any unrecognised category.
ExerciseType exerciseTypeOf(String category) {
  if (category == 'Cardio') return ExerciseType.cardio;
  if (category == 'Passive') return ExerciseType.passive;
  return ExerciseType.strength;
}

/// One exercise entry in today's live session.
/// Holds the recommendation (computed async), current training mode, and all
/// sets logged so far today.
class SessionExercise {
  final String exercise;
  final String category;

  TrainingMode trainingMode;

  ProgressionAlgorithm progressionAlgorithm;

  Recommendation? recommendation;

  String? recError;

  final List<WorkoutSet> sets = [];

  SessionExercise({
    required this.exercise,
    required this.category,
    this.trainingMode = TrainingMode.hypertrophy,
    this.progressionAlgorithm = ProgressionAlgorithm.standard,
  });
}

/// Central state for the log tab.
///
/// Owns today's [session] list, the full workout [history], and the exercise
/// dictionary used to populate the add-exercise dialog. All persistence goes
/// through [LocalStorageService]; recommendations are computed via
/// [LocalRecommendationEngine] in a [compute] isolate.
class LogViewModel extends ChangeNotifier with WidgetsBindingObserver {
  final LocalStorageService _storage;

  Map<String, List<String>> exerciseDict = {};
  bool isDictLoading = true;

  final List<SessionExercise> session = [];

  List<WorkoutSet> history = [];
  bool isHistoryLoading = false;

  bool isImporting = false;

  /// What the last import, export or restore did, shown in Settings.
  ({String text, bool failed})? lastAction;

  int localSetCount = 0;

  Map<String, TrainingMode> _trainingModes = {};

  Map<String, ProgressionAlgorithm> _progressionAlgorithms = {};

  /// Qualifying-session-count baseline recorded the moment an exercise's
  /// algorithm was switched to plateau-breaker, so [LocalRecommendationEngine]
  /// can count sessions relative to that switch instead of the exercise's
  /// whole history. Absent entries default to 0 (the old whole-history count).
  Map<String, int> _plateauBreakerCycleStart = {};

  Map<String, DayMetadata> _dayMetadata = {};

  SharedPreferences? _prefs;

  Map<String, List<WorkoutSet>>? _historyByDateCache;

  /// The day [session] belongs to.
  String _sessionDay = '';

  static const _presetExercises = <String, List<String>>{
    'Back': [
      'Barbell Row',
      'Deadlift',
      'Face Pull',
      'Hyperextension',
      'Lat Pulldown',
      'Pull Up',
      'Seated Cable Row',
      'Single Arm Dumbbell Row',
      'T-Bar Row',
    ],
    'Biceps': [
      'Barbell Curl',
      'Cable Curl',
      'Concentration Curl',
      'Dumbbell Curl',
      'EZ Bar Curl',
      'Hammer Curl',
      'Incline Dumbbell Curl',
      'Preacher Curl',
    ],
    'Cardio': [
      'Cycling',
      'Elliptical',
      'General Running',
      'Jump Rope',
      'Rowing Machine',
      'Stair Climber',
      'Swimming',
    ],
    'Chest': [
      'Bench Press',
      'Cable Fly',
      'Chest Dip',
      'Decline Bench Press',
      'Dumbbell Fly',
      'Incline Bench Press',
      'Incline Dumbbell Press',
      'Pec Deck',
      'Push Up',
    ],
    'Core': [
      'Ab Wheel',
      'Cable Crunch',
      'Crunch',
      'Hanging Leg Raise',
      'Leg Raise',
      'Plank',
      'Russian Twist',
      'Side Plank',
    ],
    'Forearms': [
      'Barbell Wrist Curl',
      'Farmer\'s Walk',
      'Reverse Curl',
      'Reverse Wrist Curl',
    ],
    'Legs': [
      'Bulgarian Split Squat',
      'Calf Raise',
      'Glute Bridge',
      'Hack Squat',
      'Leg Curl',
      'Leg Extension',
      'Leg Press',
      'Lunge',
      'Romanian Deadlift',
      'Squat',
    ],
    'Passive': ['Foam Rolling', 'Ice Bath', 'Sauna', 'Stretching'],
    'Shoulders': [
      'Arnold Press',
      'Front Raise',
      'Lateral Raise',
      'Overhead Press',
      'Rear Delt Fly',
      'Shrug',
      'Upright Row',
    ],
    'Triceps': [
      'Cable Tricep Pushdown',
      'Close Grip Bench Press',
      'Diamond Push Up',
      'Overhead Tricep Extension',
      'Skull Crusher',
      'Tricep Dip',
    ],
  };

  static final _alwaysCategories = _presetExercises.keys.toSet();

  static const _sessionOrderKey = 'session_order_v1';
  static const _sessionOrderDateKey = 'session_order_date_v1';

  static const _plateauBreakerSeedKey = 'plateau_breaker_seed_applied_v1';

  /// Isolation lifts that tend to stall early.
  /// They are set to [ProgressionAlgorithm.plateauBreaker] once, the first time
  /// this runs, for whichever of these the user actually has logged.
  static const _plateauBreakerCandidates = <String>{
    'Dumbbell Curl',
    'EZ-Bar Reverse Curl',
    'EZ-Bar Preacher Curl',
    'Cable Overhead Triceps Extension',
    'Back Extension',
  };

  LogViewModel({LocalStorageService? storage})
    : _storage = storage ?? LocalStorageService() {
    WidgetsBinding.instance.addObserver(this);
    open();
  }

  TrainingMode trainingModeFor(String exercise) =>
      _trainingModes[exercise] ?? TrainingMode.hypertrophy;

  void setTrainingMode(int index, TrainingMode mode) {
    session[index].trainingMode = mode;
    _trainingModes[session[index].exercise] = mode;
    _saveTrainingModes();
    _applyRec(session[index]);
    notifyListeners();
  }

  ProgressionAlgorithm progressionAlgorithmFor(String exercise) =>
      _progressionAlgorithms[exercise] ?? ProgressionAlgorithm.standard;

  List<String> get allCategories {
    final cats = <String>{...exerciseDict.keys, ..._alwaysCategories};
    return cats.toList()..sort();
  }

  List<String> exercisesFor(String category) {
    final fromHistory = exerciseDict[category] ?? <String>[];
    final presets = _presetExercises[category] ?? <String>[];
    return <String>{...fromHistory, ...presets}.toList()..sort();
  }

  Map<String, List<WorkoutSet>> get historyByDate {
    if (_historyByDateCache != null) return _historyByDateCache!;
    final grouped = <String, List<WorkoutSet>>{};
    for (final s in history) {
      grouped.putIfAbsent(_fmtDate(s.date), () => []).add(s);
    }
    _historyByDateCache = grouped;
    return grouped;
  }

  void _invalidateHistoryCache() => _historyByDateCache = null;

  /// True when the database could not be opened. Nothing is deleted then, and
  /// [open] can be tried again.
  bool failedToOpen = false;

  Future<void> open() async {
    isDictLoading = true;
    failedToOpen = false;
    notifyListeners();
    try {
      _prefs = await SharedPreferences.getInstance();
      await _loadHistory();
      await _loadTrainingModes();
      await _loadProgressionAlgorithms();
      await _loadPlateauBreakerCycleStart();
      await _seedPlateauBreakerAlgorithmsIfNeeded();
      await _loadDayMetadata();
      _rebuildDict();
      _loadTodaySession();
      isDictLoading = false;
    } catch (e) {
      debugPrint('Could not open the database: $e');
      failedToOpen = true;
    }
    notifyListeners();
  }

  Future<void> _loadTrainingModes() async {
    final raw = await _storage.loadTrainingModes();
    _trainingModes = raw.map(
      (k, v) => MapEntry(
        k,
        v == 'strength' ? TrainingMode.strength : TrainingMode.hypertrophy,
      ),
    );
  }

  void _saveTrainingModes() {
    _storage.saveTrainingModes(
      _trainingModes.map((k, v) => MapEntry(k, v.name)),
    );
  }

  Future<void> _loadProgressionAlgorithms() async {
    final raw = await _storage.loadProgressionAlgorithms();
    _progressionAlgorithms = raw.map(
      (k, v) => MapEntry(
        k,
        v == 'plateauBreaker'
            ? ProgressionAlgorithm.plateauBreaker
            : ProgressionAlgorithm.standard,
      ),
    );
  }

  void _saveProgressionAlgorithms() {
    _storage.saveProgressionAlgorithms(
      _progressionAlgorithms.map((k, v) => MapEntry(k, v.name)),
    );
  }

  int plateauBreakerCycleStartFor(String exercise) =>
      _plateauBreakerCycleStart[exercise] ?? 0;

  Future<void> _loadPlateauBreakerCycleStart() async {
    _plateauBreakerCycleStart = await _storage.loadPlateauBreakerCycleStart();
  }

  void _savePlateauBreakerCycleStart() {
    _storage.savePlateauBreakerCycleStart(_plateauBreakerCycleStart);
  }

  /// Records today's qualifying-session-count as [exercise]'s plateau-breaker
  /// cycle baseline. Call it exactly when the algorithm is switched to
  /// [ProgressionAlgorithm.plateauBreaker], so the wave phase starts fresh
  /// from this point instead of counting sessions logged before the switch.
  void _startPlateauBreakerCycle(String exercise) {
    _plateauBreakerCycleStart[exercise] =
        LocalRecommendationEngine.qualifyingSessionCount(exercise, history);
    _savePlateauBreakerCycleStart();
  }

  /// One-time migration: assigns [ProgressionAlgorithm.plateauBreaker] to
  /// any [_plateauBreakerCandidates] the user has actually logged, without
  /// overriding an algorithm they've already chosen for that exercise.
  /// Runs at most once per install (tracked via [_plateauBreakerSeedKey]),
  /// so it never re-applies after the user changes their mind.
  Future<void> _seedPlateauBreakerAlgorithmsIfNeeded() async {
    final prefs = _prefs;
    if (prefs == null || prefs.getBool(_plateauBreakerSeedKey) == true) {
      return;
    }
    var changed = false;
    final loggedExercises = history.map((s) => s.exercise).toSet();
    for (final ex in _plateauBreakerCandidates) {
      if (loggedExercises.contains(ex) &&
          !_progressionAlgorithms.containsKey(ex)) {
        _progressionAlgorithms[ex] = ProgressionAlgorithm.plateauBreaker;
        // Start the wave fresh from this silent seed rather than counting
        // sessions logged long before plateau-breaker existed.
        _startPlateauBreakerCycle(ex);
        changed = true;
      }
    }
    if (changed) _saveProgressionAlgorithms();
    await prefs.setBool(_plateauBreakerSeedKey, true);
  }

  Future<void> _loadDayMetadata() async {
    _dayMetadata = await _storage.loadDayMetadata();
  }

  DayMetadata dayMetadataFor(String dateKey) =>
      _dayMetadata[dateKey] ?? const DayMetadata();

  Future<bool> setDayMetadata(String dateKey, DayMetadata meta) => _write(
    () => _storage.saveDayMetadata(dateKey, meta),
    (_) => meta.isEmpty
        ? _dayMetadata.remove(dateKey)
        : _dayMetadata[dateKey] = meta,
  );

  void _rebuildDict() {
    final map = <String, Set<String>>{};
    for (final s in history) {
      map.putIfAbsent(s.category, () => {}).add(s.exercise);
    }
    exerciseDict = map.map(
      (cat, exSet) => MapEntry(cat, exSet.toList()..sort()),
    );
  }

  /// The app can stay open for days, so yesterday's workout is put away the
  /// next time it is opened. A workout that runs past midnight is left alone.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) startNewDayIfNeeded(DateTime.now());
  }

  void startNewDayIfNeeded(DateTime now) {
    if (isDictLoading || _sessionDay == _fmtDate(now)) return;
    final stillTraining = session.any(
      (ex) => ex.sets.any((s) => now.difference(s.date).inHours < 3),
    );
    if (stillTraining) return;
    _loadTodaySession(now);
    notifyListeners();
  }

  void _loadTodaySession([DateTime? now]) {
    session.clear();
    final today = _sessionDay = _fmtDate(now ?? DateTime.now());
    final todaySets = history.where((s) => _fmtDate(s.date) == today).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    for (final s in todaySets) {
      var idx = session.indexWhere(
        (e) => e.exercise == s.exercise && e.category == s.category,
      );
      if (idx == -1) {
        final ex = SessionExercise(
          exercise: s.exercise,
          category: s.category,
          trainingMode: trainingModeFor(s.exercise),
          progressionAlgorithm: progressionAlgorithmFor(s.exercise),
        );
        _applyRec(ex);
        session.add(ex);
        idx = session.length - 1;
      }
      session[idx].sets.add(s);
    }

    final prefs = _prefs;
    if (prefs != null && prefs.getString(_sessionOrderDateKey) == today) {
      final savedOrder = prefs.getStringList(_sessionOrderKey) ?? [];
      for (final entry in savedOrder) {
        final sep = entry.indexOf('|||');
        if (sep == -1) continue;
        final exercise = entry.substring(0, sep);
        final category = entry.substring(sep + 3);
        if (!session.any(
          (e) => e.exercise == exercise && e.category == category,
        )) {
          final ex = SessionExercise(
            exercise: exercise,
            category: category,
            trainingMode: trainingModeFor(exercise),
            progressionAlgorithm: progressionAlgorithmFor(exercise),
          );
          _applyRec(ex);
          session.add(ex);
        }
      }
      if (savedOrder.isNotEmpty) {
        session.sort((a, b) {
          final aKey = '${a.exercise}|||${a.category}';
          final bKey = '${b.exercise}|||${b.category}';
          final ai = savedOrder.indexOf(aKey);
          final bi = savedOrder.indexOf(bKey);
          if (ai == -1 && bi == -1) return 0;
          if (ai == -1) return 1;
          if (bi == -1) return -1;
          return ai.compareTo(bi);
        });
      }
    }
  }

  void _saveSessionOrder() async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final today = _fmtDate(DateTime.now());
    final order = session.map((e) => '${e.exercise}|||${e.category}').toList();
    await prefs.setString(_sessionOrderDateKey, today);
    await prefs.setStringList(_sessionOrderKey, order);
  }

  double _plate = 2.5;

  /// The smallest weight step in lbs. It can change while a workout is open.
  void usePlate(double lbs) {
    if (lbs == _plate) return;
    _plate = lbs;
    session.forEach(_applyRec);
  }

  void _applyRec(SessionExercise ex) {
    if (exerciseTypeOf(ex.category) != ExerciseType.strength) return;
    final params = _RecParams(
      ex.exercise,
      history
          .where((s) => s.exercise == ex.exercise)
          .map((s) => s.toJson())
          .toList(),
      ex.trainingMode.name,
      ex.progressionAlgorithm.name,
      plateauBreakerCycleStartFor(ex.exercise),
      _plate,
    );
    compute(_computeRec, params)
        .then((rec) {
          if (!hasListeners) return;
          ex.recommendation = rec;
          notifyListeners();
        })
        .catchError((_) {
          if (!hasListeners) return;
          ex.recError = 'Could not compute recommendation.';
          notifyListeners();
        });
  }

  /// The sets of [exercise] on the last day before today, oldest first.
  List<WorkoutSet> lastTime(String exercise) {
    final earlier = history
        .where((s) => s.exercise == exercise && _fmtDate(s.date) != _sessionDay)
        .toList();
    if (earlier.isEmpty) return [];
    final day = _fmtDate(earlier.first.date);
    return earlier.where((s) => _fmtDate(s.date) == day).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  /// Exercises logged most recently, without the ones already in [session].
  List<(String category, String exercise)> recentExercises({int limit = 8}) {
    final open = {for (final e in session) (e.category, e.exercise)};
    final recent = <(String, String)>{};
    for (final s in history) {
      final e = (s.category, s.exercise);
      if (!open.contains(e)) recent.add(e);
      if (recent.length == limit) break;
    }
    return recent.toList();
  }

  void addExercise(String category, String exercise) {
    if (session.any((e) => e.exercise == exercise && e.category == category)) {
      return;
    }
    final ex = SessionExercise(
      exercise: exercise,
      category: category,
      trainingMode: trainingModeFor(exercise),
      progressionAlgorithm: progressionAlgorithmFor(exercise),
    );
    _applyRec(ex);
    session.add(ex);
    _saveSessionOrder();
    notifyListeners();
  }

  void setProgressionAlgorithm(int index, ProgressionAlgorithm algorithm) {
    final ex = session[index];
    if (ex.progressionAlgorithm == algorithm) return;
    ex.progressionAlgorithm = algorithm;
    _progressionAlgorithms[ex.exercise] = algorithm;
    _saveProgressionAlgorithms();
    if (algorithm == ProgressionAlgorithm.plateauBreaker) {
      _startPlateauBreakerCycle(ex.exercise);
    }
    _applyRec(ex);
    notifyListeners();
  }

  /// Writes to the phone first and changes the screen only if that worked, so
  /// the app never shows something that would be gone after a restart.
  Future<bool> _write<T>(
    Future<T> Function() write,
    void Function(T saved) apply,
  ) async {
    final T saved;
    try {
      saved = await write();
    } catch (e) {
      debugPrint('Write failed: $e');
      return false;
    }
    apply(saved);
    _invalidateHistoryCache();
    localSetCount = history.length;
    notifyListeners();
    return true;
  }

  /// These return false when the phone could not save the change. Show that with
  /// `tellIfNotSaved`.
  Future<bool> logSet(SessionExercise ex, WorkoutSet set) =>
      _write(() => _storage.addSet(set), (saved) {
        ex.sets.add(saved);
        history.insert(0, saved);
        _scheduleReminderIfNeeded();
      });

  void _scheduleReminderIfNeeded() async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final today = _fmtDate(DateTime.now());
    if (prefs.getString('last_notif_day') == today) return;
    await prefs.setString('last_notif_day', today);
    NotificationService.scheduleWorkoutReminder();
  }

  Future<bool> updateSet(WorkoutSet old, WorkoutSet updated) =>
      _write(() => _storage.updateSet(old.id!, updated), (saved) {
        final hi = history.indexOf(old);
        if (hi != -1) history[hi] = saved;
        for (final ex in session) {
          final si = ex.sets.indexOf(old);
          if (si == -1) continue;
          ex.sets[si] = saved;
          break;
        }
        _refreshRec(updated.exercise);
      });

  Future<bool> deleteSet(WorkoutSet set) =>
      _write(() => _storage.deleteSets([set]), (_) {
        history.remove(set);
        for (final ex in session) {
          if (ex.sets.remove(set)) break;
        }
        _refreshRec(set.exercise);
      });

  /// Puts back a set that [deleteSet] removed.
  Future<bool> restoreSet(WorkoutSet set) =>
      _write(() => _storage.addSet(set), (saved) {
        final older = history.indexWhere((s) => s.date.isBefore(set.date));
        history.insert(older == -1 ? history.length : older, saved);
        if (_fmtDate(set.date) == _sessionDay) {
          for (final ex in session) {
            if (ex.exercise == set.exercise && ex.category == set.category) {
              ex.sets.add(saved);
              ex.sets.sort((a, b) => a.date.compareTo(b.date));
              break;
            }
          }
        }
        _refreshRec(set.exercise);
      });

  Future<bool> removeExercise(SessionExercise ex) =>
      _write(() => _storage.deleteSets(ex.sets), (_) {
        session.remove(ex);
        ex.sets.forEach(history.remove);
        _saveSessionOrder();
      });

  void _refreshRec(String exercise) {
    for (final ex in session) {
      if (ex.exercise == exercise) _applyRec(ex);
    }
  }

  Future<void> _loadHistory() async {
    isHistoryLoading = true;
    notifyListeners();
    try {
      // loadAll() returns sets oldest-first with same-day ties already
      // broken by insertion order. List.sort isn't guaranteed stable, so
      // sorting straight to newest-first here could reshuffle same-day
      // sets (very common for FitNotes imports, which only carry a
      // day-level date): decorate with the pre-sort index and use it as
      // an explicit tiebreaker instead, which keeps each day's sets in
      // their original (performed) order no matter how large the list is.
      final loaded = await _storage.loadAll();
      final indexed = loaded.asMap().entries.toList()
        ..sort((a, b) {
          final byDate = b.value.date.compareTo(a.value.date);
          return byDate != 0 ? byDate : a.key.compareTo(b.key);
        });
      history = indexed.map((e) => e.value).toList();
      _invalidateHistoryCache();
      localSetCount = history.length;
    } finally {
      isHistoryLoading = false;
      notifyListeners();
    }
  }

  Future<void> importCsvText(String csvText) => _import(() async {
    final (:added, :skipped) = await _storage.importFromCsvText(csvText);
    final result = added > 0
        ? 'Imported ${_count(added, 'set')}.'
        : 'No new sets in that file.';
    return skipped == 0
        ? result
        : '$result ${_count(skipped, 'row')} could not be read.';
  });

  Future<void> restoreBackup(String text) => _import(() async {
    final added = await LocalBackup(_storage).restore(text);
    return 'Backup restored. ${_count(added, 'set')} added, nothing replaced.';
  });

  static String _count(int n, String thing) => '$n $thing${n == 1 ? '' : 's'}';

  Future<void> _import(Future<String> Function() read) async {
    isImporting = true;
    lastAction = null;
    notifyListeners();
    try {
      final before = localSetCount;
      final text = await read();
      await _loadHistory();
      await _loadTrainingModes();
      await _loadProgressionAlgorithms();
      await _loadPlateauBreakerCycleStart();
      await _loadDayMetadata();
      _rebuildDict();
      _loadTodaySession();
      lastAction = (text: text, failed: false);
      if (localSetCount > before) {
        NotificationService.scheduleWorkoutReminder();
      }
    } on FormatException catch (e) {
      lastAction = (text: e.message, failed: true);
    } catch (e) {
      debugPrint('Import failed: $e');
      reportFailure('That file could not be imported.');
    } finally {
      isImporting = false;
      notifyListeners();
    }
  }

  Future<Uint8List> exportCsv() => _storage.exportAsCsvBytes();

  Future<Uint8List> exportBackup() async =>
      utf8.encode(await LocalBackup(_storage).write());

  void reportFailure(String text) {
    lastAction = (text: text, failed: true);
    notifyListeners();
  }

  void dismissLastAction() {
    lastAction = null;
    notifyListeners();
  }

  Future<void> clearLocalData() async {
    await _storage.clear();
    NotificationService.cancelWorkoutReminder();
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.remove(_sessionOrderKey);
    await prefs.remove(_sessionOrderDateKey);
    _dayMetadata = {};
    _trainingModes = {};
    _progressionAlgorithms = {};
    _plateauBreakerCycleStart = {};
    await _loadHistory();
    _rebuildDict();
    session.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  static String _fmtDate(DateTime d) => fmtDate(d);

  /// "yyyy-MM-dd" key used throughout the app for [historyByDate] and
  /// [dayMetadataFor] lookups.
  static String fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
