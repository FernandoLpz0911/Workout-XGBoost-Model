import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:repiq/services/rest_timer.dart';
import 'package:repiq/services/suggestions/set_notes.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/theme/app_theme.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/log/set_fields.dart';
import 'package:repiq/views/log_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Storage on a phone that has run out of space.
class FullStorage extends LocalStorageService {
  bool full = false;
  FullStorage() : super(dbPath: inMemoryDatabasePath);

  void _check() {
    if (full) throw Exception('disk full');
  }

  @override
  Future<void> addSet(WorkoutSet set) async {
    _check();
    await super.addSet(set);
  }

  @override
  Future<void> deleteSets(List<WorkoutSet> targets) async {
    _check();
    await super.deleteSets(targets);
  }

  @override
  Future<void> updateSet(WorkoutSet old, WorkoutSet updated) async {
    _check();
    await super.updateSet(old, updated);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FullStorage storage;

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
    storage = FullStorage();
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

  Future<void> addExercise(WidgetTester tester, String exercise) async {
    await tester.tap(find.text('Add Exercise'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), exercise);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, exercise).first);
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
    await addExercise(tester, 'Bench Press');
    await settle(tester);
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
    await addExercise(tester, 'Bench Press');
    await settle(tester);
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
    await addExercise(tester, 'Bench Press');
    await settle(tester);
    expect(find.text('137.5 lbs × 10 reps'), findsOneWidget);
    expect(find.text('You averaged 12 reps, so add weight.'), findsOneWidget);
    expect(find.text('137.5'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
  });

  testWidgets('a late suggestion does not replace a typed weight', (
    tester,
  ) async {
    await logBefore(tester, 135, 12);
    await openLog(tester);
    await addExercise(tester, 'Bench Press');
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pump();
    await settle(tester);
    expect(find.text('137.5 lbs × 10 reps'), findsOneWidget);
    expect(find.text('137.5'), findsNothing);
  });

  bool canSave(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

  testWidgets('cardio needs a distance and a time', (tester) async {
    await openLog(tester);
    await addExercise(tester, 'Cycling');
    expect(canSave(tester), isFalse);
    await tester.enterText(find.byType(TextField).at(0), '5');
    await tester.enterText(find.byType(TextField).at(1), 'fast');
    await tester.pump();
    expect(canSave(tester), isFalse);
    await tester.enterText(find.byType(TextField).at(1), '20');
    await tester.pump();
    await tester.tap(find.text('Save Lap'));
    await settle(tester);
    expect(find.text('5.00 mi @ 0:20:00'), findsOneWidget);
  });

  testWidgets('a set without added weight can be saved', (tester) async {
    await openLog(tester);
    await addExercise(tester, 'Pull Up');
    await settle(tester);
    expect(find.text('Bodyweight, nothing added'), findsOneWidget);
    await tester.tap(find.byTooltip('Less reps'));
    await tester.tap(find.byTooltip('Less reps'));
    await tester.pump();
    await tester.tap(find.text('Save Set'));
    await settle(tester);
    expect(find.text('Bodyweight × 8'), findsOneWidget);
  });

  testWidgets('a repeat set takes two taps from the list', (tester) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await addExercise(tester, 'Bench Press');
    await settle(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bench Press'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Set'));
    await settle(tester);
    expect(find.text('135 lbs × 10'), findsOneWidget);
  });

  testWidgets('last time is shown in one line', (tester) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await addExercise(tester, 'Bench Press');
    await settle(tester);
    expect(find.textContaining(': 135 lbs × 9, 9, 9'), findsOneWidget);
  });

  group('when the phone cannot save', () {
    testWidgets('a new set stays in the form', (tester) async {
      await logBefore(tester, 135, 9);
      await openLog(tester);
      await addExercise(tester, 'Bench Press');
      await settle(tester);
      storage.full = true;
      await tester.enterText(find.byType(TextField), 'felt good');
      await tester.tap(find.text('Save Set'));
      await settle(tester);
      expect(find.textContaining('could not save'), findsOneWidget);
      expect(find.text('Set 1'), findsNothing);
      expect(find.text('felt good'), findsOneWidget);

      storage.full = false;
      await tester.tap(find.text('Save Set'));
      await settle(tester);
      expect(find.text('Set 1'), findsOneWidget);
    });

    testWidgets('a set is not removed or changed on screen', (tester) async {
      await logBefore(tester, 135, 9);
      await openLog(tester);
      await addExercise(tester, 'Bench Press');
      await settle(tester);
      await tester.tap(find.text('Save Set'));
      await settle(tester);

      storage.full = true;
      await tester.tap(find.byTooltip('Delete'));
      await settle(tester);
      expect(find.textContaining('could not save'), findsOneWidget);
      expect(find.text('Set 1'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More reps').last);
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await settle(tester);
      expect(find.text('Edit Bench Press'), findsOneWidget);
      expect(find.text('135 lbs × 10'), findsOneWidget);
    });
  });

  testWidgets('a set logged today can be deleted and put back', (tester) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await addExercise(tester, 'Bench Press');
    await settle(tester);
    await tester.tap(find.text('Save Set'));
    await settle(tester);
    await tester.tap(find.byTooltip('Delete'));
    await settle(tester);
    expect(find.text('Set 1'), findsNothing);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(find.text('Set 1'), findsOneWidget);
  });

  testWidgets('the picker finds words in any order and adds new ones', (
    tester,
  ) async {
    await logBefore(tester, 135, 9);
    await openLog(tester);
    await tester.tap(find.text('Add Exercise'));
    await tester.pumpAndSettle();
    expect(find.text('Recent'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.byType(ListTile).first).title.toString(),
      contains('Bench Press'),
    );
    await tester.enterText(find.byType(TextField), 'press inc');
    await tester.pumpAndSettle();
    expect(find.text('Incline Bench Press'), findsOneWidget);
    expect(find.text('Squat'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Zercher Squat');
    await tester.pumpAndSettle();
    expect(find.text('Pick a category above first'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Biceps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add "Zercher Squat"'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Zercher Squat'), findsOneWidget);
  });

  testWidgets('note buttons add and remove words the suggestions read', (
    tester,
  ) async {
    final draft = SetDraft(exercise: 'Squat', category: 'Legs');
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => UnitsController(),
        child: MaterialApp(
          theme: AppThemes.of(AppThemeId.values.first).data,
          home: Scaffold(body: SetFields(draft)),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'knee fine');
    await tester.tap(find.text('Tired'));
    await tester.tap(find.text('Bad form'));
    await tester.pump();
    expect(draft.note.text, 'knee fine, tired, form was off');
    expect(SetNotes.isFatigue(draft.note.text), isTrue);
    expect(SetNotes.isFormIssue(draft.note.text), isTrue);
    await tester.tap(find.text('Tired'));
    await tester.pump();
    expect(draft.note.text, 'knee fine, form was off');
  });
  for (final width in [320.0, 390.0]) {
    testWidgets('the logging page fits a $width px screen with large text', (
      tester,
    ) async {
      await logBefore(tester, 135, 9);
      await openLog(tester);
      await addExercise(tester, 'Bench Press');
      await settle(tester);
      tester.view.physicalSize = Size(width, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
