import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/config/app_links.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/about/bug_report_screen.dart';

void main() {
  testWidgets('opens an email draft with the typed report', (tester) async {
    final state = AppState(settings: const AppSettings(language: 'en'));
    addTearDown(state.dispose);
    const emailChannel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final launches = <MethodCall>[];
    messenger.setMockMethodCallHandler(emailChannel, (call) async {
      launches.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(emailChannel, null));

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(home: BugReportScreen()),
      ),
    );
    await tester.tap(find.text('Open email'));
    await tester.pump();
    expect(launches, isEmpty);
    expect(find.text('Describe the problem to continue.'), findsOneWidget);

    const description = 'A & B\nSecond line';
    await tester.enterText(find.byType(TextFormField), description);
    await tester.tap(find.text('Open email'));
    await tester.pumpAndSettle();
    final draft = Uri.parse(launches.single.arguments['url'] as String);
    expect(draft.scheme, 'mailto');
    expect(draft.path, AppLinks.supportEmail);
    expect(draft.queryParameters['subject'], contains('Report a bug'));
    expect(draft.queryParameters['body'], description);
  });
}
