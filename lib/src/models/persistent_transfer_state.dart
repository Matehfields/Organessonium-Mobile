import 'dart:convert';

import '../utils/path_rules.dart';
import 'chunk_reference.dart';
import 'encryption_metadata.dart';
import 'organessonium_file.dart';
import 'storage_layout.dart';
import 'content_checksums.dart';

class PayloadLayoutException extends FormatException {
  const PayloadLayoutException(super.message);
}

enum PersistentTransferType { upload, download }

enum PersistentTransferStatus {
  queued,
  preparing,
  uploading,
  downloading,
  paused,
  completed,
  failed,
  cancelled,
  recovering,
}

class TransferChunkState {
  const TransferChunkState({
    required this.index,
    required this.messageId,
    this.sizeBytes = 0,
    this.attachmentId = '',
    this.logicalSizeBytes = 0,
    this.checksum = '',
    this.downloaded = false,
    this.tempChunkPath = '',
  });

  final int index;
  final String messageId;
  final int sizeBytes;
  final String attachmentId;
  final int logicalSizeBytes;
  final String checksum;
  final bool downloaded;
  final String tempChunkPath;

  Map<String, Object?> toJson() {
    return {
      'index': index,
      'messageId': messageId,
      'sizeBytes': sizeBytes,
      if (attachmentId.isNotEmpty) 'attachmentId': attachmentId,
      if (logicalSizeBytes > 0) 'logicalSizeBytes': logicalSizeBytes,
      if (checksum.isNotEmpty) 'checksum': checksum,
      if (downloaded) 'downloaded': downloaded,
      if (tempChunkPath.isNotEmpty) 'tempChunkPath': tempChunkPath,
    };
  }

  factory TransferChunkState.fromJson(Map<String, dynamic> json) {
    return TransferChunkState(
      index: (json['index'] as num?)?.toInt() ?? 0,
      messageId: json['messageId']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      attachmentId: json['attachmentId'] is String
          ? json['attachmentId'] as String
          : '',
      logicalSizeBytes: (json['logicalSizeBytes'] as num?)?.toInt() ?? 0,
      checksum: json['checksum']?.toString() ?? '',
      downloaded: json['downloaded'] == true,
      tempChunkPath: json['tempChunkPath']?.toString() ?? '',
    );
  }
}

class PersistentTransferState {
  const PersistentTransferState({
    required this.transferId,
    required this.transferType,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.accountScope = '',
    this.sourcePath = '',
    this.fastStartApplied = false,
    this.fileId = '',
    this.versionId = '',
    this.storage,
    this.checksums,
    this.sharedAllocationPending = false,
    this.thumbnailRef,
    this.payloadLayoutVersion = 1,
    this.encryption,
    this.fileName = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.checksum = '',
    this.targetFolderId,
    this.destinationPath = '',
    this.logicalPath = '',
    this.exportToDownloads = false,
    this.replacementFileId = '',
    this.replacementMetadataMessageId = '',
    this.replacementMetadata,
    this.downloadMetadata,
    this.tempPath = '',
    this.threadId = '',
    this.batchId = '',
    this.chunkSizeBytes = 0,
    this.totalChunks = 0,
    this.uploadedChunks = const [],
    this.downloadChunks = const [],
    this.pendingChunks = const [],
    this.thumbnailMessageId,
    this.videoPreview480pChunks = const [],
    this.videoPreview480pChunkRefs,
    this.videoPreviewSizeBytes = 0,
    this.metadataMessageId,
    this.lastError,
    this.retryCount = 0,
    this.progress = 0,
    this.stateFilePath = '',
  });

  final String transferId;
  final PersistentTransferType transferType;
  final PersistentTransferStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String accountScope;
  final String sourcePath;
  final bool fastStartApplied;
  final String fileId;
  final String versionId;
  final StorageLayout? storage;
  final ContentChecksums? checksums;
  final bool sharedAllocationPending;
  final AttachmentReference? thumbnailRef;
  final int payloadLayoutVersion;
  final EncryptionMetadata? encryption;
  final String fileName;
  final String mimeType;
  final int sizeBytes;
  final String checksum;
  final String? targetFolderId;
  final String destinationPath;
  final String logicalPath;
  final bool exportToDownloads;
  final String replacementFileId;
  final String replacementMetadataMessageId;
  final Map<String, dynamic>? replacementMetadata;
  final Map<String, dynamic>? downloadMetadata;
  final String tempPath;
  final String threadId;
  final String batchId;
  final int chunkSizeBytes;
  final int totalChunks;
  final List<TransferChunkState> uploadedChunks;
  final List<TransferChunkState> downloadChunks;
  final List<int> pendingChunks;
  final String? thumbnailMessageId;
  final List<TransferChunkState> videoPreview480pChunks;
  final List<ChunkReference>? videoPreview480pChunkRefs;
  final int videoPreviewSizeBytes;
  final String? metadataMessageId;
  final String? lastError;
  final int retryCount;
  final double progress;
  final String stateFilePath;

  bool get isTerminal =>
      status == PersistentTransferStatus.completed ||
      status == PersistentTransferStatus.failed ||
      status == PersistentTransferStatus.cancelled;

  /// A source selected through Android has not become a staged file yet.
  bool get needsUploadSourceSelection =>
      transferType == PersistentTransferType.upload &&
      sourcePath.isEmpty &&
      versionId.isEmpty &&
      threadId.isEmpty &&
      uploadedChunks.isEmpty;

  /// A pool may contain unrelated files and multiple versions of one file.
  bool matchesPayload(OrganessoniumFile file) {
    if (fileId.isEmpty || file.id != fileId || !file.isFile) return false;
    if (threadId.isNotEmpty && file.threadId != threadId) return false;
    if (versionId.isNotEmpty && file.versionIdentity != versionId) return false;
    final chunks = transferType == PersistentTransferType.download
        ? downloadChunks
        : uploadedChunks;
    final refs = file.chunkRefs;
    final byIndex = refs == null
        ? null
        : {for (final ref in refs) ref.index: ref};
    var comparedReference = false;
    for (final chunk in chunks) {
      if (chunk.messageId.isEmpty) continue;
      final ref = byIndex?[chunk.index];
      final messageId =
          ref?.messageId ??
          (chunk.index >= 0 && chunk.index < file.chunkMessageIds.length
              ? file.chunkMessageIds[chunk.index]
              : null);
      if (messageId != chunk.messageId ||
          (chunk.attachmentId.isNotEmpty &&
              ref?.attachmentId != chunk.attachmentId)) {
        return false;
      }
      comparedReference = true;
    }
    return versionId.isNotEmpty ||
        comparedReference ||
        (file.versionId.isEmpty &&
            metadataMessageId?.isNotEmpty == true &&
            file.namesMessageId == metadataMessageId);
  }

  PersistentTransferState copyWith({
    String? accountScope,
    PersistentTransferStatus? status,
    DateTime? updatedAt,
    String? sourcePath,
    bool? fastStartApplied,
    String? fileId,
    String? versionId,
    StorageLayout? storage,
    ContentChecksums? checksums,
    bool? sharedAllocationPending,
    AttachmentReference? thumbnailRef,
    int? payloadLayoutVersion,
    EncryptionMetadata? encryption,
    String? fileName,
    String? mimeType,
    int? sizeBytes,
    String? checksum,
    String? targetFolderId,
    String? destinationPath,
    String? logicalPath,
    bool? exportToDownloads,
    String? replacementFileId,
    String? replacementMetadataMessageId,
    Map<String, dynamic>? replacementMetadata,
    Map<String, dynamic>? downloadMetadata,
    String? tempPath,
    String? threadId,
    String? batchId,
    int? chunkSizeBytes,
    int? totalChunks,
    List<TransferChunkState>? uploadedChunks,
    List<TransferChunkState>? downloadChunks,
    List<int>? pendingChunks,
    String? thumbnailMessageId,
    List<TransferChunkState>? videoPreview480pChunks,
    List<ChunkReference>? videoPreview480pChunkRefs,
    int? videoPreviewSizeBytes,
    String? metadataMessageId,
    String? lastError,
    int? retryCount,
    double? progress,
    String? stateFilePath,
  }) {
    return PersistentTransferState(
      transferId: transferId,
      accountScope: accountScope ?? this.accountScope,
      transferType: transferType,
      status: status ?? this.status,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
      sourcePath: sourcePath ?? this.sourcePath,
      fastStartApplied: fastStartApplied ?? this.fastStartApplied,
      fileId: fileId ?? this.fileId,
      versionId: versionId ?? this.versionId,
      storage: storage ?? this.storage,
      checksums: checksums ?? this.checksums,
      sharedAllocationPending:
          sharedAllocationPending ?? this.sharedAllocationPending,
      thumbnailRef: thumbnailRef ?? this.thumbnailRef,
      payloadLayoutVersion: payloadLayoutVersion ?? this.payloadLayoutVersion,
      encryption: encryption ?? this.encryption,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      checksum: checksum ?? this.checksum,
      targetFolderId: targetFolderId ?? this.targetFolderId,
      destinationPath: destinationPath ?? this.destinationPath,
      logicalPath: logicalPath ?? this.logicalPath,
      exportToDownloads: exportToDownloads ?? this.exportToDownloads,
      replacementFileId: replacementFileId ?? this.replacementFileId,
      replacementMetadataMessageId:
          replacementMetadataMessageId ?? this.replacementMetadataMessageId,
      replacementMetadata: replacementMetadata ?? this.replacementMetadata,
      downloadMetadata: downloadMetadata ?? this.downloadMetadata,
      tempPath: tempPath ?? this.tempPath,
      threadId: threadId ?? this.threadId,
      batchId: batchId ?? this.batchId,
      chunkSizeBytes: chunkSizeBytes ?? this.chunkSizeBytes,
      totalChunks: totalChunks ?? this.totalChunks,
      uploadedChunks: uploadedChunks ?? this.uploadedChunks,
      downloadChunks: downloadChunks ?? this.downloadChunks,
      pendingChunks: pendingChunks ?? this.pendingChunks,
      thumbnailMessageId: thumbnailMessageId ?? this.thumbnailMessageId,
      videoPreview480pChunks:
          videoPreview480pChunks ?? this.videoPreview480pChunks,
      videoPreview480pChunkRefs:
          videoPreview480pChunkRefs ?? this.videoPreview480pChunkRefs,
      videoPreviewSizeBytes:
          videoPreviewSizeBytes ?? this.videoPreviewSizeBytes,
      metadataMessageId: metadataMessageId ?? this.metadataMessageId,
      lastError: lastError,
      retryCount: retryCount ?? this.retryCount,
      progress: progress ?? this.progress,
      stateFilePath: stateFilePath ?? this.stateFilePath,
    );
  }

  Map<String, Object?> toJson() {
    validatePayloadLayout();
    return {
      'transferId': transferId,
      if (accountScope.isNotEmpty) 'accountScope': accountScope,
      if (replacementMetadata != null)
        'replacement': {
          'metadataMessageId': replacementMetadataMessageId,
          'path': logicalPath,
          'metadata': replacementMetadata,
        },
      if (downloadMetadata != null) 'downloadMetadata': downloadMetadata,
      'transferType': transferType.name,
      'status': status.name,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      if (sourcePath.isNotEmpty) 'sourcePath': sourcePath,
      if (fastStartApplied) 'fastStartApplied': true,
      if (fileId.isNotEmpty) 'fileId': fileId,
      if (versionId.isNotEmpty) 'versionId': versionId,
      if (storage != null) 'storage': storage!.toJson(),
      if (checksums != null) 'checksums': checksums!.toJson(),
      if (payloadLayoutVersion == 3)
        'sharedAllocationPending': sharedAllocationPending,
      if (thumbnailRef != null) 'thumbnailRef': thumbnailRef!.toJson(),
      'payloadLayoutVersion': payloadLayoutVersion,
      if (encryption != null && !encryption!.isLegacy)
        'encryption': encryption!.toJson(),
      'fileName': fileName,
      'mimeType': mimeType,
      'sizeBytes': sizeBytes,
      if (checksum.isNotEmpty) 'checksum': checksum,
      'targetFolderId': targetFolderId,
      if (destinationPath.isNotEmpty) 'destinationPath': destinationPath,
      if (logicalPath.isNotEmpty) 'logicalPath': logicalPath,
      if (exportToDownloads) 'exportToDownloads': true,
      if (replacementFileId.isNotEmpty) 'replacementFileId': replacementFileId,
      if (replacementMetadataMessageId.isNotEmpty)
        'replacementMetadataMessageId': replacementMetadataMessageId,
      if (tempPath.isNotEmpty) 'tempPath': tempPath,
      if (threadId.isNotEmpty) 'threadId': threadId,
      if (batchId.isNotEmpty) 'batchId': batchId,
      if (chunkSizeBytes > 0) 'chunkSizeBytes': chunkSizeBytes,
      if (totalChunks > 0) 'totalChunks': totalChunks,
      'uploadedChunks': uploadedChunks.map((chunk) => chunk.toJson()).toList(),
      'chunks': downloadChunks.map((chunk) => chunk.toJson()).toList(),
      'pendingChunks': pendingChunks,
      if (thumbnailRef == null) 'thumbnailMessageId': thumbnailMessageId,
      'videoPreview480pChunks': videoPreview480pChunks
          .map((chunk) => chunk.toJson())
          .toList(),
      if (videoPreview480pChunkRefs != null)
        'videoPreview480pChunkRefs': ChunkReference.validate(
          videoPreview480pChunkRefs!,
        ).map((ref) => ref.toJson()).toList(),
      if (videoPreviewSizeBytes > 0)
        'videoPreviewSizeBytes': videoPreviewSizeBytes,
      'metadataMessageId': metadataMessageId,
      'lastError': lastError,
      'retryCount': retryCount,
      'progress': progress,
    };
  }

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory PersistentTransferState.fromJson(
    Map<String, dynamic> json, {
    String stateFilePath = '',
  }) {
    final layout = json.containsKey('payloadLayoutVersion')
        ? json['payloadLayoutVersion']
        : 1;
    if (layout is! int || (layout != 1 && layout != 2 && layout != 3)) {
      throw const PayloadLayoutException(
        'Unsupported payloadLayoutVersion in transfer checkpoint.',
      );
    }
    ContentChecksums? checksums;
    try {
      checksums = ContentChecksums.read(json);
    } on FormatException {
      throw const PayloadLayoutException(
        'Invalid content checksums in transfer checkpoint.',
      );
    }
    final state = PersistentTransferState(
      transferId: json['transferId']?.toString() ?? '',
      accountScope: json['accountScope'] as String? ?? '',
      transferType: _type(json['transferType']),
      status: _status(json['status']),
      createdAt: _date(json['createdAt']),
      updatedAt: _date(json['updatedAt']),
      sourcePath: json['sourcePath']?.toString() ?? '',
      fastStartApplied: json['fastStartApplied'] == true,
      fileId: json['fileId']?.toString() ?? '',
      versionId: json['versionId'] is String ? json['versionId'] as String : '',
      storage: StorageLayout.read(json),
      checksums: checksums,
      sharedAllocationPending: json['sharedAllocationPending'] == true,
      thumbnailRef: AttachmentReference.read(json, 'thumbnailRef'),
      payloadLayoutVersion: layout,
      encryption: json['encryption'] == null
          ? null
          : EncryptionMetadata.fromJson(json['encryption']),
      fileName: json['fileName']?.toString() ?? '',
      mimeType: json['mimeType']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      checksum: json['checksum']?.toString() ?? '',
      targetFolderId: _nullable(json['targetFolderId']),
      destinationPath: json['destinationPath']?.toString() ?? '',
      logicalPath: json['logicalPath']?.toString() ?? '',
      exportToDownloads: json['exportToDownloads'] == true,
      replacementFileId: json['replacementFileId']?.toString() ?? '',
      replacementMetadataMessageId:
          json['replacementMetadataMessageId']?.toString() ?? '',
      replacementMetadata:
          json['replacement'] is Map &&
              (json['replacement'] as Map)['metadata'] is Map
          ? Map<String, dynamic>.from(
              (json['replacement'] as Map)['metadata'] as Map,
            )
          : null,
      downloadMetadata: json['downloadMetadata'] is Map
          ? Map<String, dynamic>.from(json['downloadMetadata'] as Map)
          : null,
      tempPath: json['tempPath']?.toString() ?? '',
      threadId: json['threadId']?.toString() ?? '',
      batchId: json['batchId']?.toString() ?? '',
      chunkSizeBytes: (json['chunkSizeBytes'] as num?)?.toInt() ?? 0,
      totalChunks: (json['totalChunks'] as num?)?.toInt() ?? 0,
      uploadedChunks: layout >= 2
          ? _strictCheckpointChunks(json['uploadedChunks'] ?? const [])
          : _chunks(json['uploadedChunks']),
      downloadChunks: layout >= 2
          ? _strictCheckpointChunks(json['chunks'] ?? const [])
          : _chunks(json['chunks']),
      pendingChunks: _ints(json['pendingChunks']),
      thumbnailMessageId: json['thumbnailRef'] is Map
          ? AttachmentReference.fromJson(json['thumbnailRef']).messageId
          : _nullable(json['thumbnailMessageId']),
      videoPreview480pChunks: _chunks(json['videoPreview480pChunks']),
      videoPreview480pChunkRefs: json.containsKey('videoPreview480pChunkRefs')
          ? _checkpointPreviewRefs(json['videoPreview480pChunkRefs'])
          : null,
      videoPreviewSizeBytes:
          (json['videoPreviewSizeBytes'] as num?)?.toInt() ?? 0,
      metadataMessageId: _nullable(json['metadataMessageId']),
      lastError: _nullable(json['lastError']),
      retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      stateFilePath: stateFilePath,
    );
    state.validatePayloadLayout();
    return state;
  }

  void validatePayloadLayout() {
    try {
      checksums?.validate(
        sizeBytes,
        chunkCount: totalChunks > 0 ? totalChunks : null,
      );
    } on FormatException {
      throw const PayloadLayoutException(
        'Content checksums do not match the transfer layout.',
      );
    }
    if (payloadLayoutVersion != 1 &&
        payloadLayoutVersion != 2 &&
        payloadLayoutVersion != 3) {
      throw const PayloadLayoutException(
        'Unsupported payloadLayoutVersion in transfer checkpoint.',
      );
    }
    if (payloadLayoutVersion == 3 &&
        !sharedAllocationPending &&
        (storage?.isShared != true ||
            threadId.trim().isEmpty ||
            fileId.trim().isEmpty ||
            versionId.trim().isEmpty)) {
      throw const PayloadLayoutException(
        'Incomplete shared-storage allocation.',
      );
    }
    if (payloadLayoutVersion == 3 &&
        sharedAllocationPending &&
        uploadedChunks.isNotEmpty) {
      throw const PayloadLayoutException(
        'Unallocated shared upload has confirmed chunks.',
      );
    }
    if (payloadLayoutVersion >= 2 && uploadedChunks.isNotEmpty) {
      try {
        if (fileId.isEmpty ||
            encryption == null ||
            encryption!.isLegacy ||
            uploadedChunks.any((c) => c.sizeBytes != c.logicalSizeBytes + 70)) {
          throw const FormatException(
            'Missing upload encryption context or logical chunk size.',
          );
        }
        ChunkReference.validate(
          [
            for (final c in uploadedChunks)
              ChunkReference(
                index: c.index,
                messageId: c.messageId,
                attachmentId: c.attachmentId,
              ),
          ],
          partial: true,
          totalChunks: totalChunks,
        );
      } on FormatException {
        throw const PayloadLayoutException(
          'Invalid multi-attachment upload checkpoint.',
        );
      }
    }
    if (payloadLayoutVersion >= 2 && downloadChunks.isNotEmpty) {
      try {
        ChunkReference.validate([
          for (final c in downloadChunks)
            ChunkReference(
              index: c.index,
              messageId: c.messageId,
              attachmentId: c.attachmentId,
            ),
        ]);
      } on FormatException {
        throw const PayloadLayoutException(
          'Invalid multi-attachment download checkpoint.',
        );
      }
    }
  }

  static PersistentTransferState upload({
    required String transferId,
    required String sourcePath,
    required String fileName,
    required String mimeType,
    required int sizeBytes,
    required String? targetFolderId,
  }) {
    final now = DateTime.now().toUtc();
    return PersistentTransferState(
      transferId: transferId,
      transferType: PersistentTransferType.upload,
      payloadLayoutVersion: 2,
      status: PersistentTransferStatus.queued,
      createdAt: now,
      updatedAt: now,
      sourcePath: sourcePath,
      fileName: PathRules.cleanFileName(fileName),
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      targetFolderId: targetFolderId,
    );
  }

  static PersistentTransferState download({
    required String transferId,
    required String fileId,
    required String fileName,
    required String mimeType,
    required int sizeBytes,
    required String checksum,
    required String destinationPath,
  }) {
    final now = DateTime.now().toUtc();
    return PersistentTransferState(
      transferId: transferId,
      transferType: PersistentTransferType.download,
      status: PersistentTransferStatus.queued,
      createdAt: now,
      updatedAt: now,
      fileId: fileId,
      fileName: PathRules.cleanFileName(fileName),
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      checksum: checksum,
      destinationPath: destinationPath,
    );
  }
}

PersistentTransferType _type(Object? value) {
  return PersistentTransferType.values.firstWhere(
    (type) => type.name == value?.toString(),
    orElse: () => PersistentTransferType.upload,
  );
}

PersistentTransferStatus _status(Object? value) {
  return PersistentTransferStatus.values.firstWhere(
    (status) => status.name == value?.toString(),
    orElse: () => PersistentTransferStatus.recovering,
  );
}

DateTime _date(Object? value) {
  return DateTime.tryParse(value?.toString() ?? '')?.toUtc() ??
      DateTime.now().toUtc();
}

String? _nullable(Object? value) {
  if (value == null) {
    return null;
  }
  final text = value.toString();
  return text.isEmpty ? null : text;
}

List<TransferChunkState> _chunks(Object? value) {
  if (value is! List) {
    return const [];
  }
  return value
      .whereType<Map>()
      .map(
        (item) => TransferChunkState.fromJson(
          item.map((key, value) => MapEntry(key.toString(), value)),
        ),
      )
      .toList();
}

List<ChunkReference> _checkpointPreviewRefs(Object? value) {
  try {
    return ChunkReference.read({'chunkRefs': value})!;
  } on FormatException {
    throw const PayloadLayoutException(
      'Invalid preview references in transfer checkpoint.',
    );
  }
}

List<TransferChunkState> _strictCheckpointChunks(Object? value) {
  if (value is! List ||
      value.any(
        (c) =>
            c is! Map ||
            c['index'] is! int ||
            (c['index'] as int) < 0 ||
            c['messageId'] is! String ||
            (c['messageId'] as String).trim().isEmpty ||
            c['attachmentId'] is! String ||
            (c['attachmentId'] as String).trim().isEmpty ||
            (c.containsKey('logicalSizeBytes') &&
                (c['logicalSizeBytes'] is! int ||
                    (c['logicalSizeBytes'] as int) < 0)) ||
            (c.containsKey('sizeBytes') &&
                (c['sizeBytes'] is! int || (c['sizeBytes'] as int) < 0)),
      )) {
    throw const PayloadLayoutException(
      'Invalid chunk identity in transfer checkpoint.',
    );
  }
  return _chunks(value);
}

List<int> _ints(Object? value) {
  if (value is! List) {
    return const [];
  }
  return value
      .map((item) => int.tryParse(item.toString()))
      .whereType<int>()
      .toList();
}
