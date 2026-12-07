import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/features/library/domain/library_storage_summary.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';
import 'package:organessonium/src/services/debug_log_service.dart';
import 'package:organessonium/src/services/folder_serial_codec.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const connectivityEvents = MethodChannel(
    'dev.fluttercommunity.plus/connectivity_status',
  );
  const photos = MethodChannel('com.fluttercandies/photo_manager');
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('serial-maintenance-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    messenger.setMockMethodCallHandler(connectivity, (_) async => ['wifi']);
    messenger.setMockMethodCallHandler(connectivityEvents, (_) async => null);
    messenger.setMockMethodCallHandler(photos, (_) async => null);
  });
  tearDown(() async {
    final databaseFile = File(p.join(directory.path, 'organessonium.db'));
    if (await databaseFile.exists()) {
      final database = await openDatabase(databaseFile.path);
      await database.close();
    }
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(connectivity, null);
    messenger.setMockMethodCallHandler(connectivityEvents, null);
    messenger.setMockMethodCallHandler(photos, null);
    await directory.delete(recursive: true);
  });

  test('retrying a failed secure read opens the saved account', () async {
    final server = SharedStorageServer();
    final storage = server.storage(MemorySharedStore());
    await LocalDatabase().savePreferences(storage.settings.toPreferences());
    const secure = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var unavailable = true;
    messenger.setMockMethodCallHandler(secure, (call) async {
      if (call.method != 'read') return null;
      if (unavailable) throw PlatformException(code: 'TEMPORARILY_UNAVAILABLE');
      return storage.settings.botToken;
    });
    final state = AppState(discord: storage);
    try {
      await state.initialize();
      expect(state.settingsReadError, isNotNull);
      expect(state.shouldShowSetup, isFalse);

      unavailable = false;
      await state.initialize();
      expect(state.settingsReadError, isNull);
      expect(state.settings.isConfigured, isTrue);
      expect(state.shouldShowSetup, isFalse);
    } finally {
      state.dispose();
      messenger.setMockMethodCallHandler(secure, null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.dio.close(force: true);
      server.cdn.close(force: true);
    }
  });

  test(
    'Favorites retains its local snapshot when the remote serial disappears',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final storage = server.storage(MemorySharedStore());
      final favorite = _file(
        'favorite',
        'favorite.jpg',
        '9000',
      ).copyWith(favorite: true);
      final repository = FolderSerialRepository();
      final bytes = await repository.encodeSerial(
        FolderSerial(
          folderId: favoritesSerialId,
          parentFolderId: 'root',
          folderName: favoritesSerialId,
          generatedAt: DateTime.utc(2026),
          kind: FolderSerialKind.favorites,
          children: [FolderSerialEntry.fromFile(favorite)],
          aggregate: FolderSerialAggregate.empty,
        ),
      );
      await storage.synchronizeSerials({favoritesSerialId: bytes});
      await repository.cacheDownloadedSerial(favoritesSerialId, bytes);
      server.messages['50']!.clear();
      final state = AppState(discord: storage, settings: storage.settings);
      addTearDown(state.dispose);

      server.calls.clear();
      expect((await state.loadFavoriteSerial()).single.id, favorite.id);
      expect(server.calls, isEmpty);
      expect(
        (await state.loadFavoriteSerial(refresh: true)).single.id,
        favorite.id,
      );
      expect(server.calls.where((call) => call.$1 != 'GET'), isEmpty);
    },
  );

  test(
    'Favorites cannot reconstruct from unreadable folder metadata',
    () async {
      final server = SharedStorageServer();
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final storage = server.storage(MemorySharedStore());
      final favorite = _file(
        'favorite',
        'favorite.jpg',
        '9000',
      ).copyWith(favorite: true);
      server.add(
        '100',
        const MetadataService().fileMetadataFromFile(favorite).toJson(),
        id: favorite.namesMessageId,
      );
      server.add('100', {'entryType': 'file', 'id': 'unreadable'}, id: '9001');
      final state = AppState(discord: storage, settings: storage.settings);
      addTearDown(state.dispose);

      await expectLater(state.loadFavoriteSerial(), throwsA(isA<Exception>()));
      expect(await FolderSerialRepository().loadFavorites(), isNull);
      expect(server.calls.where((call) => call.$1 != 'GET'), isEmpty);
    },
  );

  test(
    'a version conflict restores the card and requires fresh confirmation',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final storage = server.storage(MemorySharedStore());
      final first = _file(
        'versioned',
        'versioned.jpg',
        '9000',
      ).copyWith(versionId: 'v1', threadId: 'original-payload', sizeBytes: 1);
      final newer = first.copyWith(
        versionId: 'v2',
        threadId: 'replacement-payload',
        sizeBytes: 2,
      );
      void publish(OrganessoniumFile file) {
        server.add(
          '100',
          const MetadataService().fileMetadataFromFile(file).toJson(),
          id: file.namesMessageId,
        );
      }

      publish(first);
      final state = AppState(discord: storage, settings: storage.settings);
      addTearDown(state.dispose);
      final approval = await state.preparePermanentDeletion([first]);
      publish(newer);
      expect(
        await state.permanentlyDeleteEntries([first], approval: approval),
        1,
      );

      final clock = Stopwatch()..start();
      while (!state.visibleItems.any(
            (file) => file.threadId == newer.threadId,
          ) &&
          clock.elapsed < const Duration(seconds: 8)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(state.visibleItems.single.threadId, newer.threadId);
      final repository = FolderSerialRepository(
        baseDirectory: Directory(
          p.join(directory.path, 'OrganessoniumSerials'),
        ),
      );
      final conflict = (await repository.loadPendingDeletions()).single;
      expect(conflict.needsConfirmation, isTrue);
      expect(conflict.entries.single.approvedVersion, 'v1');
      expect(conflict.lastError, isNotEmpty);
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );

  test(
    'startup republishes a stale serial even when both hashes match',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      final storage = server.storage(MemorySharedStore());
      final first = _file('first', 'first.txt', '111');
      final added = _file('added', 'added.txt', '112');
      final repository = FolderSerialRepository(
        baseDirectory: Directory('${directory.path}/OrganessoniumSerials'),
      );
      for (final (folderId, threadId) in [('root', '100'), ('trash', '102')]) {
        server.add(threadId, {
          'schemaVersion': 2,
          'entryType': 'folderIndexHeader',
          'folderId': folderId,
          'parentFolderId': 'root',
          'name': folderId,
        }, id: threadId);
        final entries = folderId == 'root' ? [first] : <OrganessoniumFile>[];
        final bytes = await repository.encodeSerial(
          FolderSerial(
            folderId: folderId,
            parentFolderId: 'root',
            folderName: folderId,
            generatedAt: DateTime.utc(2026),
            aggregate: aggregateSerialEntries(entries),
            children: entries.map(FolderSerialEntry.fromFile).toList(),
          ),
        );
        await storage.synchronizeSerials({folderId: bytes});
        await repository.cacheDownloadedSerial(
          folderId,
          (await storage.downloadSerial(folderId))!,
        );
      }
      final before = await storage.loadSerialCatalog();
      final mapping = (await storage.loadFolderIndex())['root']!;
      for (final file in [first, added]) {
        server.add(
          '100',
          const MetadataService().fileMetadataFromFile(file).toJson(),
          id: file.namesMessageId,
        );
      }
      final state = AppState(discord: storage, settings: storage.settings);
      final localCount = Completer<int>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.method == 'GET' &&
                request.uri.path == '/channels/30/messages' &&
                !localCount.isCompleted) {
              localCount.complete(state.librarySummary.totalItems);
            }
            handler.next(request);
          },
        ),
      );
      try {
        await state.initialize();
        expect(
          await localCount.future.timeout(
            const Duration(seconds: 10),
            onTimeout: () => fail('The startup serial catalog was never read.'),
          ),
          1,
        );
        final elapsed = Stopwatch()..start();
        while (elapsed.elapsed < const Duration(seconds: 10)) {
          final document = await server.decode(
            server.messages['30']![mapping.namesMessageId]!,
          );
          if (document?['serialSha256'] != before['root']!.sha256) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final after = await storage.loadSerialCatalog(force: true);
        expect(after['root']!.sha256, isNot(before['root']!.sha256));
        expect(
          after['root']!.sha256,
          await repository.cachedSerialSha256('root'),
        );
        expect(after['trash']!.messageId, before['trash']!.messageId);
        expect(server.messages['50'], contains(before['root']!.messageId));
        expect(state.visibleItems.map((file) => file.id).toSet(), {
          'added',
          'first',
        });
      } finally {
        state.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        server.dio.close(force: true);
        server.cdn.close(force: true);
      }
    },
  );

  test(
    'startup keeps a deleted folder out when Discord serves the old serial',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      final storage = server.storage(MemorySharedStore());
      final file = _file('remaining-file', 'remaining.txt', '111');
      final removed = _file(
        'removed-folder',
        'Deleted folder',
        '112',
      ).copyWith(type: OrganessoniumEntryType.folder, threadId: '600');
      final repository = FolderSerialRepository(
        baseDirectory: Directory('${directory.path}/OrganessoniumSerials'),
      );
      Future<Uint8List> rootSerial(List<OrganessoniumFile> entries) =>
          repository.encodeSerial(
            FolderSerial(
              folderId: 'root',
              parentFolderId: 'root',
              folderName: 'root',
              generatedAt: DateTime.utc(2026),
              children: entries.map(FolderSerialEntry.fromFile).toList(),
              aggregate: aggregateSerialEntries(entries),
            ),
          );
      await storage.synchronizeSerials({
        'root': await rootSerial([file, removed]),
      });
      final stale = (await storage.loadSerialCatalog())['root']!;
      await repository.cacheDownloadedSerial('root', await rootSerial([file]));
      final clean = await repository.cachedSerialSha256('root');
      server.add('100', {
        'entryType': 'folderIndexHeader',
        'schemaVersion': 2,
        'folderId': 'root',
        'parentFolderId': 'root',
        'name': 'root',
      }, id: '100');
      server.add(
        '100',
        const MetadataService().fileMetadataFromFile(file).toJson(),
        id: file.namesMessageId,
      );
      final auditStarted = Completer<void>();
      final allowAudit = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.method == 'GET' &&
                request.uri.path == '/channels/100/messages') {
              if (!auditStarted.isCompleted) auditStarted.complete();
              await allowAudit.future;
            }
            handler.next(request);
          },
        ),
      );
      final state = AppState(discord: storage, settings: storage.settings);
      try {
        await state.initialize();
        await auditStarted.future.timeout(const Duration(seconds: 10));
        expect(state.visibleItems.map((item) => item.id), [file.id]);
        expect(await repository.cachedSerialSha256('root'), clean);
        final stillPublished = (await storage.loadSerialCatalog())['root']!;
        expect(stillPublished.sha256, stale.sha256);

        final restored = removed.copyWith(namesMessageId: '113');
        server.add(
          '100',
          const MetadataService().folderMetadataFromFile(restored).toJson(),
          id: restored.namesMessageId,
        );
        await storage.synchronizeSerials({
          'root': await rootSerial([file, restored]),
        });
        await state.refreshFiles().timeout(const Duration(seconds: 10));
        expect(
          state.visibleItems
              .singleWhere((item) => item.id == restored.id)
              .namesMessageId,
          restored.namesMessageId,
        );
      } finally {
        state.dispose();
        allowAudit.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        server.dio.close(force: true);
        server.cdn.close(force: true);
      }
    },
  );

  test(
    'startup includes nested Trash in cached and reconciled totals',
    () async {
      final server = SharedStorageServer()
        ..channel('50', type: 0)
        ..channel('600', parent: '20')
        ..channel('601', parent: '20');
      final storage = server.storage(MemorySharedStore());
      final folder = _file(
        'photos',
        'Photos',
        '111',
      ).copyWith(type: OrganessoniumEntryType.folder, threadId: '600');
      final cachedPhoto = _file(
        'cached',
        'cached.jpg',
        '222',
      ).copyWith(parentFolderId: folder.id, sizeBytes: 4);
      final serialPhoto = cachedPhoto.copyWith(sizeBytes: 8);
      final metadataPhoto = serialPhoto.copyWith(
        sizeBytes: 12,
        encryption: const EncryptionMetadata(
          version: 1,
          mode: EncryptionMode.custom,
          salt: 'AAECAwQFBgcICQoLDA0ODw',
        ),
      );
      final rootFile = _file(
        'root-file',
        'root.txt',
        '112',
      ).copyWith(sizeBytes: 2);
      final trashFolder = _file('deleted-folder', 'Deleted photos', '113')
          .copyWith(
            type: OrganessoniumEntryType.folder,
            parentFolderId: 'trash',
            threadId: '601',
          );
      final trashPhoto = _file(
        'deleted-photo',
        'deleted.jpg',
        '223',
      ).copyWith(parentFolderId: trashFolder.id, sizeBytes: 10);
      final repository = FolderSerialRepository(
        baseDirectory: Directory('${directory.path}/OrganessoniumSerials'),
      );
      FolderSerial serial(
        String id,
        List<OrganessoniumFile> entries, {
        String parentId = 'root',
      }) {
        final summary = LibraryStorageSummary.fromFiles(entries);
        return FolderSerial(
          folderId: id,
          parentFolderId: parentId,
          folderName: id,
          generatedAt: DateTime.utc(2026),
          aggregate: FolderSerialAggregate(
            totalItems: summary.totalItems,
            fileCount: summary.fileCount,
            folderCount: summary.folderCount,
            totalBytes: summary.totalBytes,
            imageCount: summary.imageCount,
            videoCount: summary.videoCount,
            typeCounts: {
              for (final type in summary.typeCounts) type.extension: type.count,
            },
          ),
          children: entries.map(FolderSerialEntry.fromFile).toList(),
        );
      }

      final rootBytes = await repository.encodeSerial(
        serial('root', [folder, rootFile]),
      );
      await repository.cacheDownloadedSerial('root', rootBytes);
      await repository.cacheDownloadedSerial(
        folder.id,
        await repository.encodeSerial(
          serial(folder.id, [cachedPhoto], parentId: 'previous-parent'),
        ),
      );
      await repository.cacheDownloadedSerial(
        'trash',
        await repository.encodeSerial(serial('trash', [trashFolder])),
      );
      await repository.cacheDownloadedSerial(
        trashFolder.id,
        await repository.encodeSerial(
          serial(trashFolder.id, [trashPhoto], parentId: 'trash'),
        ),
      );
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': folder.id,
        'threadId': folder.threadId,
      });
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': trashFolder.id,
        'threadId': trashFolder.threadId,
      });
      server.add(
        '102',
        const MetadataService().folderMetadataFromFile(trashFolder).toJson(),
        id: trashFolder.namesMessageId,
      );
      server.add(
        '601',
        const MetadataService()
            .fileMetadataFromFile(trashPhoto.copyWith(sizeBytes: 14))
            .toJson(),
        id: trashPhoto.namesMessageId,
      );
      server.add(
        '100',
        const MetadataService()
            .fileMetadataFromFile(rootFile.copyWith(sizeBytes: 6))
            .toJson(),
        id: '112',
      );
      server.add(
        '100',
        const MetadataService().folderMetadataFromFile(folder).toJson(),
        id: '111',
      );
      server.add(
        '600',
        const MetadataService().fileMetadataFromFile(metadataPhoto).toJson(),
        id: '222',
      );
      await storage.synchronizeSerials({
        'root': rootBytes,
        folder.id: await repository.encodeSerial(
          serial(folder.id, [serialPhoto]),
        ),
      });
      final catalog = await storage.loadSerialCatalog();
      server.calls.clear();
      final checking = Completer<void>(), allowCheck = Completer<void>();
      final scanning = Completer<void>(), allowScan = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.method == 'GET') {
              if (request.uri.path == '/channels/30/messages') {
                if (!checking.isCompleted) checking.complete();
                await allowCheck.future;
              }
              if (request.uri.path == '/channels/100/messages') {
                if (!scanning.isCompleted) scanning.complete();
                await allowScan.future;
              }
            }
            handler.next(request);
          },
        ),
      );
      final state = AppState(discord: storage, settings: storage.settings);
      final finished = Completer<void>();
      var showedServerProgress = false;
      state.addListener(() {
        showedServerProgress |=
            state.serverLoading || state.currentFolderLoading;
        if (!finished.isCompleted &&
            !state.librarySummaryLoading &&
            state.librarySummary.totalBytes == 32) {
          finished.complete();
        }
      });
      try {
        await state.initialize();
        await checking.future.timeout(const Duration(seconds: 10));
        expect(state.startupLoading, isFalse);
        expect(state.librarySummary.totalItems, 5);
        expect(state.librarySummary.fileCount, 3);
        expect(state.librarySummary.totalBytes, 16);
        expect(state.visibleItems.map((item) => item.id), [
          folder.id,
          rootFile.id,
        ]);
        expect(scanning.isCompleted, isFalse);
        allowCheck.complete();

        await scanning.future.timeout(const Duration(seconds: 5));
        expect(state.librarySummary.totalBytes, 20);
        expect(
          await repository.cachedSerialSha256(folder.id),
          catalog[folder.id]!.sha256,
        );
        expect(
          server.calls,
          contains((
            'GET',
            '/channels/50/messages/${catalog[folder.id]!.messageId}',
          )),
        );
        expect(
          server.calls,
          isNot(
            contains((
              'GET',
              '/channels/50/messages/${catalog['root']!.messageId}',
            )),
          ),
        );
        allowScan.complete();

        await finished.future.timeout(const Duration(seconds: 5));
        expect(state.librarySummary.totalItems, 5);
        expect((await repository.loadFolder('root'))?.aggregate.totalBytes, 6);
        final reconciled = await repository.loadFolder(folder.id);
        expect(reconciled?.aggregate.totalBytes, 12);
        expect(
          reconciled?.children.single.encryption,
          metadataPhoto.encryption,
        );
        expect(state.visibleItems.map((item) => item.id), [
          folder.id,
          rootFile.id,
        ]);
        expect(showedServerProgress, isFalse);
      } finally {
        if (!allowCheck.isCompleted) allowCheck.complete();
        if (!allowScan.isCompleted) allowScan.complete();
        state.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        server.dio.close();
        server.cdn.close();
      }
    },
  );

  test(
    'library counts older pages and cached entries after isolated metadata failures',
    () async {
      final server = SharedStorageServer()
        ..channel('50', type: 0)
        ..channel('600', parent: '20');
      final storage = server.storage(MemorySharedStore());
      final folder = _file(
        'raws',
        'RAWs',
        '111',
      ).copyWith(type: OrganessoniumEntryType.folder, threadId: '600');
      final cachedPhoto = _file('cached-raw', 'cached.CR2', '14001').copyWith(
        parentFolderId: folder.id,
        mimeType: 'application/octet-stream',
      );
      final repository = FolderSerialRepository(
        baseDirectory: Directory('${directory.path}/OrganessoniumSerials'),
      );
      Future<void> cache(String id, OrganessoniumFile entry) =>
          repository.cacheDownloadedSerial(
            id,
            const FolderSerialCodec().encodeFolder(
              FolderSerial(
                folderId: id,
                parentFolderId: 'root',
                folderName: id,
                generatedAt: DateTime.utc(2026),
                aggregate: FolderSerialAggregate.empty,
                children: [FolderSerialEntry.fromFile(entry)],
              ),
              schemaVersion: 4,
            ),
          );
      await cache('root', folder);
      await cache(folder.id, cachedPhoto);
      final cachedHash = await repository.cachedSerialSha256(folder.id);
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': folder.id,
        'threadId': folder.threadId,
      });
      const unreadable = {'format': 'organessonium-metadata', 'version': 1};
      server.add('30', unreadable);
      server.add('100', unreadable, id: folder.namesMessageId);
      server.add('600', unreadable, id: cachedPhoto.namesMessageId);
      for (var i = 0; i < 12000; i++) {
        final file = _file(
          'file-$i',
          'file-$i.txt',
          '${2000 + i * 2}',
        ).copyWith(parentFolderId: folder.id);
        server.add(
          '600',
          const MetadataService().fileMetadataFromFile(file).toJson(),
          id: file.namesMessageId,
        );
      }
      final state = AppState(discord: storage, settings: storage.settings);
      final counted = Completer<void>();
      state.addListener(() {
        if (state.librarySummary.fileCount == 12001 && !counted.isCompleted) {
          counted.complete();
        }
      });
      try {
        await state.initialize();
        await counted.future.timeout(const Duration(seconds: 35));
        expect(state.librarySummary.totalItems, 12002);
        expect(state.librarySummary.imageCount, 1);
        expect(state.librarySummary.totalBytes, 12001 * 4);
        expect(state.hasCompleteLibrarySummary, isFalse);
        expect(await repository.cachedSerialSha256(folder.id), cachedHash);
      } finally {
        state.dispose();
        server.dio.close(force: true);
        server.cdn.close(force: true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    },
  );

  test(
    'serial refresh completes before a blocked scan repairs stale visible entries',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      final storage = server.storage(MemorySharedStore());
      final first = _file('first', 'first.txt', '111');
      final removed = _file('removed', 'removed.txt', '112');
      final added = _file('added', 'added.txt', '113');
      final blocked = Completer<void>();
      final started = Completer<void>();
      await storage.synchronizeSerials({
        'root': const FolderSerialCodec().encodeFolder(
          FolderSerial(
            folderId: 'root',
            parentFolderId: 'root',
            folderName: 'root',
            generatedAt: DateTime.utc(2026),
            aggregate: FolderSerialAggregate.empty,
            children: [first, removed].map(FolderSerialEntry.fromFile).toList(),
          ),
        ),
      });
      for (final file in [first, added]) {
        server.add(
          '100',
          const MetadataService().fileMetadataFromFile(file).toJson(),
          id: file.namesMessageId,
        );
      }
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' && r.uri.path == '/channels/100/messages') {
              if (!started.isCompleted) started.complete();
              await blocked.future;
            }
            h.next(r);
          },
        ),
      );
      final state = AppState(discord: storage, settings: storage.settings);
      await state.loadFolderContents(folderId: 'root', folderPath: '/');
      expect(state.visibleItems.map((f) => f.id), ['first', 'removed']);
      final serialAdded = _file('serial-added', 'mapped.txt', '114');
      await storage.synchronizeSerials({
        'root': const FolderSerialCodec().encodeFolder(
          FolderSerial(
            folderId: 'root',
            parentFolderId: 'root',
            folderName: 'root',
            generatedAt: DateTime.utc(2026),
            aggregate: FolderSerialAggregate.empty,
            children: [
              first,
              removed,
              serialAdded,
            ].map(FolderSerialEntry.fromFile).toList(),
          ),
        ),
      });

      await state
          .refreshFromDiscord(countEntireLibrary: true)
          .timeout(const Duration(seconds: 5));
      await started.future.timeout(const Duration(seconds: 5));
      expect(state.serverLoadMessage, startsWith('Index updated in'));
      expect(state.serverLoading, isFalse);
      expect(state.librarySummaryLoading, isTrue);
      expect(state.currentFolderLoading, isFalse);
      expect(state.serverScannedMessages, 0);
      expect(state.visibleItems.map((f) => f.id).toSet(), {
        'first',
        'removed',
        'serial-added',
      });
      final completedMessage = state.serverLoadMessage;
      blocked.complete();
      await state.ensureCompleteLibrarySummary();
      expect(state.visibleItems.map((f) => f.id).toSet(), {'first', 'added'});
      expect(state.serverLoading, isFalse);
      expect(state.librarySummaryLoading, isFalse);
      expect(state.serverLoadMessage, completedMessage);
      expect(state.librarySummary.fileCount, 2);
      expect(state.librarySummary.totalBytes, 8);
      final readingAgain = Completer<void>();
      final continueReading = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' && r.uri.path == '/channels/100/messages') {
              if (!readingAgain.isCompleted) readingAgain.complete();
              await continueReading.future;
            }
            h.next(r);
          },
        ),
      );
      await state.refreshFromDiscord();
      await readingAgain.future.timeout(const Duration(seconds: 5));
      expect(state.librarySummaryLoading, isTrue);
      expect(state.librarySummary.fileCount, 2);
      expect(state.librarySummary.totalBytes, 8);
      final unchangedFiles = state.files;
      continueReading.complete();
      while (state.librarySummaryLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(identical(state.files, unchangedFiles), isTrue);
      state.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.dio.close();
      server.cdn.close();
    },
  );

  test(
    'library counting includes descendants without loading them into Files',
    () async {
      final server = SharedStorageServer()
        ..channel('50', type: 0)
        ..channel('600', parent: '20');
      final storage = server.storage(MemorySharedStore());
      final folder = _file(
        'photos',
        'Photos',
        '111',
      ).copyWith(type: OrganessoniumEntryType.folder, threadId: '600');
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': folder.id,
        'threadId': folder.threadId,
      });
      server.add(
        '100',
        const MetadataService().folderMetadataFromFile(folder).toJson(),
        id: '111',
      );
      for (final file in [
        _file('image', 'image.jpg', '222'),
        _file('notes', 'notes.txt', '333'),
      ]) {
        server.add(
          '600',
          const MetadataService()
              .fileMetadataFromFile(file.copyWith(parentFolderId: folder.id))
              .toJson(),
          id: file.namesMessageId,
        );
      }
      await storage.synchronizeSerials({
        'root': const FolderSerialCodec().encodeFolder(
          FolderSerial(
            folderId: 'root',
            parentFolderId: 'root',
            folderName: 'root',
            generatedAt: DateTime.utc(2026),
            aggregate: const FolderSerialAggregate(
              totalItems: 1,
              fileCount: 0,
              folderCount: 1,
              totalBytes: 0,
              imageCount: 0,
              videoCount: 0,
            ),
            children: [FolderSerialEntry.fromFile(folder)],
          ),
        ),
      });
      final readingChild = Completer<void>();
      final continueReading = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' && r.uri.path == '/channels/600/messages') {
              if (!readingChild.isCompleted) readingChild.complete();
              await continueReading.future;
            }
            h.next(r);
          },
        ),
      );
      final state = AppState(discord: storage, settings: storage.settings);
      await state.refreshFromDiscord();
      await readingChild.future.timeout(const Duration(seconds: 5));
      expect(state.librarySummaryLoading, isTrue);
      expect(state.visibleItems.single.id, folder.id);
      expect(state.librarySummary.folderCount, 1);
      final finished = state.ensureCompleteLibrarySummary();
      continueReading.complete();
      await finished;
      expect(state.librarySummary.totalItems, 3);
      expect(state.librarySummary.fileCount, 2);
      expect(state.librarySummary.folderCount, 1);
      expect(state.librarySummary.totalBytes, 8);
      expect(state.visibleItems.single.id, folder.id);
      state.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.dio.close();
      server.cdn.close();
    },
  );

  test(
    'janitor archives idle pools and folders, audits orphans without deletion',
    () async {
      final server = SharedStorageServer();
      final storage = server.storage(MemorySharedStore());
      server.channels['100']!['parent_id'] = '20';
      server.channel('200', parent: '10');
      server.add('200', {
        'schemaVersion': 1,
        'entryType': 'storageControl',
        'layoutVersion': 2,
        'storageId': 'orphan',
        'ownerId': 'other',
      }, id: '200');
      final message = server.add('200', {
        'entryType': 'payloadReference',
        'schemaVersion': 1,
        'content': 'orphan',
      }, id: '201');
      message['attachments'] = [
        {
          'id': '202',
          'filename': 'chunk.bin',
          'size': 4,
          'url': 'https://cdn.discordapp.com/202',
        },
      ];
      server.channel('300', parent: '10');
      server.add('300', {'entryType': 'unrelated'}, id: '300');
      final before = jsonEncode(server.messages);
      await storage.runJanitor(transfers: [], shouldYield: () => false);
      expect(server.channels['100']!['thread_metadata']['archived'], isTrue);
      expect(server.channels['200']!['thread_metadata']['archived'], isTrue);
      expect(server.channels['300']!['thread_metadata']['archived'], isFalse);
      expect(jsonEncode(server.messages), before);
      expect(server.calls.where((c) => c.$1 == 'DELETE'), isEmpty);
      final log = await File(
        await DebugLogService.instance.localLogPath,
      ).readAsLines();
      final report = log
          .map(jsonDecode)
          .lastWhere((r) => r['event'] == 'maintenance.complete');
      expect(report['orphanPayloadCandidates'], 1);
      server.dio.close();
      server.cdn.close();
    },
  );

  test(
    'janitor preserves recoverable transfers and yields to interactive work',
    () async {
      final server = SharedStorageServer();
      final storage = server.storage(MemorySharedStore());
      server.channel('200', parent: '10');
      server.add('200', {'entryType': 'storageControl'}, id: '200');
      final now = DateTime.now();
      await storage.runJanitor(
        transfers: [
          PersistentTransferState(
            transferId: 'pending',
            transferType: PersistentTransferType.upload,
            status: PersistentTransferStatus.paused,
            threadId: '200',
            createdAt: now,
            updatedAt: now,
          ),
        ],
        shouldYield: () => false,
      );
      expect(server.channels['200']!['thread_metadata']['archived'], isFalse);
      final count = server.calls.length;
      await storage.runJanitor(transfers: [], shouldYield: () => true);
      expect(server.calls.length, count);
      server.dio.close();
      server.cdn.close();
    },
  );
}

OrganessoniumFile _file(String id, String name, String message) =>
    OrganessoniumFile(
      id: id,
      name: name,
      threadId: '400',
      namesMessageId: message,
      path: '/',
      type: OrganessoniumEntryType.file,
      sizeBytes: 4,
      uploadedAt: DateTime.utc(2026),
      batchId: id,
      mimeType: 'text/plain',
      chunkMessageIds: ['401'],
    );
