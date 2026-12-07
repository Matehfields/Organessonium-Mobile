import 'dart:io';

import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../models/organessonium_file.dart';
import '../models/persistent_transfer_state.dart';
import '../models/chunk_reference.dart';
import '../models/encryption_metadata.dart';
import '../models/storage_layout.dart';
import '../models/content_checksums.dart';
import '../storage/shared_storage_local_store.dart';
import '../repositories/transfer_state_repository.dart';
import '../utils/path_rules.dart';
import 'transfer_recorder.dart';
import 'metadata_service.dart';

class TransferManager {
  TransferManager(this._repository, {this._accountScope});

  final TransferStateRepository _repository;
  final String Function()? _accountScope;
  String get accountScope => _accountScope?.call() ?? '';

  bool _inScope(PersistentTransferState state, String? scope) =>
      scope == null || state.accountScope == scope;
  final Map<String, PersistentTransferState> _states = {};
  final Set<String> _clearedTransferIds = {};
  final Map<String, Future<void>> _updates = {};

  Future<List<PersistentTransferState>> loadAll() async {
    final scope = _accountScope?.call();
    final before = Map<String, PersistentTransferState>.of(_states);
    final states = await _repository.list();
    if (scope != _accountScope?.call()) return const [];
    final merged = <String, PersistentTransferState>{};
    for (final state in states) {
      if (!_inScope(state, scope)) continue;
      if (_clearedTransferIds.contains(state.transferId)) continue;
      final current = _states[state.transferId];
      merged[state.transferId] =
          current != null &&
              (!identical(current, before[state.transferId]) ||
                  current.updatedAt.isAfter(state.updatedAt))
          ? current
          : state;
    }
    for (final entry in _states.entries) {
      if (_inScope(entry.value, scope) &&
          !before.containsKey(entry.key) &&
          !_clearedTransferIds.contains(entry.key)) {
        merged.putIfAbsent(entry.key, () => entry.value);
      }
    }
    _states
      ..clear()
      ..addAll(merged);
    return merged.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<List<PersistentTransferState>> recoverInterrupted() async {
    final scope = _accountScope?.call();
    final interrupted = await _repository.interrupted();
    final recovered = <PersistentTransferState>[];
    for (final state in interrupted) {
      if (scope != _accountScope?.call()) break;
      if (!_inScope(state, scope) || state.transferId.startsWith('gallery-'))
        continue;
      _states.putIfAbsent(state.transferId, () => state);
      await _update(
        state.transferId,
        (current) => current.copyWith(
          status: current.needsUploadSourceSelection
              ? PersistentTransferStatus.failed
              : PersistentTransferStatus.recovering,
          lastError: current.needsUploadSourceSelection
              ? null
              : 'Transfer interrupted before app shutdown.',
        ),
      );
      recovered.add(_states[state.transferId]!);
    }
    return recovered;
  }

  Future<List<PersistentTransferState>> markInterruptedByForegroundTimeout({
    required String reason,
  }) async {
    final scope = _accountScope?.call();
    final interrupted = await _repository.interrupted();
    final recovered = <PersistentTransferState>[];
    for (final state in interrupted) {
      if (scope != _accountScope?.call()) break;
      if (!_inScope(state, scope) || state.transferId.startsWith('gallery-'))
        continue;
      _states.putIfAbsent(state.transferId, () => state);
      await _update(
        state.transferId,
        (current) => current.copyWith(
          status: PersistentTransferStatus.recovering,
          lastError: reason,
        ),
      );
      recovered.add(_states[state.transferId]!);
    }
    return recovered;
  }

  Future<PersistentTransferState> createUpload({
    required String transferId,
    required File file,
    required String targetFolderId,
    String logicalPath = '',
    OrganessoniumFile? replacing,
  }) async {
    final scope = accountScope;
    final pending = stateFor(transferId);
    final state = PersistentTransferState.upload(
      transferId: transferId,
      sourcePath: file.path,
      fileName: p.basename(file.path),
      mimeType: lookupMimeType(file.path) ?? 'application/octet-stream',
      sizeBytes: await file.length(),
      targetFolderId: targetFolderId.isEmpty ? null : targetFolderId,
    );
    return save(
      state.copyWith(
        accountScope: scope,
        stateFilePath: pending?.stateFilePath,
        status: PersistentTransferStatus.preparing,
        logicalPath: logicalPath,
        replacementFileId: replacing?.id,
        replacementMetadataMessageId: replacing?.namesMessageId,
        replacementMetadata: replacing == null
            ? null
            : const MetadataService().fileMetadataFromFile(replacing).toJson(),
        fileId: replacing?.id,
        versionId: newStorageId(),
        payloadLayoutVersion: 2,
        storage: const StorageLayout.dedicated(),
      ),
    );
  }

  Future<PersistentTransferState> rememberUploadSelection({
    required String transferId,
    required String fileName,
    required int sizeBytes,
    required String targetFolderId,
    required String logicalPath,
  }) => save(
    PersistentTransferState.upload(
      transferId: transferId,
      sourcePath: '',
      fileName: fileName,
      mimeType: lookupMimeType(fileName) ?? 'application/octet-stream',
      sizeBytes: sizeBytes,
      targetFolderId: targetFolderId,
    ).copyWith(accountScope: accountScope, logicalPath: logicalPath),
  );

  Future<PersistentTransferState> createDownload({
    required String transferId,
    required OrganessoniumFile file,
    required String destinationPath,
    bool exportToDownloads = false,
  }) async {
    final scope = accountScope;
    final chunks = [
      if (file.chunkRefs != null) ...[
        for (final ref in ChunkReference.validate(file.chunkRefs!))
          TransferChunkState(
            index: ref.index,
            messageId: ref.messageId,
            attachmentId: ref.attachmentId,
          ),
      ] else ...[
        for (var i = 0; i < file.chunkMessageIds.length; i++)
          TransferChunkState(index: i, messageId: file.chunkMessageIds[i]),
      ],
    ];
    final state =
        PersistentTransferState.download(
          transferId: transferId,
          fileId: file.id,
          fileName: file.name,
          mimeType: file.mimeType,
          sizeBytes: file.sizeBytes,
          checksum: file.checksum,
          destinationPath: destinationPath,
        ).copyWith(
          accountScope: scope,
          payloadLayoutVersion: file.storage?.isShared == true
              ? 3
              : file.chunkRefs == null
              ? 1
              : 2,
          storage: file.storage,
          checksums: file.checksums,
          versionId: file.versionId,
          thumbnailRef: file.thumbnailRef,
          encryption: file.encryption,
          threadId: file.threadId,
          targetFolderId: file.parentFolderId,
          metadataMessageId: file.namesMessageId,
          exportToDownloads: exportToDownloads,
          downloadMetadata: const MetadataService()
              .fileMetadataFromFile(file.copyWith(previousVersions: const []))
              .toJson(),
          downloadChunks: chunks,
          pendingChunks: [for (var i = 0; i < chunks.length; i++) i],
          status: PersistentTransferStatus.preparing,
        );
    return save(state);
  }

  Future<PersistentTransferState> save(PersistentTransferState state) async {
    if (_clearedTransferIds.contains(state.transferId)) return state;
    final saved = await _repository.save(state);
    if (!_clearedTransferIds.contains(saved.transferId) &&
        _inScope(saved, _accountScope?.call())) {
      _states[saved.transferId] = saved;
    }
    return saved;
  }

  Future<void> complete(String transferId, {String? metadataMessageId}) async {
    final state = _states[transferId];
    if (state == null) {
      return;
    }
    await _update(
      transferId,
      (current) => current.copyWith(
        status: PersistentTransferStatus.completed,
        progress: 1,
        metadataMessageId: metadataMessageId,
        lastError: null,
      ),
    );
  }

  Future<void> fail(String transferId, Object error) async {
    final state = _states[transferId];
    if (state == null) {
      return;
    }
    await _update(
      transferId,
      (current) => current.copyWith(
        status: PersistentTransferStatus.failed,
        lastError: error.toString(),
        retryCount: current.retryCount + 1,
      ),
    );
  }

  Future<void> cancel(String transferId, {bool cleanTemporary = true}) async {
    final state = _states[transferId];
    if (state == null) {
      return;
    }
    if (cleanTemporary &&
        state.payloadLayoutVersion != 3 &&
        state.tempPath.isNotEmpty) {
      final temp = Directory(state.tempPath);
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    }
    await _update(
      transferId,
      (current) => current.copyWith(status: PersistentTransferStatus.cancelled),
    );
  }

  Future<void> clearCompleted() {
    return _clearWhere(
      (state) => state.status == PersistentTransferStatus.completed,
    );
  }

  Future<void> clearFailed() {
    return _clearWhere(
      (state) => state.status == PersistentTransferStatus.failed,
    );
  }

  Future<void> clearHistory({Set<String> transferIds = const {}}) {
    return _clearWhere(
      (state) => state.isTerminal || transferIds.contains(state.transferId),
    );
  }

  Future<void> _clearWhere(
    bool Function(PersistentTransferState state) test,
  ) async {
    final scope = _accountScope?.call();
    bool clearable(PersistentTransferState state) =>
        _inScope(state, scope) &&
        !state.transferId.startsWith('gallery-') &&
        test(state);
    await _repository.clearWhere(clearable);
    final cleared = _states.values
        .where(clearable)
        .map((state) => state.transferId);
    _clearedTransferIds.addAll(cleared);
    _states.removeWhere((_, state) => clearable(state));
  }

  UploadTransferRecorder uploadRecorder(
    String transferId, {
    void Function(int)? onBytes,
  }) {
    return _UploadRecorder(this, transferId, onBytes);
  }

  DownloadTransferRecorder downloadRecorder(
    String transferId, {
    void Function(int)? onBytes,
  }) {
    return _DownloadRecorder(this, transferId, onBytes);
  }

  PersistentTransferState? stateFor(String transferId) {
    final state = _states[transferId];
    return state != null && _inScope(state, _accountScope?.call())
        ? state
        : null;
  }

  PersistentTransferState? stateForVersion(String versionId) =>
      stateFor(versionId) ??
      _states.values
          .where(
            (state) =>
                state.versionId == versionId &&
                _inScope(state, _accountScope?.call()),
          )
          .firstOrNull;

  Future<void> _update(
    String transferId,
    PersistentTransferState Function(PersistentTransferState state) change, {
    bool requireState = false,
  }) {
    final previous = _updates[transferId] ?? Future<void>.value();
    late final Future<void> task;
    task = previous
        .catchError((_) {})
        .then((_) async {
          final state = _states[transferId];
          if (state != null && !_clearedTransferIds.contains(transferId)) {
            await save(change(state));
          } else if (requireState) {
            throw StateError('The transfer checkpoint is no longer available.');
          }
        })
        .whenComplete(() {
          if (identical(_updates[transferId], task)) {
            _updates.remove(transferId);
          }
        });
    _updates[transferId] = task;
    return task;
  }
}

class _UploadRecorder
    implements
        UploadTransferRecorder,
        VideoPreparationRecorder,
        SharedUploadTransferRecorder,
        ChecksummedUploadTransferRecorder,
        TransferByteProgressRecorder {
  _UploadRecorder(this._manager, this._transferId, this._onBytes);

  final TransferManager _manager;
  final String _transferId;
  final void Function(int)? _onBytes;

  @override
  void transferBytes(int bytes) => _onBytes?.call(bytes);

  @override
  PersistentTransferState? get resumeState => _manager.stateFor(_transferId);

  @override
  Future<void> checksumsPrepared(ContentChecksums checksums) =>
      _manager._update(
        _transferId,
        (state) => state.copyWith(checksums: checksums),
        requireState: true,
      );

  @override
  Future<void> sharedPrepared({
    required String fileId,
    required String versionId,
    required EncryptionMetadata encryption,
  }) => _manager._update(
    _transferId,
    (state) => state.copyWith(
      fileId: fileId,
      versionId: versionId,
      encryption: encryption,
      payloadLayoutVersion: 3,
      sharedAllocationPending: state.storage?.isShared != true,
    ),
    requireState: true,
  );

  @override
  Future<void> storageAssigned({
    required StorageLayout storage,
    required String threadId,
  }) => _manager._update(
    _transferId,
    (state) => state.copyWith(
      storage: storage,
      threadId: threadId,
      sharedAllocationPending: false,
    ),
    requireState: true,
  );

  @override
  Future<void> thumbnailReferenceUploaded(AttachmentReference reference) =>
      _manager._update(
        _transferId,
        (state) => state.copyWith(
          thumbnailRef: reference,
          thumbnailMessageId: reference.messageId,
        ),
        requireState: true,
      );

  @override
  Future<void> payloadPrepared({
    required String fileId,
    required EncryptionMetadata encryption,
    required int payloadLayoutVersion,
    required String checksum,
    String tempPath = '',
  }) => _manager._update(
    _transferId,
    (state) => state.copyWith(
      fileId: fileId,
      encryption: encryption,
      payloadLayoutVersion: payloadLayoutVersion,
      checksum: checksum,
      tempPath: tempPath,
    ),
    requireState: true,
  );

  @override
  Future<void> chunksUploaded(List<TransferChunkState> confirmed) =>
      _manager._update(_transferId, (state) {
        final byIndex = {
          for (final chunk in state.uploadedChunks) chunk.index: chunk,
        };
        for (final chunk in confirmed) {
          byIndex[chunk.index] = chunk;
        }
        final chunks = byIndex.values.toList()
          ..sort((a, b) => a.index.compareTo(b.index));
        final next = state.copyWith(
          uploadedChunks: chunks,
          pendingChunks: [
            for (var i = 0; i < state.totalChunks; i++)
              if (!byIndex.containsKey(i)) i,
          ],
          progress: state.totalChunks == 0
              ? 0
              : (chunks.length / state.totalChunks)
                    .clamp(0, .999999)
                    .toDouble(),
        );
        next.validatePayloadLayout();
        return next;
      }, requireState: true);

  @override
  Future<void> videoPreviewUploaded({
    required List<ChunkReference> chunkRefs,
    required int sizeBytes,
  }) => _manager._update(
    _transferId,
    (state) => state.copyWith(
      videoPreview480pChunkRefs: ChunkReference.validate(chunkRefs),
      videoPreviewSizeBytes: sizeBytes,
    ),
    requireState: true,
  );

  @override
  Future<void> videoPrepared({required bool fastStartApplied}) =>
      _manager._update(
        _transferId,
        (state) => state.copyWith(fastStartApplied: fastStartApplied),
      );

  @override
  Future<void> prepared({
    required String batchId,
    required int totalChunks,
    required int chunkSizeBytes,
    String checksum = '',
  }) {
    return _manager._update(_transferId, (state) {
      return state.copyWith(
        status: PersistentTransferStatus.uploading,
        batchId: batchId,
        totalChunks: totalChunks,
        chunkSizeBytes: chunkSizeBytes,
        checksum: checksum,
        pendingChunks: [
          for (var i = 0; i < totalChunks; i++)
            if (!state.uploadedChunks.any((c) => c.index == i)) i,
        ],
      );
    });
  }

  @override
  Future<void> threadCreated(String threadId) {
    return _manager._update(
      _transferId,
      (state) => state.copyWith(threadId: threadId),
    );
  }

  @override
  Future<void> chunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    String checksum = '',
  }) {
    return _manager._update(_transferId, (state) {
      final chunks = [
        ...state.uploadedChunks.where((chunk) => chunk.index != index),
        TransferChunkState(
          index: index,
          messageId: messageId,
          sizeBytes: sizeBytes,
          checksum: checksum,
        ),
      ]..sort((a, b) => a.index.compareTo(b.index));
      final pending = state.pendingChunks
          .where((item) => item != index)
          .toList();
      final progress = state.totalChunks <= 0
          ? state.progress
          : chunks.length / state.totalChunks;
      return state.copyWith(
        uploadedChunks: chunks,
        pendingChunks: pending,
        progress: progress.clamp(0, 1).toDouble(),
      );
    });
  }

  @override
  Future<void> thumbnailUploaded(String messageId) {
    return _manager._update(
      _transferId,
      (state) => state.copyWith(thumbnailMessageId: messageId),
    );
  }

  @override
  Future<void> videoPreviewChunkUploaded({
    required int index,
    required String messageId,
    required int sizeBytes,
  }) {
    return _manager._update(_transferId, (state) {
      final chunks = [
        ...state.videoPreview480pChunks.where((chunk) => chunk.index != index),
        TransferChunkState(
          index: index,
          messageId: messageId,
          sizeBytes: sizeBytes,
        ),
      ]..sort((a, b) => a.index.compareTo(b.index));
      return state.copyWith(videoPreview480pChunks: chunks);
    });
  }

  @override
  Future<void> metadataUploaded(String messageId) {
    return _manager.complete(_transferId, metadataMessageId: messageId);
  }
}

class _DownloadRecorder
    implements
        DownloadTransferRecorder,
        PayloadDownloadTransferRecorder,
        TransferByteProgressRecorder {
  _DownloadRecorder(this._manager, this._transferId, this._onBytes);

  final TransferManager _manager;
  final String _transferId;
  final void Function(int)? _onBytes;

  @override
  void transferBytes(int bytes) => _onBytes?.call(bytes);

  @override
  PersistentTransferState? get resumeState => _manager.stateFor(_transferId);
  @override
  Future<void> assemblyPrepared(String path) => _manager._update(
    _transferId,
    (state) => state.copyWith(
      tempPath: path,
      downloadChunks: state.tempPath == path
          ? state.downloadChunks
          : [
              for (final c in state.downloadChunks)
                TransferChunkState(
                  index: c.index,
                  messageId: c.messageId,
                  attachmentId: c.attachmentId,
                  sizeBytes: c.sizeBytes,
                ),
            ],
    ),
  );
  @override
  Future<void> payloadChunkDownloaded(TransferChunkState chunk) =>
      _manager._update(_transferId, (state) {
        final chunks = [
          for (final c in state.downloadChunks)
            if (c.index != chunk.index) c,
          chunk,
        ]..sort((a, b) => a.index.compareTo(b.index));
        return state.copyWith(
          downloadChunks: chunks,
          pendingChunks: [
            for (final c in chunks)
              if (!c.downloaded) c.index,
          ],
        );
      });

  @override
  Future<void> prepared({required List<TransferChunkState> chunks}) {
    return _manager._update(_transferId, (state) {
      final prior = {for (final c in state.downloadChunks) c.index: c};
      final merged = [
        for (final c in chunks)
          if (prior[c.index]?.downloaded == true &&
              prior[c.index]?.messageId == c.messageId &&
              prior[c.index]?.attachmentId == c.attachmentId &&
              (c.sizeBytes == 0 || prior[c.index]?.sizeBytes == c.sizeBytes))
            prior[c.index]!
          else
            c,
      ];
      return state.copyWith(
        status: PersistentTransferStatus.downloading,
        downloadChunks: merged,
        pendingChunks: [
          for (final chunk in merged)
            if (!chunk.downloaded) chunk.index,
        ],
      );
    });
  }

  @override
  Future<void> chunkDownloaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    required String tempChunkPath,
  }) {
    return _manager._update(_transferId, (state) {
      final chunks = [
        ...state.downloadChunks.where((chunk) => chunk.index != index),
        TransferChunkState(
          index: index,
          messageId: messageId,
          attachmentId:
              state.downloadChunks
                  .where((chunk) => chunk.index == index)
                  .firstOrNull
                  ?.attachmentId ??
              '',
          sizeBytes: sizeBytes,
          downloaded: true,
          tempChunkPath: tempChunkPath,
        ),
      ]..sort((a, b) => a.index.compareTo(b.index));
      final pending = state.pendingChunks
          .where((item) => item != index)
          .toList();
      final total = chunks.isEmpty
          ? state.downloadChunks.length
          : chunks.length + pending.length;
      final progress = total <= 0 ? state.progress : chunks.length / total;
      return state.copyWith(
        downloadChunks: chunks,
        pendingChunks: pending,
        progress: progress.clamp(0, 1).toDouble(),
      );
    });
  }
}

String transferTargetFolderFromPath(String path) {
  final normalized = PathRules.normalize(path);
  return normalized == '/' ? '' : normalized;
}
