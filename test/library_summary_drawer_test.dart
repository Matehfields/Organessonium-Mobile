import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/shell/organessonium_shell.dart';

class _CountingState extends AppState {
  _CountingState()
    : super(
        settings: const AppSettings(
          language: 'en',
          botToken: 'fixture',
          namesChannelId: '30',
          appsForumId: '10',
          foldersForumId: '20',
          serialChannelId: '50',
        ),
      );
  bool readingLocal = true;
  bool counting = true;
  bool serialLoading = false;
  final serialMessage = ValueNotifier<String>('Checking index serials...');
  @override
  bool get serverLoading => serialLoading;
  @override
  bool get startupLoading => readingLocal;
  @override
  ValueNotifier<String> get serverLoadMessageListenable => serialMessage;
  @override
  bool get demoMode => false;
  @override
  bool get librarySummaryLoading => counting;
  @override
  bool get hasCompleteLibrarySummary => !counting;
  @override
  int get serverItemCount => counting ? 123 : 124;
  @override
  int get serverFileCount => counting ? 120 : 121;
  @override
  LibraryStorageSummary get librarySummary => LibraryStorageSummary(
    totalItems: serverItemCount,
    fileCount: serverFileCount,
    folderCount: 3,
    totalBytes: 3 * 1024 * 1024,
    imageCount: 100,
    videoCount: 2,
    typeCounts: const [FileTypeCount('png', 100)],
  );

  void finish() {
    counting = false;
    serialLoading = false;
    notifyListeners();
  }

  void checkSerials() {
    serialLoading = true;
    notifyListeners();
  }

  void finishLocalRead() {
    readingLocal = false;
    notifyListeners();
  }

  @override
  void dispose() {
    serialMessage.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets(
    'drawer keeps all library metrics visible while metadata is read',
    (tester) async {
      final state = _CountingState()..enterDemoMode();
      addTearDown(state.dispose);
      await tester.binding.setSurfaceSize(const Size(430, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            theme: AppTheme.dark().copyWith(
              drawerTheme: const DrawerThemeData(width: 400),
            ),
            home: const OrganessoniumShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      expect(find.text('Reading local serials...'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsOneWidget);
      state.finishLocalRead();
      await tester.pump();
      expect(find.text('Reading local serials...'), findsNothing);
      expect(
        find.text('123 item(s) found, updating metadata...'),
        findsNothing,
      );
      expect(find.byIcon(Icons.cloud_sync_outlined), findsNothing);
      expect(find.text('123 items'), findsOneWidget);
      expect(find.text('Storage used'), findsOneWidget);
      expect(find.text('3.0 MB'), findsOneWidget);
      expect(
        find.textContaining('Folders', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('Images', findRichText: true), findsOneWidget);
      expect(find.textContaining('Videos', findRichText: true), findsOneWidget);
      expect(find.text('File types'), findsOneWidget);
      state.checkSerials();
      await tester.pump();
      expect(find.text('Checking index serials...'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsOneWidget);
      expect(find.text('Storage used'), findsOneWidget);
      state.finish();
      await tester.pumpAndSettle();
      expect(find.text('124 items'), findsOneWidget);
      expect(find.text('Storage used'), findsOneWidget);
      expect(find.text('3.0 MB'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
