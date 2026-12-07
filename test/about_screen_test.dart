import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/about/about_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows installed version, build and privacy policy', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Organessonium',
      packageName: 'com.matehfields.organessonium',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: 'release-test',
    );
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          home: AboutScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Organessônium'), findsOneWidget);
    expect(find.textContaining('0.1.0'), findsOneWidget);
    expect(find.text('Build 1'), findsOneWidget);
    expect(find.byIcon(Icons.privacy_tip_outlined), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
    expect(find.byKey(const Key('about_github')), findsOneWidget);
    expect(find.byIcon(Icons.code_rounded), findsOneWidget);
    expect(find.byTooltip('GitHub'), findsOneWidget);
  });
}
