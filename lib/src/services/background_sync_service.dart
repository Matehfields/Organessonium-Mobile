import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:workmanager/workmanager.dart';

import '../config/phone_verification.dart';
import '../l10n/app_locale.dart';
import '../l10n/app_strings.dart';
import '../models/gallery_backup_settings.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../repositories/backup_queue_repository.dart';
import '../repositories/file_repository.dart';
import '../repositories/folder_serial_repository.dart';
import '../repositories/settings_repository.dart';
import '../repositories/transfer_state_repository.dart';
import '../storage/local_database.dart';
import '../storage/secure_token_store.dart';
import '../storage/secure_encryption_key_store.dart';
import 'app_error_capture.dart';
import 'backup_queue_service.dart';
import 'debug_log_service.dart';
import 'discord_rest_storage_service.dart';
import 'crypto/metadata_key_provider.dart';
import 'device_identity_service.dart';
import 'gallery_backup_service.dart';
import 'local_cache_manager.dart';
import 'media_scanner_service.dart';
import 'media_store_service.dart';
import 'notification_progress_service.dart';
import 'serial_index_service.dart';
import 'upload_service.dart';
import 'transfer_concurrency_gate.dart';
import 'transfer_manager.dart';
import 'performance_manager.dart';

const galleryBackupWorkerName = 'organessonium.galleryBackup';
const _galleryBackupUniqueName = 'organessonium-gallery-backup-periodic';
const _galleryBackupNowUniqueName = 'organessonium-gallery-backup-now';

@pragma('vm:entry-point')
void galleryBackupCallbackDispatcher() {
  runWithAppErrorCapture(() {
    Workmanager().executeTask((taskName, inputData) async {
      if (taskName != galleryBackupWorkerName) return true;
      final log = DebugLogService.instance;
      try {
        await PhotoManager.setIgnorePermissionCheck(true);
        return await runGalleryBackupWorker();
      } catch (error, stack) {
        await log.log('backup.worker', error: error, stackTrace: stack);
        return false;
      } finally {
        await log.flush();
      }
    });
  }, worker: true);
}

Future<bool> runGalleryBackupWorker() async {
  if (readOnlyPhoneVerification) return true;
  final database = LocalDatabase();
  final settingsRepository = SettingsRepository(database, SecureTokenStore());
  final settings = await settingsRepository.load();
  final backup = settings.galleryBackup;
  if (!settings.isConfigured ||
      !backup.enabled ||
      backup.paused ||
      !backup.backgroundSync ||
      !backup.hasMediaTypes) {
    return true;
  }

  final files = FileRepository(database);
  final queue = BackupQueueRepository(database);
  final deviceIdentity = await DeviceIdentityService(
    database,
  ).loadPersistedOrFallback();
  final mediaStore = MediaStoreService();
  final keys = SecureEncryptionKeyStore();
  Future<String> activeKey() async => settings.fileEncryptionMode == 'custom'
      ? await keys.readActiveKeyId() ?? ''
      : '';
  final scope = settings.transferScopeFor(await activeKey());
  final transfers = TransferManager(
    TransferStateRepository(),
    accountScope: () => scope,
  );
  await transfers.loadAll();
  final discord = DiscordRestStorageService(settings);
  final serialRepository = FolderSerialRepository(
    metadataCodec: createMetadataCodec(
      writeKeyMode: () => settings.fileEncryptionMode,
    ),
  );
  final uploadConcurrency = TransferConcurrencyGate(maxConcurrent: 1);
  AppLocalizations messages() => appMessages(settings.language);
  final uploads = UploadService(
    discord,
    files,
    LocalCacheManager(accountScope: () => scope),
    messages: messages,
    concurrency: uploadConcurrency,
    transferManager: transfers,
    generateVideoPreviews480p: settings.generateVideoPreviews480p,
    folderSerials: serialRepository,
  );
  final budget = ResourceBudgetController()
    ..setForeground(false)
    ..configure(
      mode: performanceModeFromStorage(settings.performanceMode),
      settings: settings,
    );
  final profile = budget.profile;
  uploadConcurrency.setMaxConcurrent(profile.maxConcurrentUploads);
  discord.setResourceBudget(profile);
  budget.dispose();
  final service = GalleryBackupService(
    scanner: MediaScannerService(mediaStore, queue),
    queueService: BackupQueueService(
      queue: queue,
      mediaStore: mediaStore,
      uploads: uploads,
      notifications: NotificationProgressService(messages: messages),
      maxConcurrentUploads: profile.maxConcurrentUploads,
      deviceIdentity: deviceIdentity,
      messages: messages,
    ),
    queueRepository: queue,
    mediaStore: mediaStore,
    messages: messages,
  );
  Future<bool> stillConfigured() async {
    final current = await settingsRepository.load();
    uploads.generateVideoPreviews480p = current.generateVideoPreviews480p;
    return current.isConfigured &&
        current.transferScopeFor(await activeKey()) == scope &&
        current.galleryBackup.enabled &&
        !current.galleryBackup.paused &&
        current.galleryBackup.backgroundSync;
  }

  final cancelToken = CancelToken();
  var checking = false;
  final cancellationCheck = Timer.periodic(const Duration(seconds: 1), (
    _,
  ) async {
    if (checking || cancelToken.isCancelled) return;
    checking = true;
    try {
      if (!await stillConfigured()) cancelToken.cancel();
    } finally {
      checking = false;
    }
  });
  late final GalleryBackupRunResult result;
  try {
    result = await service.run(
      backup,
      background: true,
      mayRun: stillConfigured,
      cancelToken: cancelToken,
    );
  } finally {
    cancellationCheck.cancel();
  }
  if (!await stillConfigured()) return true;
  if (result.settings.lastScanAt case final scan?) {
    await database.savePreferences({
      'galleryBackupLastScanAt': scan.toIso8601String(),
    });
  }
  final summary = await queue.summary();
  if ((result.process.state == BackupRunState.idle ||
          result.process.state == BackupRunState.error) &&
      result.process.folderIds.isNotEmpty) {
    final serialIndex = SerialIndexService(serialRepository);
    final remoteCatalog = await discord.loadSerialCatalog();
    final folderMetadata = <String, OrganessoniumFile>{
      for (final entry in uploads.cachedFolderEntries(
        organessoniumSynchronizedRootFolderId,
      ))
        if (entry.isFolder) entry.id: entry,
    };
    final updates = <String, Uint8List>{};
    for (final folderId in result.process.folderIds) {
      if (!await stillConfigured()) return true;
      final entries = await discord.loadFolderEntries(
        folderId: folderId,
        requireCompleteRead: true,
      );
      final metadata = folderMetadata[folderId];
      final parentFolderId = folderId == organessoniumSynchronizedRootFolderId
          ? organessoniumRootFolderId
          : metadata?.parentFolderId ?? organessoniumSynchronizedRootFolderId;
      final folderName = folderId == organessoniumSynchronizedRootFolderId
          ? 'synchronized'
          : metadata?.name ?? folderId;
      final result = await serialIndex.reconcileFolder(
        folderId: folderId,
        parentFolderId: parentFolderId,
        folderName: folderName,
        children: entries,
      );
      if (result.changed ||
          remoteCatalog[folderId]?.sha256.toLowerCase() !=
              result.sha256.toLowerCase()) {
        updates[folderId] = result.bytes;
      }
    }
    if (updates.isNotEmpty) {
      if (!await stillConfigured()) return true;
      await discord.synchronizeSerials(updates);
    }
    if (summary.pending == 0 && await stillConfigured()) {
      await uploads.archiveBackupFolders(result.process.folderIds);
    }
  }
  return result.process.failed == 0;
}

class BackgroundSyncService {
  static const _channel = MethodChannel('organessonium/background');
  static Future<void>? _initialization;
  static bool _available = false;

  Future<void> initialize() {
    if (!Platform.isAndroid) {
      return Future<void>.value();
    }
    return _initialization ??= _initializeSafely();
  }

  Future<void> _initializeSafely() async {
    try {
      await Workmanager().initialize(galleryBackupCallbackDispatcher);
      _available = true;
    } catch (_) {
      _available = false;
    }
  }

  Future<void> configure(GalleryBackupSettings settings) async {
    if (readOnlyPhoneVerification) return;
    if (!Platform.isAndroid) {
      return;
    }
    await initialize();
    try {
      await _channel.invokeMethod<void>(
        'setStartOnBoot',
        settings.enabled && settings.backgroundSync && settings.startOnBoot,
      );
      if (!_available) {
        return;
      }
      if (!settings.enabled || !settings.backgroundSync || settings.paused) {
        await Workmanager().cancelByUniqueName(_galleryBackupUniqueName);
        await Workmanager().cancelByUniqueName(_galleryBackupNowUniqueName);
        return;
      }
      await Workmanager().registerPeriodicTask(
        _galleryBackupUniqueName,
        galleryBackupWorkerName,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        constraints: Constraints(
          networkType: settings.wifiOnly
              ? NetworkType.unmetered
              : NetworkType.connected,
          requiresCharging: settings.chargingOnly,
          requiresBatteryNotLow: true,
          requiresStorageNotLow: true,
        ),
      );
    } catch (_) {
      _available = false;
    }
  }

  Future<void> runSoon(GalleryBackupSettings settings) async {
    if (!Platform.isAndroid || !settings.backgroundSync) {
      return;
    }
    await initialize();
    if (!_available) return;
    try {
      await Workmanager().registerOneOffTask(
        _galleryBackupNowUniqueName,
        galleryBackupWorkerName,
        existingWorkPolicy: ExistingWorkPolicy.replace,
        constraints: Constraints(
          networkType: settings.wifiOnly
              ? NetworkType.unmetered
              : NetworkType.connected,
          requiresCharging: settings.chargingOnly,
          requiresBatteryNotLow: true,
          requiresStorageNotLow: true,
        ),
      );
    } catch (_) {
      _available = false;
    }
  }
}
