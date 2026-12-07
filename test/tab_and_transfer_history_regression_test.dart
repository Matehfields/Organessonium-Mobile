import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/pending_deletion.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/local_cache_manager.dart';
import 'package:organessonium/src/services/serial_index_service.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const connectivityEvents = MethodChannel(
    'dev.fluttercommunity.plus/connectivity_status',
  );

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'tab_history_regression_',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => directory.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivity, (_) async => ['none']);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityEvents, (_) async => null);
  });
  tearDown(() async {
    final database = await openDatabase(
      p.join(directory.path, 'organessonium.db'),
    );
    await database.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivity, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityEvents, null);
    await directory.delete(recursive: true);
  });

  test(
    'changing accounts keeps another account checkpoint off the transfer route',
    () async {
      final repository = TransferStateRepository();
      var scope = 'account-a';
      final manager = TransferManager(repository, accountScope: () => scope);
      final source = await File(
        p.join(directory.path, 'scope.bin'),
      ).writeAsBytes([1, 2, 3]);
      await manager.createUpload(
        transferId: 'from-a',
        file: source,
        targetFolderId: 'root',
      );
      expect(manager.stateFor('from-a'), isNotNull);

      scope = 'account-b';
      expect(manager.stateFor('from-a'), isNull);
      expect(await manager.recoverInterrupted(), isEmpty);
      expect(await manager.loadAll(), isEmpty);
      await manager.clearHistory(transferIds: {'from-a'});

      scope = 'account-a';
      expect((await manager.loadAll()).single.transferId, 'from-a');
      expect((await repository.list()).single.accountScope, 'account-a');
    },
  );

  test('favorite preview does not insert a nested file into Files', () async {
    final state = AppState();
    addTearDown(state.dispose);
    final repository = FolderSerialRepository(
      baseDirectory: Directory(p.join(directory.path, 'OrganessoniumSerials')),
    );
    final index = SerialIndexService(repository);
    final folder = _file(
      'photos',
      name: 'Photos',
    ).copyWith(type: OrganessoniumEntryType.folder);
    const cachedText = 'A cached favorite preview.';
    final favorite = _file('favorite', name: 'Nested favorite.txt').copyWith(
      parentFolderId: folder.id,
      favorite: true,
      sizeBytes: cachedText.length,
    );
    await index.reconcileFolder(
      folderId: 'root',
      parentFolderId: 'root',
      folderName: 'root',
      children: [folder],
    );
    await index.reconcileFolder(
      folderId: folder.id,
      parentFolderId: 'root',
      folderName: folder.name,
      children: [favorite],
    );
    await index.rebuildFavorites([favorite]);
    await state.loadFolderContents(folderId: 'root', folderPath: '/');
    final cached = File(await LocalCacheManager().filePathFor(favorite));
    await cached.writeAsString(cachedText);
    await LocalCacheManager().recordVerifiedFile(favorite, cached.path);
    await state.ensureCached(favorite, showTransfer: false);
    expect(state.visibleItems.map((file) => file.id), [folder.id]);
    expect(state.files.map((file) => file.id), [folder.id]);

    // A loaded physical folder keeps its path when Favorites has a fallback '/'.
    await state.loadFolderContents(folderId: folder.id, folderPath: '/Photos');
    await state.ensureCached(favorite, showTransfer: false);
    expect(state.visibleItems.map((file) => file.id), [folder.id]);
    expect(
      state.files.singleWhere((file) => file.id == favorite.id).path,
      '/Photos',
    );
    expect((await state.loadFavoriteSerial()).map((file) => file.id), [
      favorite.id,
    ]);
  });

  testWidgets('deletion removes one cached card without reloading the folder', (
    tester,
  ) async {
    final state = AppState();
    final selection = FileSelectionController();
    final topBarOffset = ValueNotifier<double>(0);
    addTearDown(state.dispose);
    addTearDown(selection.dispose);
    addTearDown(topBarOffset.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    final repository = FolderSerialRepository(
      baseDirectory: Directory(p.join(directory.path, 'OrganessoniumSerials')),
    );
    final first = _file('first').copyWith(favorite: true);
    final second = _file('second');
    await tester.runAsync(() async {
      await _initialize(state);
      final index = SerialIndexService(repository);
      await index.reconcileFolder(
        folderId: 'root',
        parentFolderId: 'root',
        folderName: 'root',
        children: [first, second],
      );
      await index.rebuildFavorites([first]);
      await state.loadFolderContents(folderId: 'root', folderPath: '/');
    });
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
    await tester.pump();
    expect(find.byType(FileItemCard), findsNWidgets(2));
    await tester.runAsync(() => state.permanentlyDeleteEntries([first]));
    await tester.pump();
    expect(find.text(first.name), findsNothing);
    expect(find.byType(FileItemCard), findsOneWidget);
    expect(
      tester.widget<FileItemCard>(find.byType(FileItemCard)).file.id,
      second.id,
    );
    expect(state.currentFolderLoaded, isTrue);
    expect(state.currentFolderLoading, isFalse);
    expect(state.librarySummary.totalBytes, second.sizeBytes);
    await tester.runAsync(() async {
      expect(
        (await repository.loadFolder('root'))!.children.single.id,
        second.id,
      );
      expect(await state.loadFavoriteSerial(), isEmpty);
      await state.permanentlyDeleteEntries([second]);
      expect((await repository.loadFolder('root'))!.children, isEmpty);
    });
    await tester.pump();
    expect(find.byType(FileItemCard), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(state.currentFolderLoading, isFalse);
    expect(state.librarySummary.totalItems, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('cleared failed deletion remains absent after restart', () async {
    final repository = FolderSerialRepository(
      baseDirectory: Directory(p.join(directory.path, 'OrganessoniumSerials')),
    );
    await repository.savePendingDeletion(
      PendingDeletionBatch(
        transferId: 'failed-delete',
        title: 'Failed deletion',
        createdAt: DateTime.utc(2026),
        entries: [PendingDeletionEntry.fromFile(_file('delete-me'))],
        lastError: 'Thread is archived',
      ),
    );
    final state = AppState();
    await _initialize(state);
    expect(state.transfers.single.title, 'Failed deletion');
    await state.clearTransferHistory();
    expect(state.transfers, isEmpty);
    state.dispose();

    final restarted = AppState();
    addTearDown(restarted.dispose);
    await _initialize(restarted);
    expect(restarted.transfers, isEmpty);
    final checkpoint = await repository.loadPendingDeletions();
    expect(checkpoint.single.hiddenFromHistory, isTrue);
    expect(checkpoint.single.entries.single.id, 'delete-me');
  });

  test(
    'cleared failure cannot be restored by a queued or late checkpoint',
    () async {
      final manager = TransferManager(TransferStateRepository());
      final source = File(p.join(directory.path, 'source.txt'));
      await source.writeAsString('test');
      await manager.createUpload(
        transferId: 'failed-upload',
        file: source,
        targetFolderId: 'root',
      );
      await manager.fail('failed-upload', StateError('network interrupted'));
      final pending = manager.save(
        manager
            .stateFor('failed-upload')!
            .copyWith(lastError: 'late checkpoint'),
      );
      await manager.clearHistory();
      await pending;
      await manager
          .uploadRecorder('failed-upload')
          .threadCreated('late-thread');
      final restarted = TransferManager(TransferStateRepository());
      expect(await restarted.recoverInterrupted(), isEmpty);
      expect(await restarted.loadAll(), isEmpty);
      final transferDir = await TransferStateRepository().transfersDirectory;
      expect(await transferDir.list().toList(), isEmpty);
    },
  );
}

Future<void> _initialize(AppState state) async {
  await state.initialize();
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (state.startupLoading && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(state.startupLoading, isFalse);
}

OrganessoniumFile _file(String id, {String? name}) => OrganessoniumFile(
  id: id,
  name: name ?? '$id.txt',
  threadId: 'thread-$id',
  namesMessageId: 'message-$id',
  path: '/',
  type: OrganessoniumEntryType.file,
  sizeBytes: 25,
  uploadedAt: DateTime.utc(2026),
  mimeType: 'text/plain',
);
