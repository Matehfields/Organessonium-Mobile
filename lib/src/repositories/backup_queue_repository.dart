import '../models/backup_queue_item.dart';
import '../models/gallery_backup_settings.dart';
import '../storage/local_database.dart';

class BackupQueueRepository {
  BackupQueueRepository(this._database);

  final LocalDatabase _database;

  Future<List<BackupQueueItem>> list({
    Set<BackupQueueStatus>? statuses,
    int? limit,
  }) {
    return _database.listBackupQueue(statuses: statuses, limit: limit);
  }

  Future<Set<String>> mediaIds() => _database.backupMediaIds();

  Future<List<BackupQueueItem>> eligible(
    GalleryBackupSettings settings, {
    int? limit,
  }) => _database.listEligibleBackupItems(settings, limit: limit);

  Future<bool> claim(BackupQueueItem item, String owner) =>
      _database.claimBackupItem(item, owner);

  Future<bool> finish(BackupQueueItem item, String owner) =>
      _database.finishBackupItem(item, owner);

  Future<void> upsert(BackupQueueItem item) {
    return _database.upsertBackupQueueItem(item);
  }

  Future<int> upsertAll(Iterable<BackupQueueItem> items) {
    return _database.upsertBackupQueueItems(items);
  }

  Future<String?> scanCursor() => _database.loadBackupScanCursor();

  Future<void> saveScanCursor(String value) =>
      _database.saveBackupScanCursor(value);

  Future<BackupQueueSummary> summary() => _database.backupQueueSummary();

  Future<void> clearFailed() => _database.clearFailedBackupQueue();

  Future<void> clearAll() => _database.clearBackupQueue();

  Future<void> pausePending(bool paused) {
    return _database.pauseBackupQueue(paused);
  }

  Future<void> resetInterrupted() => _database.resetInterruptedBackupQueue();

  Future<void> retryExhausted() => _database.retryExhaustedBackupItems();

  Future<void> prunePendingToAlbums(List<String> albumIds) {
    return _database.prunePendingBackupQueueToAlbums(albumIds);
  }
}
