import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_storage_service.dart';
import 'package:repiq/services/units_controller.dart';
import 'package:repiq/theme/app_theme.dart';
import 'package:repiq/viewmodels/log_viewmodel.dart';
import 'package:repiq/views/progress_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  testWidgets('every filter chip fits on a 360 wide phone', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = LocalStorageService(dbPath: inMemoryDatabasePath);
    late LogViewModel vm;
    await tester.runAsync(() async {
      await storage.addSet(
        WorkoutSet(
          date: DateTime.now(),
          exercise: 'Bench Press',
          category: 'Chest',
          weight: 135,
          reps: 8,
        ),
      );
      vm = LogViewModel(storage: storage);
      while (vm.isDictLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    addTearDown(storage.close);
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: vm),
          ChangeNotifierProvider(create: (_) => UnitsController()),
        ],
        child: MaterialApp(
          theme: AppThemes.of(AppThemeId.values.first).data,
          home: const Scaffold(body: ProgressView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectOnScreen(String label) => expect(
      tester.getRect(find.widgetWithText(ChoiceChip, label)).right,
      lessThanOrEqualTo(360),
      reason: label,
    );
    expectOnScreen('Volume');

    await tester.tap(find.text('Overview'));
    await tester.pumpAndSettle();
    expectOnScreen('Year');
    expectOnScreen('Reps');
  });
}
