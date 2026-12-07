import 'dart:async';

import 'transfer_recorder.dart';
import '../models/persistent_transfer_state.dart';
import '../models/encryption_metadata.dart';
import '../models/chunk_reference.dart';
import '../models/storage_layout.dart';
import '../models/content_checksums.dart';

typedef UploadRecorderErrorHandler =
    FutureOr<void> Function(
      String operation,
      Object error,
      StackTrace stackTrace,
    );

class BestEffortUploadTransferRecorder
    implements
        UploadTransferRecorder,
        VideoPreparationRecorder,
        SharedUploadTransferRecorder,
        ChecksummedUploadTransferRecorder,
        TransferByteProgressRecorder {
  BestEffortUploadTransferRecorder(this._delegate, {this.onError});

  final UploadTransferRecorder _delegate;
  final UploadRecorderErrorHandler? onError;

  @override
  void transferBytes(int bytes) {
    final delegate = _delegate;
    if (delegate is TransferByteProgressRecorder) {
      (delegate as TransferByteProgressRecorder).transferBytes(bytes);
    }
  }

  PayloadUploadTransferRecorder? get _payload =>
      _delegate is PayloadUploadTransferRecorder
      ? _delegate as PayloadUploadTransferRecorder
      : null;
  @override
  PersistentTransferState? get resumeState => _payload?.resumeState;

  @override
  Future<void> checksumsPrepared(ContentChecksums checksums) async {
    final delegate = _delegate;
    if (delegate is! ChecksummedUploadTransferRecorder) {
      throw StateError('A durable checksum recorder is required.');
    }
    await (delegate as ChecksummedUploadTransferRecorder).checksumsPrepared(
      checksums,
    );
  }

  SharedUploadTransferRecorder get _shared {
    final delegate = _delegate;
    if (delegate is SharedUploadTransferRecorder) {
      return delegate as SharedUploadTransferRecorder;
    }
    throw StateError('Shared uploads require a durable V2 checkpoint.');
  }

  @override
  Future<void> sharedPrepared({
    required String fileId,
    required String versionId,
    required EncryptionMetadata encryption,
  }) => _shared.sharedPrepared(
    fileId: fileId,
    versionId: versionId,
    encryption: encryption,
  );

  @override
  Future<void> storageAssigned({
    required StorageLayout storage,
    required String threadId,
  }) => _shared.storageAssigned(storage: storage, threadId: threadId);

  @override
  Future<void> thumbnailReferenceUploaded(AttachmentReference reference) =>
      _shared.thumbnailReferenceUploaded(reference);
  @override
  Future<void> payloadPrepared({
    required String fileId,
    required EncryptionMetadata encryption,
    required int payloadLayoutVersion,
    required String checksum,
    String tempPath = '',
  }) async {
    await _payload?.payloadPrepared(
      fileId: fileId,
      encryption: encryption,
      payloadLayoutVersion: payloadLayoutVersion,
      checksum: checksum,
      tempPath: tempPath,
    );
  }

  @override
  Future<void> chunksUploaded(List<TransferChunkState> chunks) async {
    final payload = _payload;
    // New checkpoints must confirm the complete batch atomically. Failure is
    // propagated so publication cannot outlive a missing recovery checkpoint.
    if (payload != null) {
      await payload.chunksUploaded(chunks);
    } else {
      for (final c in chunks) {
        await _delegate.chunkUploaded(
          index: c.index,
          messageId: c.messageId,
          sizeBytes: c.sizeBytes,
        );
      }
    }
  }

  @override
  Future<void> videoPreviewUploaded({
    required List<ChunkReference> chunkRefs,
    required int sizeBytes,
  }) async => _payload?.videoPreviewUploaded(
    chunkRefs: chunkRefs,
    sizeBytes: sizeBytes,
  );

  @override
  Future<void> videoPrepared({required bool fastStartApplied}) async {
    final delegate = _delegate;
    if (delegate is VideoPreparationRecorder) {
      await _record(
        'videoPrepared',
        () => (delegate as VideoPreparationRecorder).videoPrepared(
          fastStartApplied: fastStartApplied,
        ),
      );
    }
  }

  Future<void> _record(
    String operation,
    Future<void> Function() callback,
  ) async {
    try {
      await callback();
    } catch (error, stackTrace) {
      await onError?.call(operation, error, stackTrace);
      if ((_payload?.resumeState?.payloadLayoutVersion ?? 1) >= 2) {
        rethrow;
      }
    }
  }

  @override
  Future<void> prepared({
    required String batchId,
    required int totalChunks,
    required int chunkSizeBytes,
    String checksum = '',
  }) {
    return _record(
      'prepared',
      () => _delegate.prepared(
        batchId: batchId,
        totalChunks: totalChunks,
        chunkSizeBytes: chunkSizeBytes,
        checksum: checksum,
      ),
    );
  }

  @override
  Future<void> threadCreated(String threadId) {
    return _record('threadCreated', () => _delegate.threadCreated(threadId));
  }

  @override
  Future<void> chunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    String checksum = '',
  }) {
    return _record(
      'chunkUploaded',
      () => _delegate.chunkUploaded(
        index: index,
        messageId: messageId,
        sizeBytes: sizeBytes,
        checksum: checksum,
      ),
    );
  }

  @override
  Future<void> thumbnailUploaded(String messageId) {
    return _record(
      'thumbnailUploaded',
      () => _delegate.thumbnailUploaded(messageId),
    );
  }

  @override
  Future<void> videoPreviewChunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
  }) {
    return _record(
      'videoPreviewChunkUploaded',
      () => _delegate.videoPreviewChunkUploaded(
        index: index,
        messageId: messageId,
        sizeBytes: sizeBytes,
      ),
    );
  }

  @override
  Future<void> metadataUploaded(String messageId) {
    return _record(
      'metadataUploaded',
      () => _delegate.metadataUploaded(messageId),
    );
  }
}
