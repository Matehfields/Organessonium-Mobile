import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../l10n/app_locale.dart';
import '../l10n/app_strings.dart';
import '../l10n/localized_error.dart';
import '../models/backup_queue_item.dart';
import '../models/device_identity.dart';
import '../models/gallery_backup_settings.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../repositories/backup_queue_repository.dart';
import '../utils/path_rules.dart';
import 'media_store_service.dart';
import 'notification_progress_service.dart';
import 'upload_service.dart';

enum BackupRunState {
  idle,
  scanning,
  uploading,
  waitingForNetwork,
  waitingForWifi,
  waitingForCharger,
  paused,
  error,
}

class BackupProcessResult {
  const BackupProcessResult({
    required this.state,
    this.uploaded = 0,
    this.failed = 0,
    this.folderIds = const {},
  });

  final BackupRunState state;
  final int uploaded;
  final int failed;
  final Set<String> folderIds;
}

typedef BackupProgress =
    void Function(BackupRunState state, double progress, String message);
typedef BackupItemProgress =
    void Function(BackupQueueItem item, int position, int total);

class BackupQueueService {
  BackupQueueService({
    required this._queue,
    required this._mediaStore,
    required this._uploads,
    required this._notifications,
    required this.deviceIdentity,
    this.maxConcurrentUploads = 1,
    this.messages,
  });

  static const notificationId = 7401;

  final BackupQueueRepository _queue;
  final MediaStoreService _mediaStore;
  final UploadService _uploads;
  final NotificationProgressService _notifications;
  final DeviceIdentity deviceIdentity;
  int maxConcurrentUploads;
  final AppLocalizations Function()? messages;
  AppLocalizations get _messages => messages?.call() ?? appMessages('en');

  void setMaxConcurrentUploads(int value) {
    maxConcurrentUploads = value < 1 ? 1 : value;
  }

  Future<void> clearProgressNotification() =>
      _notifications.cancel(notificationId);

  Future<BackupProcessResult> process(
    GalleryBackupSettings settings, {
    bool background = false,
    BackupProgress? onProgress,
    BackupItemProgress? onItemProgress,
    Future<void> Function()? onQueueChanged,
    CancelToken? cancelToken,
    Future<bool> Function()? mayRun,
  }) async {
    final blocked = await blockedState(settings);
    if (blocked != null) {
      await _notifications.cancel(notificationId);
      onProgress?.call(blocked, 0, messageForState(blocked));
      return BackupProcessResult(state: blocked);
    }

    Future<bool> stopped() async =>
        cancelToken?.isCancelled == true || (mayRun != null && !await mayRun());
    Future<void> ensureRunning() async {
      if (await stopped()) throw const _BackupStopped();
    }

    await ensureRunning();

    await _queue.resetInterrupted();
    final processable = await _queue.eligible(
      settings,
      limit: background ? max(3, maxConcurrentUploads) : null,
    );
    if (processable.isEmpty) {
      await _notifications.cancel(notificationId);
      return const BackupProcessResult(state: BackupRunState.idle);
    }

    const root = organessoniumSynchronizedRootFolderId;
    final confirmedEntries = <OrganessoniumFile>[];
    final namesInFlight = <String, Future<void>>{};

    OrganessoniumFile? matchingDeviceFolder(List<OrganessoniumFile> entries) =>
        entries
            .where(
              (entry) =>
                  entry.isFolder &&
                  entry.parentFolderId ==
                      organessoniumSynchronizedRootFolderId &&
                  entry.deviceType == deviceIdentity.type &&
                  entry.name.trim().toLowerCase() ==
                      deviceIdentity.name.trim().toLowerCase(),
            )
            .firstOrNull;

    Future<OrganessoniumFile> synchronizedDeviceFolder() async {
      final entries = await _uploads.backupFolderEntries(root);
      final found = matchingDeviceFolder(entries);
      if (found != null) return found;
      await ensureRunning();
      final created = await _uploads.ensureFolder(
        name: deviceIdentity.name,
        parentPath: organessoniumSynchronizedRootPath,
        parentFolderId: root,
        deviceType: deviceIdentity.type,
        existingEntries: entries,
      );
      confirmedEntries.add(created);
      return created;
    }

    // Resolve shared prerequisites once, before claiming items. A failed
    // serial or folder lookup must not use every file's retry allowance.
    final synchronizedFolder = await synchronizedDeviceFolder();
    await ensureRunning();
    final existingByName = <String, OrganessoniumFile>{};
    for (final entry in await _uploads.backupFolderEntries(
      synchronizedFolder.id,
    )) {
      if (entry.isFile &&
          entry.parentFolderId == synchronizedFolder.id &&
          entry.namesMessageId.isNotEmpty) {
        existingByName.putIfAbsent(
          UploadService.nameKey(entry.name),
          () => entry,
        );
      }
    }
    await ensureRunning();

    var uploadedCount = 0;
    var failedCount = 0;
    var completedCount = 0;
    var nextIndex = 0;
    var interrupted = false;
    var networkInterrupted = false;
    final activeProgress = <int, double>{};

    double overallProgress() {
      final partial = activeProgress.values.fold<double>(
        0,
        (total, progress) => total + progress,
      );
      return ((completedCount + partial) / processable.length).clamp(0.0, 1.0);
    }

    Future<void> processItem(int index) async {
      if (await stopped()) {
        interrupted = true;
        return;
      }
      final original = processable[index];
      final owner = const Uuid().v4();
      if (!await _queue.claim(original, owner)) {
        completedCount++;
        return;
      }
      var current = original.copyWith(
        status: BackupQueueStatus.uploading,
        progress: 0,
        lastError: '',
      );
      activeProgress[index] = 0;
      final label = _messages.backupSendingPosition(
        index + 1,
        processable.length,
      );
      final itemLabel = '$label - ${current.fileName}';
      String? nameKey;
      Future<void>? previousUpload;
      Completer<void>? nameDone;

      try {
        onItemProgress?.call(current, index + 1, processable.length);
        onProgress?.call(
          BackupRunState.uploading,
          overallProgress(),
          itemLabel,
        );
        await ensureRunning();
        final asset = await _mediaStore
            .resolveAsset(current.mediaId)
            .timeout(UploadService.queueWait);
        if (asset == null) throw StateError(_messages.galleryItemUnavailable);
        if (MediaStoreService.isOrganessoniumDownload(
          asset.relativePath ?? '',
        )) {
          current = current.copyWith(status: BackupQueueStatus.skipped);
          return;
        }
        final sourceFile = await _mediaStore
            .resolveFile(current.mediaId, asset: asset)
            .timeout(UploadService.queueWait);
        await ensureRunning();
        if (sourceFile == null || !await sourceFile.exists()) {
          throw StateError(_messages.galleryItemUnavailable);
        }
        if (MediaStoreService.isOrganessoniumDownload(sourceFile.path)) {
          current = current.copyWith(status: BackupQueueStatus.skipped);
          return;
        }
        current = current.copyWith(
          localPath: sourceFile.path,
          sizeBytes: await sourceFile.length(),
        );
        nameKey = UploadService.nameKey(p.basename(sourceFile.path));
        previousUpload = namesInFlight[nameKey];
        nameDone = Completer<void>();
        namesInFlight[nameKey] = nameDone.future;
        if (previousUpload != null) {
          await Future.any<void>([
            previousUpload,
            if (cancelToken != null)
              cancelToken.whenCancel.then<void>((error) => throw error),
          ]).timeout(UploadService.queueWait);
        }
        await ensureRunning();
        final duplicate = existingByName[nameKey];
        if (duplicate != null) {
          await _uploads.cacheExistingBackupFile(duplicate);
          current = current.copyWith(
            status: BackupQueueStatus.uploaded,
            progress: 1,
            uploadedFileId: duplicate.id,
            threadId: duplicate.threadId,
            messageId: duplicate.namesMessageId,
            thumbnailPath: duplicate.thumbnailPath,
            lastError: '',
          );
          activeProgress[index] = 1;
          onProgress?.call(
            BackupRunState.uploading,
            overallProgress(),
            _messages.backupAlreadyOnServer(current.fileName),
          );
          return;
        }

        await ensureRunning();
        final uploaded = await _uploads.upload(
          file: sourceFile,
          transferRecorder: await _uploads.backupRecorder(
            file: sourceFile,
            folderId: synchronizedFolder.id,
            mediaId: current.mediaId,
            modifiedAt: current.modifiedAt,
            onBytes: (bytes) {
              if (cancelToken?.isCancelled == true) return;
              current = current.copyWith(transferredBytes: bytes);
              onItemProgress?.call(current, index + 1, processable.length);
            },
          ),
          cancelToken: cancelToken,
          logicalPath: PathRules.childPath(
            parentPath: organessoniumSynchronizedRootPath,
            childName: synchronizedFolder.name,
          ),
          parentFolderId: synchronizedFolder.id,
          onRetryWait: (retryAt) {
            if (cancelToken?.isCancelled == true) return;
            current = current.copyWith(
              retryAt: retryAt,
              clearRetry: retryAt == null,
            );
            onItemProgress?.call(current, index + 1, processable.length);
          },
          onProgress: (progress, message) {
            if (cancelToken?.isCancelled == true) return;
            activeProgress[index] = progress.clamp(0.0, 1.0);
            current = current.copyWith(
              progress: progress,
              stageMessage: message,
            );
            onItemProgress?.call(current, index + 1, processable.length);
            final stage = message.trim();
            final overall = overallProgress();
            onProgress?.call(
              BackupRunState.uploading,
              overall,
              stage.isEmpty ? itemLabel : '$itemLabel - $stage',
            );
            if (settings.progressNotifications) {
              _notifications.showProgress(
                id: notificationId,
                title: label,
                body: current.fileName,
                progress: overall,
              );
            }
          },
        );
        current = current.copyWith(
          status: BackupQueueStatus.uploaded,
          progress: 1,
          uploadedFileId: uploaded.id,
          threadId: uploaded.threadId,
          messageId: uploaded.namesMessageId,
          thumbnailPath: uploaded.thumbnailPath,
          lastError: '',
        );
        activeProgress[index] = 1;
        uploadedCount++;
        existingByName[nameKey] = uploaded;
        confirmedEntries.add(uploaded);
      } catch (error) {
        final canceled = await stopped();
        final unavailable =
            error is! _BackupStopped && !canceled && !await _networkAvailable();
        if (error is _BackupStopped || canceled || unavailable) {
          interrupted = true;
          networkInterrupted = networkInterrupted || unavailable;
          current = current.copyWith(
            status: BackupQueueStatus.queued,
            progress: 0,
            lastError: '',
          );
        } else {
          current = current.copyWith(
            status: BackupQueueStatus.failed,
            retryCount: current.retryCount + 1,
            lastError: localizedError(error, _messages),
          );
          failedCount++;
        }
      } finally {
        if (nameDone != null) {
          final completion = nameDone.future;
          nameDone.complete(previousUpload);
          unawaited(
            completion.then((_) {
              if (identical(namesInFlight[nameKey], completion)) {
                namesInFlight.remove(nameKey);
              }
            }),
          );
        }
        current = current.copyWith(clearRetry: true);
        var applyOutcome = false;
        var saved = false;
        try {
          applyOutcome = mayRun == null || await mayRun();
        } finally {
          saved = await _queue.finish(
            applyOutcome ? current : original.copyWith(progress: 0),
            owner,
          );
        }
        if (applyOutcome && saved) {
          onItemProgress?.call(current, index + 1, processable.length);
          await onQueueChanged?.call();
        }
        activeProgress.remove(index);
        completedCount++;
        if (!interrupted) {
          onProgress?.call(
            BackupRunState.uploading,
            overallProgress(),
            itemLabel,
          );
        }
        await Future<void>.delayed(Duration.zero);
      }
    }

    bool canGroup(int index) {
      final item = processable[index];
      final small =
          UploadService.canGroupFileSize(item.sizeBytes) ||
          (item.sizeBytes == 0 && item.mediaType == 'image');
      return small &&
          !_uploads.hasBackupCheckpoint(
            folderId: synchronizedFolder.id,
            mediaId: item.mediaId,
            fileName: item.fileName,
            sizeBytes: item.sizeBytes,
            modifiedAt: item.modifiedAt,
          );
    }

    Future<void> worker() async {
      while (true) {
        if (interrupted || await stopped()) {
          interrupted = true;
          return;
        }
        final index = nextIndex;
        nextIndex++;
        if (index >= processable.length) {
          return;
        }
        final indexes = [index];
        if (canGroup(index)) {
          final names = {UploadService.nameKey(processable[index].fileName)};
          while (indexes.length < UploadService.smallBatchLimit &&
              nextIndex < processable.length &&
              canGroup(nextIndex) &&
              names.add(
                UploadService.nameKey(processable[nextIndex].fileName),
              )) {
            indexes.add(nextIndex++);
          }
        }
        if (indexes.length == 1) {
          await processItem(index);
        } else {
          await _uploads.withSmallFileBatch([
            for (final item in indexes) () => processItem(item),
          ], cancelToken: cancelToken);
        }
      }
    }

    final workerCount = maxConcurrentUploads
        .clamp(1, processable.length)
        .toInt();
    await _uploads.withBatch(() async {
      await Future.wait(
        List<Future<void>>.generate(workerCount, (_) => worker()),
      );
      if (!await stopped()) {
        await _uploads.publishConfirmedEntries(confirmedEntries);
      }
    }, cancelToken: cancelToken);

    if (interrupted || await stopped()) {
      await _notifications.cancel(notificationId);
      return BackupProcessResult(
        state: networkInterrupted
            ? BackupRunState.waitingForNetwork
            : BackupRunState.paused,
        uploaded: uploadedCount,
        failed: failedCount,
      );
    }

    if (settings.progressNotifications) {
      await _notifications.showProgress(
        id: notificationId,
        title: failedCount == 0
            ? _messages.backupCompleteNotification
            : _messages.backupNotificationTitle,
        body: failedCount == 0
            ? _messages.backupUploadedCount(uploadedCount)
            : _messages.backupUploadFailures(uploadedCount, failedCount),
        progress: 1,
        ongoing: false,
      );
    } else {
      await _notifications.cancel(notificationId);
    }
    return BackupProcessResult(
      state: failedCount == 0 ? BackupRunState.idle : BackupRunState.error,
      uploaded: uploadedCount,
      failed: failedCount,
      folderIds: {for (final entry in confirmedEntries) entry.parentFolderId},
    );
  }

  Future<BackupRunState?> blockedState(GalleryBackupSettings settings) async {
    if (!settings.enabled || settings.paused) {
      return BackupRunState.paused;
    }
    final connectivity = await Connectivity().checkConnectivity();
    if (!connectivity.any((value) => value != ConnectivityResult.none)) {
      return BackupRunState.waitingForNetwork;
    }
    if (!await _networkAvailable()) {
      return BackupRunState.waitingForNetwork;
    }
    if (settings.wifiOnly && !connectivity.contains(ConnectivityResult.wifi)) {
      return BackupRunState.waitingForWifi;
    }
    if (settings.chargingOnly) {
      final battery = await Battery().batteryState;
      if (battery != BatteryState.charging && battery != BatteryState.full) {
        return BackupRunState.waitingForCharger;
      }
    }
    return null;
  }

  String messageForState(BackupRunState state) {
    return switch (state) {
      BackupRunState.waitingForNetwork => _messages.waitingNetwork,
      BackupRunState.waitingForWifi => _messages.waitingWifi,
      BackupRunState.waitingForCharger => _messages.waitingCharger,
      BackupRunState.paused => _messages.backupPausedStage,
      _ => '',
    };
  }

  Future<bool> _networkAvailable() async {
    try {
      final addresses = await InternetAddress.lookup(
        'discord.com',
      ).timeout(const Duration(seconds: 3));
      return addresses.isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}

class _BackupStopped {
  const _BackupStopped();
}
