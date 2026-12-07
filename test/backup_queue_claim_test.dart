import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/backup_queue_item.dart';
import 'package:organessonium/src/models/gallery_backup_settings.dart';
import 'package:organessonium/src/repositories/backup_queue_repository.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'eligible work bypasses the first three rows and only one executor owns it',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final directory = await Directory.systemTemp.createTemp('backup-claims-');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      final database = LocalDatabase();
      addTearDown(() async {
        await (await database.database).close();
        messenger.setMockMethodCallHandler(paths, null);
        await directory.delete(recursive: true);
      });
      final ui = BackupQueueRepository(database);
      final worker = BackupQueueRepository(LocalDatabase());
      BackupQueueItem item(
        int id, {
        String album = 'camera',
        String type = 'image',
        int retry = 0,
      }) {
        final date = DateTime.utc(2026, 11, id);
        return BackupQueueItem(
          id: 'row-$id',
          mediaId: 'asset-$id',
          albumId: album,
          mediaType: type,
          mimeType: '$type/fixture',
          fileName: 'fixture-$id',
          sizeBytes: 1,
          createdAt: date,
          modifiedAt: date,
          retryCount: retry,
        );
      }

      final first = item(4);
      final second = item(5);
      await ui.upsertAll([
        item(1, album: 'other'),
        item(2, type: 'video'),
        item(3, retry: 3),
        first,
        second,
      ]);
      const settings = GalleryBackupSettings(
        backupPhotos: true,
        selectedAlbumIds: ['camera'],
      );
      expect(
        (await worker.eligible(settings, limit: 3)).map((entry) => entry.id),
        [first.id, second.id],
      );

      final winners = await Future.wait([
        ui.claim(first, 'ui'),
        worker.claim(first, 'worker'),
      ]);
      expect(winners.where((claimed) => claimed), hasLength(1));
      final owner = winners.first ? 'ui' : 'worker';
      final other = winners.first ? 'worker' : 'ui';
      await worker.resetInterrupted();
      await worker.upsertAll([first]);
      expect((await worker.eligible(settings)).map((entry) => entry.id), [
        second.id,
      ]);
      final complete = first.copyWith(
        status: BackupQueueStatus.uploaded,
        progress: 1,
      );
      expect(await ui.finish(complete, other), isFalse);
      expect(await ui.finish(complete, owner), isTrue);
      expect((await worker.summary()).uploaded, 1);
    },
  );
}
