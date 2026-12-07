import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'search reports missing folders and observes confirmed renames without REST',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final directory = await Directory.systemTemp.createTemp('local-search-');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      const photoChannel = MethodChannel('com.fluttercandies/photo_manager');
      messenger.setMockMethodCallHandler(
        pathChannel,
        (_) async => directory.path,
      );
      messenger.setMockMethodCallHandler(photoChannel, (_) async => null);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(pathChannel, null);
        messenger.setMockMethodCallHandler(photoChannel, null);
        final databasePath = p.join(directory.path, 'organessonium.db');
        if (await File(databasePath).exists()) {
          await (await openDatabase(databasePath)).close();
        }
        await directory.delete(recursive: true);
      });
      final server = SharedStorageServer()
        ..channel('50', type: 0)
        ..channel('2025', parent: '20');
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final storage = server.storage(MemorySharedStore());
      final state = AppState(discord: storage, settings: storage.settings);
      addTearDown(state.dispose);
      final folder = OrganessoniumFile.folder(
        'Álbuns',
        '/',
      ).copyWith(id: 'photos', threadId: '2025', namesMessageId: '9001');
      final file = OrganessoniumFile(
        id: 'fixture',
        name: 'Coração.png',
        threadId: '2026',
        namesMessageId: '9002',
        path: '/Álbuns',
        parentFolderId: folder.id,
        type: OrganessoniumEntryType.file,
        mimeType: 'image/png',
        sizeBytes: 1024,
        batchId: 'fixture-batch',
        chunkMessageIds: const ['2027'],
        uploadedAt: DateTime.utc(2026),
      );
      final repository = FolderSerialRepository();
      Future<Uint8List> serial(String id, List<OrganessoniumFile> files) =>
          repository.encodeSerial(
            FolderSerial(
              folderId: id,
              parentFolderId: 'root',
              folderName: id,
              generatedAt: DateTime.utc(2026),
              aggregate: FolderSerialAggregate.empty,
              children: files.map(FolderSerialEntry.fromFile).toList(),
            ),
          );
      await repository.cacheDownloadedSerial(
        'root',
        await serial('root', [folder]),
      );
      final missing = await state.queryLibrary('coração');
      expect(missing.entries, isEmpty);
      expect(missing.complete, isFalse);
      expect(server.calls, isEmpty);

      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': folder.id,
        'threadId': folder.threadId,
      });
      server.add(
        folder.threadId,
        const MetadataService().fileMetadataFromFile(file).toJson(),
        id: file.namesMessageId,
      );
      await storage.synchronizeSerials({
        folder.id: await serial(folder.id, [file]),
      });
      expect(
        await state.loadFolderContents(
          folderId: folder.id,
          folderPath: '/Álbuns',
        ),
        isTrue,
      );

      server.calls.clear();
      final found = await state.queryLibrary(
        'corac\u0327a\u0303o ext:png path:/álbuns',
      );
      expect(found.complete, isTrue);
      expect(found.entries.single.id, file.id);
      expect((await state.queryLibrary('type:video')).entries, isEmpty);
      expect(server.calls, isEmpty);

      await state.renameEntry(file, 'Foto.png');
      expect(await state.searchLibrary('coração'), isEmpty);
      expect((await state.searchLibrary('foto ext:png')).single.id, file.id);
    },
  );
}
