import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:repiq/services/rest_timer.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/theme/app_theme.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log_view.dart';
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
    SharedPreferences.setMockInitialValues({
      'rest_timer_auto_start': false,
      // Already scheduled today, so no notification plugin is needed.
      'last_notif_day': LogViewModel.fmtDate(DateTime.now()),
    });
    storage = LocalStorageService(dbPath: inMemoryDatabasePath);
  });

  tearDown(() => storage.close());

  /// Database calls and the suggestion run on real time, not test time.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openLog(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        key: UniqueKey(),
        providers: [
          ChangeNotifierProvider(create: (_) => LogViewModel(storage: storage)),
          ChangeNotifierProvider(create: (_) => RestTimer()),
          ChangeNotifierProvider(create: (_) => UnitsController()),
        ],
        child: MaterialApp(
          theme: AppThemes.of(AppThemeId.values.first).data,
          home: const LogView(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.pumpAndSettle();
  }

  Future<void> addExercise(
    WidgetTester tester,
    String category,
    String exercise,
  ) async {
    await tester.tap(find.text('Add Exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter custom exercise'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), category);
    await tester.enterText(find.byType(TextField).at(1), exercise);
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
  }

  Future<void> logBefore(WidgetTester tester, double weight, int reps) async {
    final day = DateTime.now().subtract(const Duration(days: 3));
    await tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await storage.addSet(
          WorkoutSet(
            date: day.add(Duration(minutes: i)),
            exercise: 'Bench Press',
            category: 'Chest',
            weight: weight,
            reps: reps,
          ),
        );
      }
    });
  }

  testWidgets('straight sets survive a restart', (tester) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await addExercise(tester, 'Chest', 'Bench Press');
    await settle(tester);
    await tester.tap(find.text('Bench Press'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Set'));
    await settle(tester);
    await tester.tap(find.text('Save Set'));
    await settle(tester);
    expect(find.text('Set 2'), findsOneWidget);

    await openLog(tester);
    expect(find.text('Chest  ·  2 sets'), findsOneWidget);
  });

  testWidgets('a deleted set stays deleted after a restart', (tester) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await addExercise(tester, 'Chest', 'Bench Press');
    await settle(tester);
    await tester.tap(find.text('Bench Press'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Save Set'));
      await settle(tester);
    }
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Delete').first);
      await settle(tester);
    }

    await openLog(tester);
    expect(find.text('Chest  ·  1 set'), findsOneWidget);
  });

  testWidgets('a suggestion that arrives late still fills in the weight', (
    tester,
  ) async {
    await logBefore(tester, 135, 12);
    await openLog(tester);
    await addExercise(tester, 'Chest', 'Bench Press');
    await tester.tap(find.text('Bench Press'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('Recommendation: 137.5 lbs × 10 reps'), findsOneWidget);
    expect(find.text('137.5'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
  });

  testWidgets('a late suggestion does not replace a typed weight', (
    tester,
  ) async {
    await logBefore(tester, 135, 12);
    await openLog(tester);
    await addExercise(tester, 'Chest', 'Bench Press');
    await tester.tap(find.text('Bench Press'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pump();
    await settle(tester);
    expect(find.textContaining('Recommendation: 137.5'), findsOneWidget);
    expect(find.text('137.5'), findsNothing);
  });

  testWidgets('cardio needs a distance and a time', (tester) async {
    await openLog(tester);
    await addExercise(tester, 'Cardio', 'Cycling');
    await tester.tap(find.text('Cycling'));
    await tester.pumpAndSettle();
    ElevatedButton save() => tester.widget(find.byType(ElevatedButton));
    expect(save().onPressed, isNull);
    await tester.enterText(find.byType(TextField).at(0), '5');
    await tester.enterText(find.byType(TextField).at(1), '0:20:00');
    await tester.pump();
    await tester.tap(find.text('Save Lap'));
    await settle(tester);
    expect(find.text('Lap 1'), findsOneWidget);
  });
}
