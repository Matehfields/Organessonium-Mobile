import 'package:dio/dio.dart';

import '../models/organessonium_file.dart';
import '../repositories/file_repository.dart';
import 'crypto/encryption_exceptions.dart';
import 'debug_log_service.dart';
import 'discord_storage_service.dart';
import 'local_cache_manager.dart';
import 'transfer_concurrency_gate.dart';
import 'transfer_recorder.dart';

class DownloadService {
  DownloadService(
    this._discord,
    this._files,
    this._cache, {
    DebugLogService? debugLog,
    this.concurrency,
    this.isCurrent,
  }) : _debugLog = debugLog ?? DebugLogService.instance;

  final DiscordStorageService _discord;
  final FileRepository _files;
  final LocalCacheManager _cache;
  final DebugLogService _debugLog;
  final TransferConcurrencyGate? concurrency;
  final bool Function()? isCurrent;

  Future<OrganessoniumFile> download({
    required OrganessoniumFile file,
    TransferProgress? onProgress,
    DownloadTransferRecorder? transferRecorder,
    CancelToken? cancelToken,
    bool retainAuthenticatedMismatch = false,
    bool slotHeld = false,
    bool forImagePreview = false,
  }) async {
    final gate = concurrency;
    if (!slotHeld && gate != null) {
      return gate.run(
        () => download(
          file: file,
          onProgress: onProgress,
          transferRecorder: transferRecorder,
          cancelToken: cancelToken,
          retainAuthenticatedMismatch: retainAuthenticatedMismatch,
          slotHeld: true,
          forImagePreview: forImagePreview,
        ),
        cancelToken: cancelToken,
      );
    }
    final targetDirectory = await _cache.filesDirectory;
    await _debugLog.log(
      'download.service.start',
      fields: {
        'fileId': file.id,
        'name': file.name,
        'threadId': file.threadId,
        'chunkCount': file.chunkCount,
        'chunkMessageIds': file.chunkMessageIds.length,
        'targetDirectory': targetDirectory.path,
      },
    );
    try {
      final path = await _discord.downloadFile(
        file: file,
        targetDirectory: targetDirectory,
        onProgress: onProgress,
        transferRecorder: transferRecorder,
        cancelToken: cancelToken,
        forImagePreview: forImagePreview,
      );
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      if (isCurrent?.call() == false) {
        throw StateError('Download session changed.');
      }
      await _cache.recordVerifiedFile(file, path, verifiedByTransport: true);
      if (isCurrent?.call() == false) {
        throw StateError('Download session changed.');
      }
      final updated = file.copyWith(
        cacheLocalPath: path,
        status: OrganessoniumFileStatus.available,
      );
      if (!file.isHistoricalVersion) {
        await _files.upsert(updated);
      }
      await _debugLog.log(
        'download.service.success',
        fields: {'fileId': file.id, 'name': file.name, 'path': path},
      );
      return updated;
    } catch (error, stackTrace) {
      if (error is AuthenticatedContentSizeMismatchException &&
          !retainAuthenticatedMismatch) {
        try {
          await _cache.deleteManagedCacheFile(error.recoveredPath);
        } catch (_) {
          // Preserve the original authenticated-size error.
        }
      }
      await _debugLog.log(
        'download.service.error',
        fields: {
          'fileId': file.id,
          'name': file.name,
          'threadId': file.threadId,
          'chunkCount': file.chunkCount,
          'chunkMessageIds': file.chunkMessageIds.length,
        },
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
