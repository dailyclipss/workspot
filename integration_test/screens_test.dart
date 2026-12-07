import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:workspot/main.dart' as app;

/// Walks through the app on an iPad simulator. The CI script captures native
/// simulator screenshots every few seconds while this runs.
Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 2; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tour', (tester) async {
    app.main();
    await _wait(tester, 10);
    for (var i = 0; i < 3; i++) {
      final next = find.byType(FilledButton);
      if (next.evaluate().isEmpty) break;
      await tester.tap(next.first);
      await _wait(tester, 5);
    }
    await _wait(tester, 20);
    // Try to open the search / filter and the first listing for more screens.
    final fields = find.byType(TextField);
    if (fields.evaluate().isNotEmpty) {
      await tester.tap(fields.first);
      await _wait(tester, 5);
    }
    await _wait(tester, 10);
    // App content pages, so the set shows more than the map.
    for (final route in ['/about', '/terms', '/privacy']) {
      final ctx = tester.element(find.byType(Scaffold).first);
      Navigator.of(ctx).pushNamed(route);
      await _wait(tester, 6);
      Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
      await _wait(tester, 3);
    }
    await _wait(tester, 5);
  });
}
