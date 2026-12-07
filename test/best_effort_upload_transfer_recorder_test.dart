import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/best_effort_upload_transfer_recorder.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';

void main() {
  test('local recorder failures never interrupt the upload flow', () async {
    final operations = <String>[];
    final recorder = BestEffortUploadTransferRecorder(
      _ThrowingUploadRecorder(),
      onError: (operation, _, _) => operations.add(operation),
    );

    await recorder.prepared(
      batchId: 'batch',
      totalChunks: 1,
      chunkSizeBytes: 10,
    );
    await recorder.threadCreated('thread');
    await recorder.chunkUploaded(index: 0, messageId: 'chunk', sizeBytes: 5);
    await recorder.thumbnailUploaded('thumbnail');
    await recorder.videoPreviewChunkUploaded(
      index: 0,
      messageId: 'video',
      sizeBytes: 5,
    );
    await recorder.metadataUploaded('metadata');

    expect(operations, [
      'prepared',
      'threadCreated',
      'chunkUploaded',
      'thumbnailUploaded',
      'videoPreviewChunkUploaded',
      'metadataUploaded',
    ]);
  });
}

class _ThrowingUploadRecorder implements UploadTransferRecorder {
  Never _fail() => throw StateError('local persistence unavailable');

  @override
  Future<void> prepared({
    required String batchId,
    required int totalChunks,
    required int chunkSizeBytes,
    String checksum = '',
  }) async {
    _fail();
  }

  @override
  Future<void> threadCreated(String threadId) async {
    _fail();
  }

  @override
  Future<void> chunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    String checksum = '',
  }) async {
    _fail();
  }

  @override
  Future<void> thumbnailUploaded(String messageId) async {
    _fail();
  }

  @override
  Future<void> videoPreviewChunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
  }) async {
    _fail();
  }

  @override
  Future<void> metadataUploaded(String messageId) async {
    _fail();
  }
}
