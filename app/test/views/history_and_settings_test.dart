import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/models/day_metadata.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/theme/app_theme.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/history_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalStorageService storage;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage = LocalStorageService(dbPath: inMemoryDatabasePath);
  });

  tearDown(() => storage.close());

  WorkoutSet bench(DateTime date, {double weight = 135}) => WorkoutSet(
    date: date,
    exercise: 'Bench Press',
    category: 'Chest',
    weight: weight,
    reps: 8,
  );

  Future<LogViewModel> open() async {
    final vm = LogViewModel(storage: storage);
    while (vm.isDictLoading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return vm;
  }

  testWidgets('a set deleted from History can be put back', (tester) async {
    final day = DateTime.now().subtract(const Duration(days: 2));
    late LogViewModel vm;
    await tester.runAsync(() async {
      await storage.addSet(bench(day));
      vm = await open();
    });
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: vm),
          ChangeNotifierProvider(create: (_) => UnitsController()),
        ],
        child: MaterialApp(
          theme: AppThemes.of(AppThemeId.values.first).data,
          home: const Scaffold(body: HistoryView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (find.byTooltip('Delete').evaluate().isEmpty) {
      await tester.tap(find.byType(ExpansionTile).first);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(vm.history, isEmpty);

    await tester.tap(find.text('Undo'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    expect(vm.history, hasLength(1));
    expect(await tester.runAsync(storage.count), 1);
  });

  test('a restored set goes back to its place in the history', () async {
    final now = DateTime.now();
    for (var days = 1; days <= 3; days++) {
      await storage.addSet(bench(now.subtract(Duration(days: days))));
    }
    final vm = await open();
    final before = List.of(vm.history);
    vm.deleteHistorySet(before[1]);
    vm.restoreHistorySet(before[1]);
    expect(vm.history, before);
    expect(await storage.count(), 3);
    vm.dispose();
  });

  test('clearing removes body readings, day notes and settings too', () async {
    final now = DateTime.now();
    await storage.addSet(bench(now));
    await storage.addBodyMeasurement(
      BodyMeasurement(date: now, type: BodyMeasurementType.weight, value: 180),
    );
    await storage.saveTrainingModes({'Bench Press': 'strength'});
    final vm = await open();
    final today = LogViewModel.fmtDate(now);
    vm.setDayMetadata(today, const DayMetadata(comment: 'Tired'));

    await storage.clear();
    expect(await storage.count(), 0);
    expect(await storage.loadBodyMeasurements(), isEmpty);
    expect(await storage.loadDayMetadata(), isEmpty);
    expect(await storage.loadTrainingModes(), isEmpty);
    vm.dispose();
  });

  test("yesterday's workout is put away when the app comes back", () async {
    final now = DateTime.now();
    await storage.addSet(bench(now));
    final vm = await open();
    expect(vm.session, hasLength(1));

    vm.startNewDayIfNeeded(now.add(const Duration(days: 1)));
    expect(vm.session, isEmpty);
    expect(vm.history, hasLength(1));
    vm.dispose();
  });

  test('a workout that runs past midnight stays open', () async {
    final midnight = DateTime.now().add(const Duration(days: 1));
    final vm = await open();
    vm.addExercise('Cardio', 'Cycling');
    vm.session.first.sets.add(
      bench(midnight.subtract(const Duration(minutes: 20))),
    );
    vm.startNewDayIfNeeded(midnight);
    expect(vm.session, hasLength(1));
    vm.dispose();
  });
}
