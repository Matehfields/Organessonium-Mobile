import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/device_repository.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/state/devices_view_model.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/devices/devices_screen.dart';
import 'package:organessonium/src/ui/favorites/favorites_screen.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/shell/organessonium_shell.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';

void main() {
  testWidgets('favorites support range selection with a held pointer', (
    tester,
  ) async {
    final state = _FavoritesState(_entries('favorite'));
    final selection = FileSelectionController();
    addTearDown(state.dispose);
    addTearDown(selection.dispose);
    _setPhoneViewport(tester);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: FavoritesScreen(selectionController: selection)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final cards = find.byType(FileItemCard);
    expect(cards, findsNWidgets(4));
    final gesture = await tester.startGesture(tester.getCenter(cards.first));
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

  testWidgets('devices support range selection with a held pointer', (
    tester,
  ) async {
    final entries = _entries('device', folders: true);
    final state = _DevicesState(entries);
    final selection = FileSelectionController();
    final viewModel = DevicesViewModel(
      DeviceRepository(_DeviceSource(entries)),
    );
    addTearDown(state.dispose);
    addTearDown(selection.dispose);
    addTearDown(viewModel.dispose);
    _setPhoneViewport(tester);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: DevicesScreen(
              viewModel: viewModel,
              selectionController: selection,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final cards = find.byType(FileItemCard);
    expect(cards, findsNWidgets(4));
    final gesture = await tester.startGesture(tester.getCenter(cards.first));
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
    selection.clear();
    await tester.pump();
    expect(find.text('Devices'), findsNothing);
    await tester.tap(cards.first);
    await tester.pumpAndSettle();
    expect(find.text(entries.first.name), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Devices'), findsNothing);
    expect(cards, findsNWidgets(4));
  });

  testWidgets(
    'shell clears four trashed items while deletion is still pending',
    (tester) async {
      final state = _PendingTrashState()..enterDemoMode();
      addTearDown(state.dispose);
      _setPhoneViewport(tester);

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

      final cards = find.byType(FileItemCard);
      expect(cards, findsNWidgets(4));
      final gesture = await tester.startGesture(tester.getCenter(cards.first));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      expect(find.text('1 item selected'), findsOneWidget);

      await gesture.moveTo(tester.getCenter(cards.at(3)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('4 items selected'), findsOneWidget);
      expect(
        tester.widgetList<FileItemCard>(cards).every((card) => card.selected),
        isTrue,
      );
      await gesture.up();

      final menu = find.byWidgetPredicate(
        (widget) =>
            widget is PopupMenuButton && widget.tooltip == 'More options',
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Move to trash'));
      await tester.pumpAndSettle();
      expect(state.trashed, hasLength(4));
      expect(find.text('4 items selected'), findsNothing);
      expect(state.completion.isCompleted, isFalse);
      state.completion.complete(4);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'device serial updates render without waiting for a global scan',
    (tester) async {
      final state = _UpdatingDeviceState();
      addTearDown(state.dispose);
      _setPhoneViewport(tester);
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: DevicesScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FileItemCard).first);
      await tester.pumpAndSettle();
      expect(find.text('cached-file.txt'), findsOneWidget);

      state.updateSerial();
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('updated-file.txt'), findsOneWidget);
      expect(find.byKey(const ValueKey('devices-loading')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

void _setPhoneViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

List<OrganessoniumFile> _entries(String prefix, {bool folders = false}) {
  return List.generate(
    4,
    (index) => OrganessoniumFile(
      id: '$prefix-$index',
      name: '$prefix-$index.jpg',
      threadId: '$prefix-thread-$index',
      namesMessageId: '',
      path: '/',
      parentFolderId: folders ? organessoniumSynchronizedRootFolderId : 'root',
      type: folders
          ? OrganessoniumEntryType.folder
          : OrganessoniumEntryType.file,
      sizeBytes: folders ? 0 : 10,
      uploadedAt: DateTime(2026),
      mimeType: folders ? '' : 'image/jpeg',
      favorite: !folders,
      deviceType: folders ? OrganessoniumDeviceType.phone : null,
    ),
  );
}

class _PendingTrashState extends AppState {
  final completion = Completer<int>();
  List<OrganessoniumFile>? trashed;

  @override
  Future<int> deleteEntries(List<OrganessoniumFile> files) {
    trashed = files;
    return completion.future;
  }
}

class _FavoritesState extends AppState {
  _FavoritesState(this.entries);

  final List<OrganessoniumFile> entries;

  @override
  Future<List<OrganessoniumFile>> loadFavoriteSerial({
    bool refresh = false,
  }) async => entries;
}

class _DevicesState extends AppState {
  _DevicesState(this.entries);

  final List<OrganessoniumFile> entries;

  @override
  List<OrganessoniumFile> get synchronizedFolders => entries;

  @override
  List<OrganessoniumFile> synchronizedItems(String parentFolderId) {
    if (parentFolderId == organessoniumSynchronizedRootFolderId) {
      return entries;
    }
    return const [];
  }
}

class _UpdatingDeviceState extends AppState {
  final device = _entries('device', folders: true).first;
  final blockedScan = Completer<void>();
  late OrganessoniumFile file = _entries('cached').first.copyWith(
    parentFolderId: device.id,
    name: 'cached-file.txt',
    mimeType: 'text/plain',
  );

  void updateSerial() {
    file = file.copyWith(name: 'updated-file.txt');
    notifyListeners();
  }

  @override
  bool isFolderLoaded(String folderId) => true;

  @override
  List<OrganessoniumFile> get synchronizedFolders => [device];

  @override
  List<OrganessoniumFile> synchronizedItems(String parentFolderId) =>
      parentFolderId == organessoniumSynchronizedRootFolderId
      ? [device]
      : [file];

  @override
  Future<void> refreshFiles() => blockedScan.future;
}

class _DeviceSource implements DeviceMetadataSource {
  _DeviceSource(this.entries);

  final List<OrganessoniumFile> entries;

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> loadFolder({
    required String folderId,
    required String folderPath,
  }) async => true;

  @override
  bool isFolderLoaded(String folderId) => true;

  @override
  List<OrganessoniumFile> childrenOf(String parentFolderId) {
    if (parentFolderId == organessoniumSynchronizedRootFolderId) {
      return entries;
    }
    return const [];
  }
}
