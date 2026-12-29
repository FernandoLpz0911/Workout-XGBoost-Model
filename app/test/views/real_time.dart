import 'package:flutter_test/flutter_test.dart';

/// Lets the database and the suggestions finish. They run on real time, and
/// the test only sees each step after a pump.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}
