enum BackupQueueStatus {
  pending,
  scanning,
  queued,
  uploading,
  uploaded,
  failed,
  paused,
  skipped,
}

class BackupQueueItem {
  const BackupQueueItem({
    required this.id,
    required this.mediaId,
    required this.fileName,
    required this.mimeType,
    required this.mediaType,
    required this.sizeBytes,
    required this.createdAt,
    required this.modifiedAt,
    this.albumId = '',
    this.albumName = '',
    this.localPath = '',
    this.status = BackupQueueStatus.queued,
    this.retryCount = 0,
    this.lastError = '',
    this.uploadedFileId = '',
    this.threadId = '',
    this.messageId = '',
    this.thumbnailPath = '',
    this.videoPreview480pPath = '',
    this.progress = 0,
    this.transferredBytes = 0,
    this.retryAt,
    this.stageMessage = '',
  });

  final String id;
  final String mediaId;
  final String albumId;
  final String albumName;
  final String fileName;
  final String localPath;
  final String mimeType;
  final String mediaType;
  final int sizeBytes;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final BackupQueueStatus status;
  final int retryCount;
  final String lastError;
  final String uploadedFileId;
  final String threadId;
  final String messageId;
  final String thumbnailPath;
  final String videoPreview480pPath;
  final double progress;
  final int transferredBytes;
  final DateTime? retryAt;
  final String stageMessage;

  bool get isPhoto => mediaType == 'image';
  bool get isVideo => mediaType == 'video';

  BackupQueueItem copyWith({
    String? localPath,
    int? sizeBytes,
    BackupQueueStatus? status,
    int? retryCount,
    String? lastError,
    String? uploadedFileId,
    String? threadId,
    String? messageId,
    String? thumbnailPath,
    String? videoPreview480pPath,
    double? progress,
    int? transferredBytes,
    DateTime? retryAt,
    bool clearRetry = false,
    String? stageMessage,
  }) {
    return BackupQueueItem(
      id: id,
      mediaId: mediaId,
      albumId: albumId,
      albumName: albumName,
      fileName: fileName,
      localPath: localPath ?? this.localPath,
      mimeType: mimeType,
      mediaType: mediaType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      createdAt: createdAt,
      modifiedAt: modifiedAt,
      status: status ?? this.status,
      retryCount: retryCount ?? this.retryCount,
      lastError: lastError ?? this.lastError,
      uploadedFileId: uploadedFileId ?? this.uploadedFileId,
      threadId: threadId ?? this.threadId,
      messageId: messageId ?? this.messageId,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      videoPreview480pPath: videoPreview480pPath ?? this.videoPreview480pPath,
      progress: progress ?? this.progress,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      retryAt: clearRetry ? null : retryAt ?? this.retryAt,
      stageMessage: stageMessage ?? this.stageMessage,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'media_id': mediaId,
      'album_id': albumId,
      'album_name': albumName,
      'file_name': fileName,
      'local_path': localPath,
      'mime_type': mimeType,
      'media_type': mediaType,
      'size_bytes': sizeBytes,
      'created_at': createdAt.toIso8601String(),
      'modified_at': modifiedAt.toIso8601String(),
      'backup_status': status.name,
      'retry_count': retryCount,
      'last_error': lastError,
      'uploaded_file_id': uploadedFileId,
      'thread_id': threadId,
      'message_id': messageId,
      'thumbnail_path': thumbnailPath,
      'video_preview_480p_path': videoPreview480pPath,
      'progress': progress.clamp(0, 1),
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  static BackupQueueItem fromMap(Map<String, Object?> map) {
    return BackupQueueItem(
      id: map['id'] as String,
      mediaId: map['media_id'] as String,
      albumId: (map['album_id'] as String?) ?? '',
      albumName: (map['album_name'] as String?) ?? '',
      fileName: map['file_name'] as String,
      localPath: (map['local_path'] as String?) ?? '',
      mimeType: (map['mime_type'] as String?) ?? '',
      mediaType: (map['media_type'] as String?) ?? 'image',
      sizeBytes: (map['size_bytes'] as int?) ?? 0,
      createdAt: _date(map['created_at']),
      modifiedAt: _date(map['modified_at']),
      status: BackupQueueStatus.values.firstWhere(
        (value) => value.name == map['backup_status'],
        orElse: () => BackupQueueStatus.queued,
      ),
      retryCount: (map['retry_count'] as int?) ?? 0,
      lastError: (map['last_error'] as String?) ?? '',
      uploadedFileId: (map['uploaded_file_id'] as String?) ?? '',
      threadId: (map['thread_id'] as String?) ?? '',
      messageId: (map['message_id'] as String?) ?? '',
      thumbnailPath: (map['thumbnail_path'] as String?) ?? '',
      videoPreview480pPath: (map['video_preview_480p_path'] as String?) ?? '',
      progress: (map['progress'] as num?)?.toDouble() ?? 0,
    );
  }

  static DateTime _date(Object? value) {
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime.now();
  }
}

class BackupQueueSummary {
  const BackupQueueSummary({
    this.uploaded = 0,
    this.pending = 0,
    this.failed = 0,
  });

  final int uploaded;
  final int pending;
  final int failed;
}
