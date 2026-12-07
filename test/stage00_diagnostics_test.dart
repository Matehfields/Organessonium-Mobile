import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/services/debug_log_service.dart';
import 'package:organessonium/src/services/preview_diagnostics.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/about/bug_report_screen.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  test('measures UI and raster percentiles and bounds the retained sample', () {
    final frames = FrameMeasurement(budgetUs: 16000, sampleLimit: 3);
    frames.record(4000, 9000, 16000);
    frames.record(8000, 20000, 24000);
    frames.record(18000, 10000, 30000);
    frames.record(19000, 21000, 40000);
    final result = frames.summary();
    expect(result['uiUs'], {
      'p50': 8000,
      'p90': 18000,
      'p95': 18000,
      'p99': 18000,
    });
    expect(result['rasterUs'], {
      'p50': 10000,
      'p90': 20000,
      'p95': 20000,
      'p99': 20000,
    });
    expect(result['framesOverBudget'], 3);
    expect(result['uiOverBudget'], 2);
    expect(result['rasterOverBudget'], 2);
    expect(result['unsampledFrames'], 1);
  });

  testWidgets('previews redacted diagnostics and shares only after consent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('stage00-log-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    const secret = 'fake-bot-secret';
    const name = 'Pessoa Exemplo';
    const url = 'https://cdn.discordapp.com/private?signature=fake';
    final stack = StackTrace.fromString(
      '#0 fake (package:organessonium/src/app.dart:15:3)\n'
      '#1 upload (file:///private/$name/conta.dart:21:4)',
    );
    final report = (await tester.runAsync(() async {
      final log = DebugLogService(directory: directory)
        ..screen = DiagnosticScreen.files;
      for (var i = 0; i < 2; i++) {
        await log.log(
          'dart.zone',
          error: StateError('$secret $name $url'),
          stackTrace: stack,
          fields: const {'Authorization': secret, 'filename': name, 'url': url},
        );
      }
      return log.reportText();
    }))!;
    expect('StateError'.allMatches(report), hasLength(1));
    expect(report, contains('package:organessonium/src/app.dart:15:3'));
    for (final value in [
      secret,
      name,
      url,
      'Authorization',
      'file:///private',
    ]) {
      expect(report, isNot(contains(value)));
    }

    String? sharedText;
    final state = AppState(settings: const AppSettings(language: 'en'));
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => BugReportScreen.sheet(
                    diagnostics: _PreparedLog(report),
                    shareReport: (params) async {
                      sharedText = await params.files!.single.readAsString();
                      return ShareResult.unavailable;
                    },
                  ),
                ),
                child: const Text('Open report prompt'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open report prompt'));
    await tester.pumpAndSettle();
    expect(find.text('Found a problem?'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Open email'), findsNothing);
    expect(tester.getSize(find.byType(BugReportScreen)).height, lessThan(400));
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.byType(BugReportScreen), findsNothing);
    await tester.tap(find.text('Open report prompt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report a problem'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.tap(find.text('Review diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text(report), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Share'))
          .onPressed,
      isNull,
    );
    expect(sharedText, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(sharedText, report);
  });
}

class _PreparedLog extends DebugLogService {
  _PreparedLog(this.text);
  final String text;

  @override
  Future<String> reportText() async => text;
}
