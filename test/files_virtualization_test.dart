import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/l10n/app_strings.dart';
import 'package:organessonium/src/models/file_sort.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';
import 'package:organessonium/src/ui/widgets/file_item_tile.dart';

import '../tool/stage00_fixture.dart';

const _library = ValueKey('library');

void main() {
  testWidgets('grid and list retain their appearance', (tester) async {
    final state = _LibraryFixture(fileCount: 50);
    await _mountLibrary(tester, state);

    await expectLater(
      find.byKey(_library),
      matchesGoldenFile('goldens/library_grid.png'),
    );

    await _withExistingListTileDiagnostic(() async {
      await tester.tap(find.byIcon(Icons.view_list_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(FileItemCard), findsNothing);
      expect(find.byType(FileItemTile), findsWidgets);
      await expectLater(
        find.byKey(_library),
        matchesGoldenFile('goldens/library_list.png'),
      );
    });
  });

  testWidgets('viewport bounds mounted cards and rows through 5,000 files', (
    tester,
  ) async {
    final state = _LibraryFixture(fileCount: 50);
    await _mountLibrary(tester, state);
    final cards = find.byType(FileItemCard);
    final initialCards = cards.evaluate().length;
    expect(initialCards, inInclusiveRange(2, 49));

    for (final count in [500, 5000]) {
      state.showLibrary(count);
      await tester.pumpAndSettle();
      expect(cards, findsNWidgets(initialCards));
    }

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    final position = _scrollPosition(tester);
    position.jumpTo(position.maxScrollExtent * .85);
    await tester.pumpAndSettle();
    final visible = tester.widget<FileItemCard>(cards.hitTestable().first);
    expect(int.parse(visible.file.id.split('_').last), greaterThan(4000));
    expect(cards.evaluate().length, lessThan(50));

    // Reflow while deep into the grid. Every visible slot still contains a card.
    tester.view.physicalSize = const Size(1024, 650);
    await tester.pumpAndSettle();
    final visibleCards = cards.hitTestable();
    final rowY = tester.getTopLeft(visibleCards.first).dy;
    final columns = visibleCards
        .evaluate()
        .where(
          (element) =>
              tester.getTopLeft(find.byWidget(element.widget)).dy == rowY,
        )
        .length;
    expect(columns, greaterThan(2));
    expect(cards.evaluate().length, lessThan(120));

    _scrollPosition(tester).jumpTo(0);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    await _withExistingListTileDiagnostic(() async {
      await tester.tap(find.byIcon(Icons.view_list_rounded));
      await tester.pumpAndSettle();
      final tiles = find.byType(FileItemTile);
      final mountedTiles = tiles.evaluate().length;
      expect(mountedTiles, inInclusiveRange(2, 49));
      for (final count in [50, 500, 5000]) {
        state.showLibrary(count);
        await tester.pumpAndSettle();
        expect(tiles, findsNWidgets(mountedTiles));
      }
      for (var page = 0; page < 16; page++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -640));
        await tester.pumpAndSettle();
        expect(tiles.evaluate().length, lessThan(50));
      }
      final tile = tester.widget<FileItemTile>(tiles.hitTestable().first);
      expect(int.parse(tile.file.id.split('_').last), greaterThan(100));
    });
  });

  testWidgets('sorting preserves keyed cards and returning restores scroll', (
    tester,
  ) async {
    final state = _LibraryFixture(fileCount: 500);
    final selection = await _mountLibrary(tester, state);
    final card = find.byWidgetPredicate(
      (widget) => widget is FileItemCard && widget.file.id == 'mock_fixture_4',
    );
    state.setQuery('Imagem 0000');
    await tester.pumpAndSettle();
    final before = tester.element(card);
    await tester.longPress(card);
    await tester.pumpAndSettle();
    state.setSortField(FileSortField.size);
    await tester.pumpAndSettle();
    expect(tester.element(card), same(before));
    expect(tester.widget<FileItemCard>(card).selected, isTrue);

    selection.clear();
    state.setQuery('');
    await tester.pumpAndSettle();
    const offset = 830.0;
    _scrollPosition(tester).jumpTo(offset);
    await tester.pumpAndSettle();
    final folder = state.files.singleWhere((item) => item.isFolder);
    state.openFolder(folder);
    await tester.pumpAndSettle();
    expect(find.text('Imagem da pasta.png'), findsOneWidget);
    expect(_scrollPosition(tester).pixels, 0);
    state.navigateTo('/');
    await tester.pumpAndSettle();
    expect(_scrollPosition(tester).pixels, offset);

    // A search result and the incoming folder can show the same file together.
    state.setQuery('Imagem da pasta');
    await tester.pumpAndSettle();
    state.openFolder(folder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('Imagem da pasta.png'), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(find.text('Imagem da pasta.png'), findsOneWidget);
  });

  for (final mode in FileViewMode.values) {
    testWidgets('${mode.name} moves a dragged selection into a folder', (
      tester,
    ) async {
      if (mode == FileViewMode.list) {
        await _withExistingListTileDiagnostic(
          () => _moveSelection(tester, mode),
        );
      } else {
        await _moveSelection(tester, mode);
      }
    });
  }
}

Future<void> _moveSelection(WidgetTester tester, FileViewMode mode) async {
  final state = _LibraryFixture(fileCount: 50, mode: mode);
  final selection = await _mountLibrary(tester, state);
  final first = find.text('Imagem 00000.png');
  final second = find.text('Imagem 00001.png');
  final destination = find.text('Pasta de teste');
  await tester.longPress(first);
  await tester.tap(second);
  await tester.pumpAndSettle();
  expect(selection.count, 2);

  final drag = await tester.startGesture(tester.getCenter(first));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
  await drag.moveTo(tester.getCenter(destination));
  await tester.pump(const Duration(milliseconds: 160));
  expect(find.text('2 itens'), findsOneWidget);
  expect(
    find.ancestor(
      of: destination,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is AnimatedContainer &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border != null,
      ),
    ),
    findsOneWidget,
  );
  await drag.up();
  await tester.pumpAndSettle();
  expect(first, findsNothing);
  expect(second, findsNothing);
  expect(selection.active, isFalse);

  await tester.tap(destination);
  await tester.pumpAndSettle();
  expect(first, findsOneWidget);
  expect(second, findsOneWidget);
  expect(find.text('Imagem da pasta.png'), findsOneWidget);
}

ScrollPosition _scrollPosition(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position;

Future<void> _withExistingListTileDiagnostic(
  Future<void> Function() run,
) async {
  final previous = FlutterError.onError!;
  FlutterError.onError = (details) {
    // This diagnostic already occurs on the reference revision because the
    // panel paints over the enclosing Material. Preserve the reference look.
    final message = details.exceptionAsString();
    if (message.startsWith(
          'ListTile background color or ink splashes may be invisible.',
        ) &&
        message.contains('ListTile is wrapped in a ColoredBox')) {
      return;
    }
    previous(details);
  };
  try {
    await run();
  } finally {
    FlutterError.onError = previous;
  }
}

Future<FileSelectionController> _mountLibrary(
  WidgetTester tester,
  _LibraryFixture state, {
  Size size = const Size(360, 800),
}) async {
  final selection = FileSelectionController();
  final topBarOffset = ValueNotifier<double>(0);
  addTearDown(state.dispose);
  addTearDown(selection.dispose);
  addTearDown(topBarOffset.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  state.showHome();
  await tester.pumpWidget(
    AppScope(
      notifier: state,
      child: MaterialApp(
        locale: const Locale('pt', 'BR'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.noScaling),
          child: child!,
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: _library,
            child: FilesHomeScreen(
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
  await tester.pumpAndSettle();
  return selection;
}

class _LibraryFixture extends Stage00Fixture {
  _LibraryFixture({required super.fileCount, this._mode = FileViewMode.grid});

  FileViewMode _mode;

  @override
  FileViewMode get viewMode => _mode;

  @override
  Future<void> setViewMode(FileViewMode value) async {
    _mode = value;
    notifyListeners();
  }

  @override
  Future<void> moveEntry(
    OrganessoniumFile file,
    String newPath, {
    String? destinationFolderId,
  }) async {
    enterDemoMode(
      fixtureFiles: [
        for (final entry in files)
          if (entry.id == file.id) entry.copyWith(path: newPath) else entry,
      ],
    );
  }
}
