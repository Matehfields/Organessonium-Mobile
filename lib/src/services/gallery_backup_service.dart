import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../l10n/app_locale.dart';
import '../l10n/app_strings.dart';
import '../models/backup_queue_item.dart';
import '../models/gallery_backup_settings.dart';
import '../repositories/backup_queue_repository.dart';
import 'backup_queue_service.dart';
import 'media_scanner_service.dart';
import 'media_store_service.dart';

class GalleryBackupRunResult {
  const GalleryBackupRunResult({
    required this.settings,
    required this.process,
    required this.discovered,
  });

  final GalleryBackupSettings settings;
  final BackupProcessResult process;
  final int discovered;
}

class GalleryBackupService {
  GalleryBackupService({
    required this._scanner,
    required this._queueService,
    required this._queueRepository,
    required this._mediaStore,
    this.messages,
  });

  final MediaScannerService _scanner;
  final BackupQueueService _queueService;
  final BackupQueueRepository _queueRepository;
  final MediaStoreService _mediaStore;
  final AppLocalizations Function()? messages;
  AppLocalizations get _messages => messages?.call() ?? appMessages('en');
  Timer? _changeDebounce;
  Future<void> Function()? _onMediaChanged;

  Future<GalleryBackupRunResult> run(
    GalleryBackupSettings settings, {
    bool background = false,
    BackupProgress? onProgress,
    BackupItemProgress? onItemProgress,
    Future<void> Function()? onQueueChanged,
    CancelToken? cancelToken,
    Future<bool> Function()? mayRun,
  }) async {
    if (!settings.enabled || settings.paused || !settings.hasMediaTypes) {
      return GalleryBackupRunResult(
        settings: settings,
        process: const BackupProcessResult(state: BackupRunState.paused),
        discovered: 0,
      );
    }
    final blocked = await _queueService.blockedState(settings);
    if (blocked != null) {
      await _queueService.clearProgressNotification();
      onProgress?.call(blocked, 0, _queueService.messageForState(blocked));
      return GalleryBackupRunResult(
        settings: settings,
        process: BackupProcessResult(state: blocked),
        discovered: 0,
      );
    }
    onProgress?.call(BackupRunState.scanning, 0, _messages.backupScanStage);
    final discovered = await _scanner.scan(
      settings,
      cancelToken: cancelToken,
      mayRun: mayRun,
      onProgress: (scanned, found) {
        onProgress?.call(
          BackupRunState.scanning,
          0,
          _messages.backupScanCount(scanned, found),
        );
      },
    );
    if (cancelToken?.isCancelled == true ||
        (mayRun != null && !await mayRun())) {
      return GalleryBackupRunResult(
        settings: settings,
        process: const BackupProcessResult(state: BackupRunState.paused),
        discovered: discovered,
      );
    }
    await onQueueChanged?.call();
    final process = await _queueService.process(
      settings,
      background: background,
      onProgress: onProgress,
      onItemProgress: onItemProgress,
      onQueueChanged: onQueueChanged,
      cancelToken: cancelToken,
      mayRun: mayRun,
    );
    return GalleryBackupRunResult(
      settings: settings.copyWith(lastScanAt: DateTime.now()),
      process: process,
      discovered: discovered,
    );
  }

  Future<BackupQueueSummary> summary() => _queueRepository.summary();

  void setMaxConcurrentUploads(int value) {
    _queueService.setMaxConcurrentUploads(value);
  }

  Future<List<GalleryAlbum>> listAlbums(GalleryBackupSettings settings) {
    return _mediaStore.listAlbums(
      photos: settings.backupPhotos,
      videos: settings.backupVideos,
    );
  }

  Future<void> clearFailed() => _queueRepository.clearFailed();

  Future<void> setPaused(bool paused) => _queueRepository.pausePending(paused);

  Future<void> startWatching(Future<void> Function() onMediaChanged) async {
    _onMediaChanged = onMediaChanged;
    PhotoManager.addChangeCallback(_handleGalleryChanged);
    await PhotoManager.startChangeNotify();
  }

  Future<void> stopWatching() async {
    _changeDebounce?.cancel();
    _onMediaChanged = null;
    PhotoManager.removeChangeCallback(_handleGalleryChanged);
    await PhotoManager.stopChangeNotify();
  }

  void _handleGalleryChanged(MethodCall _) {
    _changeDebounce?.cancel();
    _changeDebounce = Timer(const Duration(seconds: 3), () {
      final callback = _onMediaChanged;
      if (callback != null) {
        unawaited(callback());
      }
    });
  }
}
