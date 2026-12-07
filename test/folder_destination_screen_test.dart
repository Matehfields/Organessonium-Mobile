import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/files/folder_destination_screen.dart';
import 'package:organessonium/src/ui/search/search_screen.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';
import 'package:organessonium/src/ui/widgets/file_action_sheet.dart';

OrganessoniumFile entry(
  String id,
  String name, {
  bool folder = false,
  String path = '/',
  String parent = 'root',
}) => OrganessoniumFile(
  id: id,
  name: name,
  threadId: '',
  namesMessageId: '',
  path: path,
  parentFolderId: parent,
  type: folder ? OrganessoniumEntryType.folder : OrganessoniumEntryType.file,
  sizeBytes: 0,
  uploadedAt: DateTime(2026),
);

class _DestinationState extends AppState {
  String? movedTo;
  @override
  Future<void> moveEntry(
    OrganessoniumFile file,
    String newPath, {
    String? destinationFolderId,
  }) async {
    movedTo = destinationFolderId;
  }

  @override
  List<OrganessoniumFile> get files => [
    entry('folder', 'Images', folder: true),
    entry('root-file', 'Root.txt'),
    entry('child', 'Target.txt', path: '/Images', parent: 'folder'),
  ];
  @override
  Future<bool> loadFolderContents({
    required String folderId,
    required String folderPath,
  }) async => true;
}

void main() {
  testWidgets('move completes after the originating card is disposed', (
    tester,
  ) async {
    final state = _DestinationState();
    final showSource = ValueNotifier(true);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: showSource,
              builder: (_, visible, child) => visible
                  ? Builder(
                      builder: (sourceContext) => TextButton(
                        onPressed: () => showFileActionSheet(
                          sourceContext,
                          state.files.last,
                        ),
                        child: const Text('Actions'),
                      ),
                    )
                  : const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move'));
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    showSource.value = false;
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(state.movedTo, 'root');
    await tester.pumpWidget(const SizedBox());
    showSource.dispose();
    state.dispose();
  });
  testWidgets(
    'destination disables files, navigates search results and returns selected folder',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = _DestinationState();
      FolderDestinationResult? result;
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.push<FolderDestinationResult>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const FolderDestinationScreen(
                          action: FolderDestinationAction.upload,
                          entries: [],
                        ),
                      ),
                    );
                  },
                  child: const Text('Open picker'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Root.txt'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(FileItemCard), findsNWidgets(2));
      await tester.tap(find.text('Images'));
      await tester.pumpAndSettle();
      expect(find.text('Target.txt'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Target');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target.txt'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsNothing);
      expect(find.text('Images'), findsOneWidget);
      expect(find.text('Target.txt'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Upload'));
      await tester.pumpAndSettle();
      expect(result?.path, '/Images');
      expect(result?.parentFolderId, 'folder');
      expect(find.byType(FolderDestinationScreen), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
}
