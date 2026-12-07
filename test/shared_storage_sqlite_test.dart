import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/backup_queue_item.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:organessonium/src/storage/shared_storage_local_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'existing protocol failures return to the gallery queue only once',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final dir = await Directory.systemTemp.createTemp(
        'gallery_retry_recovery_',
      );
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, (_) async => dir.path);
      var database = LocalDatabase();
      try {
        final now = DateTime.now();
        final protocol = BackupQueueItem(
          id: 'protocol',
          mediaId: 'media-protocol',
          fileName: 'photo.jpg',
          mimeType: 'image/jpeg',
          mediaType: 'image',
          sizeBytes: 256,
          createdAt: now,
          modifiedAt: now,
          localPath: '/gallery/photo.jpg',
          status: BackupQueueStatus.failed,
          retryCount: 3,
          lastError:
              'Bad state: Batch result is uncertain. The confirmed data was preserved for recovery.',
        );
        final missing = BackupQueueItem(
          id: 'missing',
          mediaId: 'media-missing',
          fileName: 'missing.jpg',
          mimeType: 'image/jpeg',
          mediaType: 'image',
          sizeBytes: 256,
          createdAt: now,
          modifiedAt: now,
          status: BackupQueueStatus.failed,
          retryCount: 3,
          lastError: 'Media no longer available',
        );
        await database.upsertBackupQueueItems([protocol, missing]);
        await (await database.database).delete(
          'preferences',
          where: 'key = ?',
          whereArgs: ['galleryUploadRecoveryV1'],
        );
        await (await database.database).close();
        database = LocalDatabase();
        var rows = await database.listBackupQueue();
        final recovered = rows.singleWhere((r) => r.id == protocol.id);
        expect(recovered.status, BackupQueueStatus.queued);
        expect(recovered.retryCount, 0);
        expect(recovered.mediaId, protocol.mediaId);
        expect(recovered.localPath, protocol.localPath);
        expect(
          rows.singleWhere((r) => r.id == missing.id).status,
          BackupQueueStatus.failed,
        );
        await database.upsertBackupQueueItem(protocol);
        await (await database.database).close();
        database = LocalDatabase();
        rows = await database.listBackupQueue();
        expect(rows.singleWhere((r) => r.id == protocol.id).retryCount, 3);
        expect(
          rows.singleWhere((r) => r.id == protocol.id).status,
          BackupQueueStatus.failed,
        );
      } finally {
        await (await database.database).close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(paths, null);
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'shared upload and thumbnail download complete with real SQLite',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final dir = await Directory.systemTemp.createTemp(
        'shared_sqlite_regression_',
      );
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, (_) async => dir.path);
      final local = SqliteSharedStorageLocalStore(
        directory: Directory('${dir.path}/store'),
      );
      final server = SharedStorageServer();
      final storage = server.storage(local);
      final source = await File(
        '${dir.path}/photo.jpg',
      ).writeAsBytes([1, 2, 3, 4]);
      final thumbnail = await File(
        '${dir.path}/thumb.jpg',
      ).writeAsBytes([5, 6, 7]);
      try {
        final uploaded = await storage
            .uploadFile(
              file: source,
              logicalPath: '/',
              parentFolderId: 'root',
              previewFile: thumbnail,
            )
            .timeout(const Duration(seconds: 10));
        final preview = await storage
            .downloadPreview(
              file: uploaded,
              targetPath: '${dir.path}/download.jpg',
            )
            .timeout(const Duration(seconds: 10));
        expect(await File(preview!).readAsBytes(), [5, 6, 7]);
        final result = await storage.loadFolderEntries(folderId: 'root');
        expect(result.single.id, uploaded.id);
        final secondLocal = SqliteSharedStorageLocalStore(
          directory: Directory('${dir.path}/store'),
        );
        final secondStorage = server.storage(secondLocal);
        await Future.wait([
          storage.recoverSharedStorage([]),
          for (var i = 0; i < 8; i++)
            secondStorage.downloadPreview(
              file: uploaded,
              targetPath: '${dir.path}/concurrent-$i.jpg',
            ),
        ]).timeout(const Duration(seconds: 10));
        expect(await File('${dir.path}/concurrent-7.jpg').readAsBytes(), [
          5,
          6,
          7,
        ]);
        await secondLocal.close();
      } finally {
        server.dio.close(force: true);
        server.cdn.close(force: true);
        await local.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(paths, null);
        await dir.delete(recursive: true);
      }
    },
  );
}
