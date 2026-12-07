import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';
import 'package:organessonium/src/ui/shell/organessonium_shell.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';

void main() {
  testWidgets('long press and pointer drag select a continuous file range', (
    tester,
  ) async {
    final state = AppState()..enterDemoMode();
    final selection = FileSelectionController();
    final topBarOffset = ValueNotifier<double>(0);
    addTearDown(state.dispose);
    addTearDown(selection.dispose);
    addTearDown(topBarOffset.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: selection,
              builder: (context, _) => FilesHomeScreen(
                selectionController: selection,
                topContentInset: 0,
                topBarHiddenOffset: topBarOffset,
                onDirectUserScroll: (_) {},
                onEnsureTopBarVisible: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final cards = find.byType(FileItemCard);
    expect(cards, findsNWidgets(4));
    final gesture = await tester.startGesture(tester.getCenter(cards.at(0)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    expect(selection.count, 1);

    await gesture.moveTo(tester.getCenter(cards.at(3)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(selection.count, 4);
    expect(
      tester.widgetList<FileItemCard>(cards).every((card) => card.selected),
      isTrue,
    );
    await gesture.up();
  });

  testWidgets('select all includes files beyond the rendered page', (
    tester,
  ) async {
    final state = _PagedFilesState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const OrganessoniumShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(FileItemCard).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.select_all));
    await tester.pumpAndSettle();
    expect(find.text('85 items selected'), findsOneWidget);
    expect(
      tester
          .widgetList<FileItemCard>(find.byType(FileItemCard))
          .every((card) => card.selected),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('visited Favorites cannot clear a held Files range selection', (
    tester,
  ) async {
    final state = _IndependentTabsState();
    addTearDown(state.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const OrganessoniumShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites').last);
    await tester.pumpAndSettle();
    expect(find.text('remote-favorite.txt'), findsOneWidget);

    // This favorite belongs to an unopened folder, outside Files' collection.
    final favorite = find.byType(FileItemCard).hitTestable().first;
    await tester.longPress(favorite);
    await tester.pumpAndSettle();
    expect(find.text('1 item selected'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files').last);
    await tester.pumpAndSettle();

    final cards = find
        .descendant(
          of: find.byType(FilesHomeScreen),
          matching: find.byType(FileItemCard),
        )
        .hitTestable();
    final gesture = await tester.startGesture(tester.getCenter(cards.first));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    expect(find.text('1 item selected'), findsOneWidget);
    await gesture.moveTo(tester.getCenter(cards.at(3)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('4 items selected'), findsOneWidget);
    expect(
      tester
          .widgetList<FileItemCard>(cards)
          .take(4)
          .every((card) => card.selected),
      isTrue,
    );

    // Keep the same pointer at the lower edge through automatic scrolling.
    await gesture.moveTo(const Offset(275, 690));
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final selectedCards = tester.widgetList<FileItemCard>(cards);
    expect(selectedCards.any((card) => card.selected), isTrue);
    expect(find.textContaining('items selected'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.textContaining('items selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('file cards remain visible after crossing a 50-item window', (
    tester,
  ) async {
    final state = _PagedFilesState(count: 170);
    final selection = FileSelectionController();
    final topBarOffset = ValueNotifier<double>(0);
    addTearDown(state.dispose);
    addTearDown(selection.dispose);
    addTearDown(topBarOffset.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: FilesHomeScreen(
              selectionController: selection,
              topContentInset: 0,
              topBarHiddenOffset: topBarOffset,
              onDirectUserScroll: (_) {},
              onEnsureTopBarVisible: () {},
            ),
          ),
        ),
      ),
    );
    for (
      var i = 0;
      i < 40 && find.text('file-130.txt').evaluate().isEmpty;
      i++
    ) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('file-130.txt'), findsOneWidget);
    expect(find.byType(FileItemCard).evaluate().length, lessThanOrEqualTo(100));
    expect(tester.takeException(), isNull);
  });
}

class _PagedFilesState extends AppState {
  _PagedFilesState({int count = 85})
    : entries = List.generate(
        count,
        (index) => OrganessoniumFile(
          id: 'file-$index',
          name: 'file-$index.txt',
          threadId: 'mock_$index',
          namesMessageId: '',
          path: '/',
          type: OrganessoniumEntryType.file,
          sizeBytes: 10,
          uploadedAt: DateTime(2026),
          mimeType: 'text/plain',
        ),
      );

  final List<OrganessoniumFile> entries;

  @override
  List<OrganessoniumFile> get files => entries;
  @override
  List<OrganessoniumFile> get visibleItems => entries.take(40).toList();
  @override
  List<OrganessoniumFile> get selectableItems => entries;
  @override
  bool get libraryLoading => false;
}

class _IndependentTabsState extends _PagedFilesState {
  @override
  bool isFolderLoaded(String folderId) => true;

  @override
  Future<List<OrganessoniumFile>> loadFavoriteSerial({
    bool refresh = false,
  }) async => [
    entries.first.copyWith(
      id: 'remote-favorite',
      name: 'remote-favorite.txt',
      parentFolderId: 'unopened-folder',
      favorite: true,
    ),
  ];
}
