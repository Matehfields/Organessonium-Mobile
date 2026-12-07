import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/details/file_versions_screen.dart';
import 'package:organessonium/src/ui/preview/preview_screen.dart';

void main() {
  testWidgets('opens a previous version read-only and confirms restoration', (
    tester,
  ) async {
    final previous = _file(
      'current',
      1024,
      DateTime(2026, 9, 1),
    ).copyWith(versionId: 'first', versionUploadedAt: DateTime(2026, 9, 1));
    final current = _file('current', 2048, DateTime(2026, 9, 2)).copyWith(
      versionId: 'second',
      versionUploadedAt: DateTime(2026, 9, 2),
      previousVersions: [previous],
    );
    final state = _VersionState(current);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: FileVersionsScreen(file: current),
        ),
      ),
    );
    expect(find.byType(Card), findsNothing);
    state.details.complete(current);
    await tester.pumpAndSettle();
    expect(find.text('Current version'), findsOneWidget);
    expect(find.byType(Card), findsNWidgets(2));
    expect(find.text('1.0 KB'), findsOneWidget);

    await tester.tap(find.text('Preview').last);
    await tester.pumpAndSettle();
    final preview = tester.widget<PreviewScreen>(find.byType(PreviewScreen));
    expect(preview.file.id, previous.id);
    expect(preview.file.versionId, 'first');
    expect(preview.file.isHistoricalVersion, isTrue);
    expect(preview.file.namesMessageId, isEmpty);
    expect(preview.readOnly, isTrue);
    expect(find.byTooltip('More options'), findsNothing);
    expect(find.byIcon(Icons.star_border), findsNothing);
    expect(find.text('Open with another app'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Download').last);
    await tester.pumpAndSettle();
    expect(state.downloaded?.id, previous.id);
    expect(state.downloaded?.isHistoricalVersion, isTrue);

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore this version?'), findsOneWidget);
    expect(state.restored, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.restored, isNull);

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();
    expect(state.restored?.id, previous.id);
    final currentCard = find.ancestor(
      of: find.text('Current version'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: currentCard, matching: find.textContaining('1.0 KB')),
      findsOneWidget,
    );
    expect(find.text('2.0 KB'), findsOneWidget);
    // A completed historical download opens via the default preview route.
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(previewRoute(file: previous.copyWith(isHistoricalVersion: true)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PreviewScreen>(find.byType(PreviewScreen)).readOnly,
      isTrue,
    );
    expect(find.byTooltip('More options'), findsNothing);
    expect(find.byIcon(Icons.star_border), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

OrganessoniumFile _file(String id, int size, DateTime uploadedAt) {
  return OrganessoniumFile(
    id: id,
    name: 'archive.zip',
    threadId: 'thread-$id',
    namesMessageId: '',
    path: '/',
    type: OrganessoniumEntryType.file,
    sizeBytes: size,
    uploadedAt: uploadedAt,
    mimeType: 'application/zip',
    chunkCount: 1,
  );
}

class _VersionState extends AppState {
  _VersionState(this.current);

  final OrganessoniumFile current;
  final details = Completer<OrganessoniumFile>();
  OrganessoniumFile? downloaded;
  OrganessoniumFile? restored;

  @override
  Future<OrganessoniumFile> loadEntryDetails(OrganessoniumFile entry) =>
      details.future;

  @override
  Future<String> saveToDownloads(OrganessoniumFile file) async {
    downloaded = file;
    return '/downloads/${file.name}';
  }

  @override
  Future<OrganessoniumFile> restoreFileVersion(
    OrganessoniumFile current,
    OrganessoniumFile version,
  ) async {
    restored = version;
    return version.copyWith(
      uploadedAt: DateTime(2026, 9, 3),
      previousVersions: [current.copyWith(previousVersions: const [])],
    );
  }
}
