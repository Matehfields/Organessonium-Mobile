import '../models/persistent_transfer_state.dart';
import '../models/encryption_metadata.dart';
import '../models/chunk_reference.dart';
import '../models/storage_layout.dart';
import '../models/content_checksums.dart';

abstract interface class ChecksummedUploadTransferRecorder {
  Future<void> checksumsPrepared(ContentChecksums checksums);
}

/// Cancellation that keeps authenticated, committed data for later recovery.
abstract interface class TransferInterruption {}

/// Optional checkpoint extension. Legacy recorder interfaces stay compatible.
abstract interface class PayloadUploadTransferRecorder {
  PersistentTransferState? get resumeState;
  Future<void> payloadPrepared({
    required String fileId,
    required EncryptionMetadata encryption,
    required int payloadLayoutVersion,
    required String checksum,
    String tempPath = '',
  });
  Future<void> chunksUploaded(List<TransferChunkState> chunks);
  Future<void> videoPreviewUploaded({
    required List<ChunkReference> chunkRefs,
    required int sizeBytes,
  });
}

abstract interface class PayloadDownloadTransferRecorder {
  PersistentTransferState? get resumeState;
  Future<void> assemblyPrepared(String path);
  Future<void> payloadChunkDownloaded(TransferChunkState chunk);
}

/// Reports original-file bytes without changing the durable checkpoint.
abstract interface class TransferByteProgressRecorder {
  void transferBytes(int bytes);
}

abstract interface class SharedUploadTransferRecorder
    implements PayloadUploadTransferRecorder {
  Future<void> sharedPrepared({
    required String fileId,
    required String versionId,
    required EncryptionMetadata encryption,
  });
  Future<void> storageAssigned({
    required StorageLayout storage,
    required String threadId,
  });
  Future<void> thumbnailReferenceUploaded(AttachmentReference reference);
}

abstract interface class VideoPreparationRecorder {
  Future<void> videoPrepared({required bool fastStartApplied});
}

abstract class UploadTransferRecorder {
  Future<void> prepared({
    required String batchId,
    required int totalChunks,
    required int chunkSizeBytes,
    String checksum = '',
  });

  Future<void> threadCreated(String threadId);

  Future<void> chunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    String checksum = '',
  });

  Future<void> thumbnailUploaded(String messageId);

  Future<void> videoPreviewChunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
  });

  Future<void> metadataUploaded(String messageId);
}

abstract class DownloadTransferRecorder {
  Future<void> prepared({required List<TransferChunkState> chunks});

  Future<void> chunkDownloaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    required String tempChunkPath,
  });
}
