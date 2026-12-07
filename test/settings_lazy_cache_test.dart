import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/services/performance_manager.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/settings/settings_screen.dart';

class _SettingsState extends AppState {
  _SettingsState([AppSettings settings = const AppSettings()])
    : _saved = settings,
      super(settings: settings);

  AppSettings _saved;
  int cacheReads = 0;

  @override
  AppSettings get settings => _saved;

  @override
  Future<void> setPerformanceMode(PerformanceMode value) async {
    _saved = _saved.copyWith(performanceMode: value.storageValue);
    notifyListeners();
  }

  @override
  Future<int> previewCacheSizeBytes() async {
    cacheReads++;
    return 1024;
  }
}

void main() {
  testWidgets('phone settings opens without scanning offscreen cache', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = _SettingsState();
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await tester.pump();
    expect(state.cacheReads, 0);
    for (var i = 0; i < 8 && state.cacheReads == 0; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    expect(state.cacheReads, 1);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('advanced settings retain manual values and restore automatic', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = _SettingsState(
      const AppSettings(maxParallelUploads: 12, downloadThreads: 14),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    final advanced = find.text('Advanced');
    await tester.ensureVisible(advanced);
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    await tester.tap(advanced);
    await tester.pumpAndSettle();

    final selector = find.byType(DropdownButton<PerformanceMode>);
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual').last);
    await tester.pumpAndSettle();
    expect(state.settings.performanceMode, 'manual');
    expect(find.text('Parallel uploads: 12'), findsOneWidget);
    expect(find.textContaining('Current limits · 1 upload ·'), findsOneWidget);

    final restore = find.text('Restore automatic');
    await tester.ensureVisible(restore);
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(state.settings.performanceMode, 'automatic');
    expect(state.settings.maxParallelUploads, 12);
    expect(state.settings.downloadThreads, 14);
    await tester.pumpWidget(const SizedBox());
  });
}
