import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/setup/setup_screen.dart';

void main() {
  testWidgets('token form ignores unrelated app-state updates', (tester) async {
    final state = AppState();
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(home: SetupScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final form = tester.widget<Form>(find.byType(Form));

    state.notifyListeners();
    await tester.pump();

    expect(identical(tester.widget<Form>(find.byType(Form)), form), isTrue);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
