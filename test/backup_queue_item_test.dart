import 'package:organessonium/src/models/backup_queue_item.dart';
import 'package:test/test.dart';

void main() {
  test('backup queue item persists upload state', () {
    final item = BackupQueueItem(
      id: '42',
      mediaId: '42',
      albumId: 'camera',
      albumName: 'Camera',
      fileName: 'photo.jpg',
      mimeType: 'image/jpeg',
      mediaType: 'image',
      sizeBytes: 1024,
      createdAt: DateTime.utc(2026, 6, 14),
      modifiedAt: DateTime.utc(2026, 6, 14),
      status: BackupQueueStatus.uploaded,
      uploadedFileId: 'file-id',
      threadId: 'thread-id',
      messageId: 'message-id',
      progress: 1,
    );

    final restored = BackupQueueItem.fromMap(item.toMap());

    expect(restored.status, BackupQueueStatus.uploaded);
    expect(restored.isPhoto, isTrue);
    expect(restored.uploadedFileId, 'file-id');
    expect(restored.threadId, 'thread-id');
    expect(restored.progress, 1);
  });
}
