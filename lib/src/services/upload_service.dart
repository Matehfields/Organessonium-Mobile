import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dio/dio.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../l10n/app_locale.dart';
import '../l10n/app_strings.dart';
import '../config/discord_limits.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/persistent_transfer_state.dart';
import '../repositories/file_repository.dart';
import '../repositories/folder_serial_repository.dart';
import '../utils/path_rules.dart';
import 'debug_log_service.dart';
import 'discord_storage_service.dart';
import 'discord_rest_storage_service.dart';
import 'local_cache_manager.dart';
import 'media_preview_generator.dart';
import 'transfer_concurrency_gate.dart';
import 'transfer_recorder.dart';
import 'transfer_manager.dart';
import 'mp4_fast_start.dart';
import 'serial_index_service.dart';
import 'upload_preparation_gate.dart';

class UploadService {
  static const queueWait = Duration(minutes: 2);
  static const _stallLimit = Duration(minutes: 4);
  static const smallBatchLimit = DiscordLimits.attachmentsPerMessage;

  static bool canGroupFileSize(int size) =>
      size > 0 && size <= smallFileBatchMaxBytes;

  static String nameKey(String name) =>
      PathRules.cleanFileName(name).trim().toLowerCase();

  UploadService(
    this._discord,
    this._files,
    this._cache, {
    MediaPreviewGenerator? previews,
    DebugLogService? debugLog,
    this.concurrency,
    this.messages,
    this.generateVideoPreviews480p = true,
    this.transferManager,
    this.folderSerials,
  }) : _previews = previews ?? MediaPreviewGenerator(),
       _debugLog = debugLog ?? DebugLogService.instance;

  static final _videoTranscodeGate = TransferConcurrencyGate(maxConcurrent: 1);

  final DiscordStorageService _discord;
  final FileRepository _files;
  final LocalCacheManager _cache;
  final MediaPreviewGenerator _previews;
  final DebugLogService _debugLog;
  final TransferConcurrencyGate? concurrency;
  final AppLocalizations Function()? messages;
  AppLocalizations get _messages => messages?.call() ?? appMessages('en');
  bool generateVideoPreviews480p;
  final TransferManager? transferManager;
  final FolderSerialRepository? folderSerials;
  late final _serialIndex = folderSerials == null
      ? null
      : SerialIndexService(folderSerials!);
  Future<void> _serialPublications = Future<void>.value();
  final Map<String, List<OrganessoniumFile>> _remoteFolderEntries = {};
  final Set<String> _touchedFolderIds = {};

  Set<String> get touchedFolderIds => Set.unmodifiable(_touchedFolderIds);

  Future<T> withBatch<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
  }) {
    final discord = _discord;
    return discord is DiscordRestStorageService
        ? discord.keepUploadThreadsOpen(action, cancelToken: cancelToken)
        : action();
  }

  Future<void> withSmallFileBatch(
    List<Future<void> Function()> jobs, {
    CancelToken? cancelToken,
  }) {
    final discord = _discord;
    if (discord is! DiscordRestStorageService || jobs.length < 2) {
      return Future.wait(jobs.map((job) => job()));
    }
    return discord.withSmallFileBatch(
      jobs,
      concurrency: concurrency,
      slotWait: queueWait,
      cancelToken: cancelToken,
    );
  }

  Future<UploadTransferRecorder?> backupRecorder({
    required File file,
    required String folderId,
    required String mediaId,
    DateTime? modifiedAt,
    void Function(int)? onBytes,
  }) async {
    final manager = transferManager;
    if (manager == null) return null;
    final id = _backupTransferId(
      manager,
      folderId: folderId,
      mediaId: mediaId,
      fileName: p.basename(file.path),
      sizeBytes: modifiedAt == null ? 0 : await file.length(),
      modifiedAt: modifiedAt,
    );
    if (manager.stateFor(id) == null) {
      await manager.createUpload(
        transferId: id,
        file: file,
        targetFolderId: folderId,
      );
    }
    return manager.uploadRecorder(id, onBytes: onBytes);
  }

  /// Gallery scheduling checks this before grouping fresh originals.
  bool hasBackupCheckpoint({
    required String folderId,
    required String mediaId,
    required String fileName,
    required int sizeBytes,
    required DateTime modifiedAt,
  }) {
    final manager = transferManager;
    if (manager == null) return false;
    final id = _backupTransferId(
      manager,
      folderId: folderId,
      mediaId: mediaId,
      fileName: fileName,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
    );
    return manager.stateFor(id) != null;
  }

  String _backupTransferId(
    TransferManager manager, {
    required String folderId,
    required String mediaId,
    required String fileName,
    required int sizeBytes,
    required DateTime? modifiedAt,
  }) {
    final prefix = '${manager.accountScope}/$folderId/$mediaId';
    String idFor(String identity) =>
        'gallery-${sha256.convert(utf8.encode(identity))}';
    final oldId = idFor(prefix);
    if (modifiedAt == null) return oldId;
    final revision = modifiedAt.toUtc();
    final revisedId = idFor(
      '$prefix/$sizeBytes/${revision.microsecondsSinceEpoch}',
    );
    final old = manager.stateFor(oldId);
    final canResumeOld =
        old != null &&
        old.status != PersistentTransferStatus.completed &&
        old.status != PersistentTransferStatus.cancelled &&
        old.sizeBytes == sizeBytes &&
        old.fileName == fileName &&
        !revision.isAfter(old.createdAt);
    return manager.stateFor(revisedId) != null || !canResumeOld
        ? revisedId
        : oldId;
  }

  List<OrganessoniumFile> cachedFolderEntries(String parentFolderId) {
    return List<OrganessoniumFile>.unmodifiable(
      _remoteFolderEntries[parentFolderId.trim()] ?? const [],
    );
  }

  /// Looks up names from the destination serial and confirmed local records.
  Future<List<OrganessoniumFile>> backupFolderEntries(String folderId) async {
    final files = await _files.list(parentFolderId: folderId);
    final serials = folderSerials;
    var serial = await serials?.loadFolder(folderId);
    if (serial == null && serials != null) {
      final mapping = (await _discord.loadFolderIndex())[folderId];
      if (mapping != null && mapping.serialMessageId.isNotEmpty) {
        final bytes = await _discord.downloadSerial(
          folderId,
          expectedSha256: mapping.serialSha256,
        );
        if (bytes != null) {
          serial = await serials.cacheDownloadedSerial(folderId, bytes);
        }
      }
    }
    final entries = <String, OrganessoniumFile>{
      for (final file in files) file.id: file,
      for (final file in cachedFolderEntries(folderId)) file.id: file,
    };
    if (serial != null) {
      for (final entry in serial.children) {
        if (entry.parentFolderId != folderId) continue;
        final cached = entries[entry.id];
        if (cached == null || cached.namesMessageId != entry.namesMessageId) {
          entries[entry.id] = entry.toFile(
            parentPath: organessoniumSynchronizedRootPath,
          );
        }
      }
    }
    final snapshot = List<OrganessoniumFile>.unmodifiable(entries.values);
    _remoteFolderEntries[folderId] = snapshot;
    return snapshot;
  }

  /// Publishes only the destinations changed by confirmed uploads.
  Future<void> publishConfirmedEntries(
    List<OrganessoniumFile> entries, {
    List<OrganessoniumFile> previousEntries = const [],
  }) {
    if (entries.isEmpty) return Future<void>.value();
    final operation = _serialPublications.then(
      (_) => _publishConfirmedEntries(entries, previousEntries),
    );
    _serialPublications = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _publishConfirmedEntries(
    List<OrganessoniumFile> entries,
    List<OrganessoniumFile> previousEntries,
  ) async {
    final serials = folderSerials;
    final indexService = _serialIndex;
    if (serials == null || indexService == null) return;
    final byFolder = <String, List<OrganessoniumFile>>{};
    for (final entry in entries) {
      (byFolder[entry.parentFolderId] ??= []).add(entry);
    }
    for (final target in byFolder.entries) {
      final folderId = target.key;
      final mapping = (await _discord.loadFolderIndex())[folderId];
      if (mapping == null || mapping.serialMessageId.isEmpty) continue;
      final cached = await serials.loadCachedSerial(folderId);
      if (cached == null || cached.sha256 != mapping.serialSha256) {
        final bytes = await _discord.downloadSerial(
          folderId,
          expectedSha256: mapping.serialSha256,
        );
        if (bytes == null) continue;
        await serials.cacheDownloadedSerial(folderId, bytes);
      }
      final result = await indexService.applyFolderChanges(
        folderId: folderId,
        upserts: target.value,
        previousEntries: previousEntries,
      );
      if (result == null || !result.changed) continue;
      final discord = _discord;
      final updates = {folderId: result.bytes};
      if (discord is DiscordRestStorageService) {
        await discord.synchronizeSerials(updates, verifiedMapping: mapping);
      } else {
        await discord.synchronizeSerials(updates);
      }
    }
  }

  Future<OrganessoniumFile> upload({
    required File file,
    required String logicalPath,
    required String parentFolderId,
    TransferProgress? onProgress,
    TransferRetryWait? onRetryWait,
    UploadTransferRecorder? transferRecorder,
    CancelToken? cancelToken,
    bool cacheSourcePath = true,
    bool slotHeld = false,
    bool publishMetadata = true,
    bool producerRegistered = false,
  }) async {
    final shared = _discord;
    if (!producerRegistered) {
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      // A gallery run shares its pause token across files. A stalled upload
      // can cancel only its own requests and slot wait.
      final token = CancelToken();
      if (cancelToken != null) {
        unawaited(
          cancelToken.whenCancel.then((error) {
            if (!token.isCancelled) token.cancel(error.error);
          }),
        );
      }
      final stall = TimeoutException(_messages.uploadStalled, _stallLimit);
      Timer? timer;
      var lastProgress = -1.0;
      String? lastStage;
      var batchSlotHeld = slotHeld;
      void arm() {
        timer?.cancel();
        timer = Timer(_stallLimit, () => token.cancel(stall));
      }

      Future<OrganessoniumFile> run() => upload(
        file: file,
        logicalPath: logicalPath,
        parentFolderId: parentFolderId,
        onProgress: (progress, stage) {
          if (progress > lastProgress || stage != lastStage) arm();
          lastProgress = progress;
          lastStage = stage;
          onProgress?.call(progress, stage);
        },
        onRetryWait: onRetryWait,
        transferRecorder: transferRecorder,
        cancelToken: token,
        cacheSourcePath: cacheSourcePath,
        slotHeld: batchSlotHeld,
        publishMetadata: publishMetadata,
        producerRegistered: true,
      );
      arm();
      try {
        if (!slotHeld && shared is DiscordRestStorageService) {
          batchSlotHeld = await shared.joinSmallFileBatch(
            file: file,
            recorder: transferRecorder,
            publishMetadata: publishMetadata,
            cancelToken: token,
          );
        }
        return await (shared is SharedStorageTransport
            ? (shared as SharedStorageTransport).withUploadProducer(
                run,
                cancelToken: token,
              )
            : run());
      } on DioException catch (error) {
        if (identical(error.error, stall)) throw stall;
        rethrow;
      } finally {
        timer?.cancel();
      }
    }
    final gate = concurrency;
    if (!slotHeld && gate != null) {
      return gate.run(
        () => upload(
          file: file,
          logicalPath: logicalPath,
          parentFolderId: parentFolderId,
          onProgress: onProgress,
          onRetryWait: onRetryWait,
          transferRecorder: transferRecorder,
          cancelToken: cancelToken,
          cacheSourcePath: cacheSourcePath,
          slotHeld: true,
          publishMetadata: publishMetadata,
          producerRegistered: producerRegistered,
        ),
        cancelToken: cancelToken,
        maxWait: queueWait,
      );
    }
    File? previewFile;
    File? videoPreviewFile;
    PreparedVideoUpload? preparedOriginal;
    PreparedVideoUpload? preparedPreview;
    final fileName = p.basename(file.path);
    final progress = _MonotonicUploadProgress(onProgress);
    final resume = transferRecorder is PayloadUploadTransferRecorder
        ? (transferRecorder as PayloadUploadTransferRecorder).resumeState
        : null;
    await _debugLog.log(
      'upload.service.start',
      fields: {
        'name': fileName,
        'path': file.path,
        'logicalPath': logicalPath,
        'parentFolderId': parentFolderId,
        'sizeBytes': await file.exists() ? await file.length() : -1,
      },
    );
    try {
      Future<File?> prepareThumbnail() => UploadPreparationGate.run(() async {
        _throwIfCancelled(cancelToken);
        try {
          previewFile = await _previews.createThumbnail(file);
        } catch (error, stackTrace) {
          previewFile = null;
          await _debugLog.log(
            'upload.service.thumbnail.error',
            fields: {'name': fileName},
            error: error,
            stackTrace: stackTrace,
          );
        }
        _throwIfCancelled(cancelToken);
        return previewFile;
      }, cancelToken: cancelToken);
      _throwIfCancelled(cancelToken);
      final resumeShared = resume?.payloadLayoutVersion == 3;
      if (resumeShared && resume?.thumbnailMessageId?.isNotEmpty != true) {
        progress.report(0, _messages.generatingThumbnail);
        await prepareThumbnail();
      }
      // New originals keep the selected bytes. Repeat a legacy relocation
      // when its saved chunks were computed from the relocated container.
      final prepareLegacyMp4 =
          p.extension(file.path).toLowerCase() == '.mp4' &&
          (resume?.fastStartApplied == true || resumeShared);
      preparedOriginal = prepareLegacyMp4
          ? await UploadPreparationGate.run(
              () => Mp4FastStart.prepare(file, cancelToken: cancelToken),
              cancelToken: cancelToken,
            )
          : PreparedVideoUpload(file, false);
      if (prepareLegacyMp4 && transferRecorder is VideoPreparationRecorder) {
        await (transferRecorder as VideoPreparationRecorder).videoPrepared(
          fastStartApplied: preparedOriginal!.applied,
        );
      }
      final uploaded = await _discord.uploadFile(
        file: preparedOriginal!.file,
        logicalPath: PathRules.normalize(logicalPath),
        parentFolderId: parentFolderId,
        previewFile: previewFile,
        prepareThumbnail: resumeShared ? null : prepareThumbnail,
        prepareVideoPreview:
            generateVideoPreviews480p &&
                _isVideo(file) &&
                resume?.videoPreview480pChunkRefs == null
            ? (onGenerationProgress) => _videoTranscodeGate.run(() async {
                _throwIfCancelled(cancelToken);
                try {
                  videoPreviewFile = await _previews.createVideoPreview480p(
                    file,
                    onProgress: (value) {
                      if (cancelToken?.isCancelled != true) {
                        onGenerationProgress(value);
                      }
                    },
                  );
                  _throwIfCancelled(cancelToken);
                  final created = videoPreviewFile;
                  final exists = created != null && await created.exists();
                  await _debugLog.log(
                    'upload.service.video_preview.created',
                    fields: {
                      'name': fileName,
                      'hasVideoPreview': exists,
                      'videoPreviewBytes': exists ? await created.length() : 0,
                    },
                  );
                  if (!exists) return null;
                  preparedPreview = await UploadPreparationGate.run(
                    () =>
                        Mp4FastStart.prepare(created, cancelToken: cancelToken),
                    cancelToken: cancelToken,
                  );
                  return preparedPreview!.file;
                } catch (error, stackTrace) {
                  _throwIfCancelled(cancelToken);
                  await _debugLog.log(
                    'upload.service.video_preview.error',
                    fields: {'name': fileName},
                    error: error,
                    stackTrace: stackTrace,
                  );
                  return null;
                }
              }, cancelToken: cancelToken)
            : null,
        transferRecorder: transferRecorder,
        cancelToken: cancelToken,
        publishMetadata: publishMetadata,
        onRetryWait: onRetryWait,
        onProgress: onProgress == null
            ? null
            : (remoteProgress, message) {
                progress.report(
                  remoteProgress,
                  remoteProgress >= 1 ? _messages.finalizingUpload : message,
                );
              },
      );
      var cachedUpload = uploaded.copyWith(
        cacheLocalPath: cacheSourcePath && !preparedOriginal.applied
            ? file.path
            : '',
      );
      final thumbnail = previewFile;
      if (thumbnail != null && await thumbnail.exists()) {
        final thumbnailPath = await _cache.thumbnailPathFor(cachedUpload);
        await File(thumbnailPath).parent.create(recursive: true);
        await thumbnail.copy(thumbnailPath);
        cachedUpload = cachedUpload.copyWith(thumbnailPath: thumbnailPath);
      }
      if (publishMetadata) {
        await _files.upsert(cachedUpload);
        _rememberRemote(cachedUpload);
        if (resume?.transferId.startsWith('gallery-') == true) {
          await transferManager?.complete(
            resume!.transferId,
            metadataMessageId: cachedUpload.namesMessageId,
          );
        }
      }
      await _debugLog.log(
        'upload.service.success',
        fields: {
          'fileId': cachedUpload.id,
          'name': cachedUpload.name,
          'threadId': cachedUpload.threadId,
          'namesMessageId': cachedUpload.namesMessageId,
          'chunkCount': cachedUpload.chunkCount,
          'chunkMessageIds': cachedUpload.chunkMessageIds.length,
          'previewMessageId': cachedUpload.previewMessageId,
          'videoPreviewChunks': cachedUpload.videoPreviewChunkMessageIds.length,
        },
      );
      return cachedUpload;
    } catch (error, stackTrace) {
      if (resume?.transferId.startsWith('gallery-') == true) {
        await transferManager?.fail(resume!.transferId, error);
      }
      await _debugLog.log(
        'upload.service.error',
        fields: {
          'name': fileName,
          'logicalPath': logicalPath,
          'parentFolderId': parentFolderId,
        },
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    } finally {
      await preparedOriginal?.dispose();
      await preparedPreview?.dispose();
      final thumbnail = previewFile;
      if (thumbnail != null && await thumbnail.exists()) {
        try {
          await thumbnail.delete();
        } catch (_) {
          // Temporary previews are also cleaned by the operating system.
        }
      }
      final videoPreview = videoPreviewFile;
      if (videoPreview != null && await videoPreview.exists()) {
        try {
          await videoPreview.delete();
        } catch (_) {
          // Temporary previews are also cleaned by the operating system.
        }
      }
    }
  }

  Future<OrganessoniumFile> ensureFolder({
    required String name,
    String parentPath = '/',
    String parentFolderId = 'root',
    OrganessoniumDeviceType? deviceType,
    bool publishSerial = true,
    List<OrganessoniumFile>? existingEntries,
  }) async {
    final known = existingEntries ?? await backupFolderEntries(parentFolderId);
    final existing = known.where((entry) {
      return entry.isFolder &&
          nameKey(entry.name) == nameKey(name) &&
          entry.parentFolderId == parentFolderId &&
          entry.deviceType == deviceType;
    });
    if (existing.isNotEmpty) {
      return existing.first;
    }
    final folder = OrganessoniumFile.folder(
      name,
      parentPath,
      parentFolderId: parentFolderId,
    ).copyWith(deviceType: deviceType);
    final saved = await _discord.createFolder(
      folder,
      publishSerial: publishSerial,
    );
    await _files.upsert(saved);
    _rememberRemote(saved);
    return saved;
  }

  void _rememberRemote(OrganessoniumFile entry) {
    final parentFolderId = entry.parentFolderId.trim();
    final next =
        List<OrganessoniumFile>.of(
            _remoteFolderEntries[parentFolderId] ?? const [],
          )
          ..removeWhere((candidate) => candidate.id == entry.id)
          ..add(entry);
    _remoteFolderEntries[parentFolderId] = List.unmodifiable(next);
    _touchedFolderIds.add(parentFolderId);
  }

  Future<void> archiveBackupFolders(Set<String> folderIds) =>
      _discord.archiveFolderThreads(folderIds);

  Future<void> cacheExistingBackupFile(OrganessoniumFile file) async {
    if (await _files.byId(file.id) == null) await _files.upsert(file);
  }

  void _throwIfCancelled(CancelToken? cancelToken) {
    if (cancelToken != null && cancelToken.isCancelled) {
      throw cancelToken.cancelError!;
    }
  }

  bool _isVideo(File file) {
    final extension = p
        .extension(file.path)
        .replaceFirst('.', '')
        .toLowerCase();
    final mime = lookupMimeType(file.path)?.toLowerCase() ?? '';
    return mime.startsWith('video/') || _videoExtensions.contains(extension);
  }
}

class _MonotonicUploadProgress {
  _MonotonicUploadProgress(this._onProgress);

  final TransferProgress? _onProgress;
  double _lastProgress = -1;
  String _lastMessage = '';

  void report(double value, String message) {
    var next = value.clamp(0, 1).toDouble();
    if (next >= 1) {
      next = 0.999999;
    }
    if (next < _lastProgress) {
      next = _lastProgress;
    }
    if (next == _lastProgress && message == _lastMessage) {
      return;
    }
    _lastProgress = next;
    _lastMessage = message;
    _onProgress?.call(next, message);
  }
}

const _videoExtensions = {'mp4', 'm4v', 'mov', 'webm', 'mkv', 'avi', '3gp'};
