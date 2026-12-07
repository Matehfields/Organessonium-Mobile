import 'dart:convert';

import 'package:photo_manager/photo_manager.dart';
import 'package:dio/dio.dart';

import '../models/backup_queue_item.dart';
import '../models/gallery_backup_settings.dart';
import '../repositories/backup_queue_repository.dart';
import 'media_store_service.dart';

typedef ScanProgress = void Function(int scanned, int discovered);

class MediaScannerService {
  MediaScannerService(this._mediaStore, this._queue);

  final MediaStoreService _mediaStore;
  final BackupQueueRepository _queue;

  Future<int> scan(
    GalleryBackupSettings settings, {
    ScanProgress? onProgress,
    CancelToken? cancelToken,
    Future<bool> Function()? mayRun,
  }) async {
    if (!settings.hasMediaTypes) {
      return 0;
    }
    final filter = jsonEncode([
      settings.backupPhotos,
      settings.backupVideos,
      settings.selectedAlbumIds.toSet().toList()..sort(),
    ]);
    final started = DateTime.now().toUtc();
    final cursor = await _readCursor(filter);
    final cold =
        cursor == null ||
        cursor.checkedAt.isAfter(started) ||
        started.difference(cursor.fullAt) >= const Duration(days: 1);
    final paths = await _mediaStore.pathsForScan(
      photos: settings.backupPhotos,
      videos: settings.backupVideos,
      selectedAlbumIds: settings.selectedAlbumIds,
      modifiedSince: cold
          ? null
          : cursor.checkedAt.subtract(const Duration(minutes: 2)),
    );
    final seen = <String>{};
    var scanned = 0;
    var discovered = 0;

    for (final path in paths) {
      var page = 0;
      while (true) {
        if (cancelToken?.isCancelled == true ||
            (mayRun != null && !await mayRun())) {
          return discovered;
        }
        final assets = await path.getAssetListPaged(page: page, size: 100);
        if (assets.isEmpty) {
          break;
        }
        final items = <BackupQueueItem>[];
        for (final asset in assets) {
          if (cancelToken?.isCancelled == true) return discovered;
          scanned++;
          if (!seen.add(asset.id)) {
            continue;
          }
          final isPhoto = asset.type == AssetType.image;
          final isVideo = asset.type == AssetType.video;
          if ((isPhoto && !settings.backupPhotos) ||
              (isVideo && !settings.backupVideos) ||
              (!isPhoto && !isVideo)) {
            continue;
          }
          final title = asset.title?.trim().isNotEmpty == true
              ? asset.title!.trim()
              : await asset.titleAsync;
          items.add(
            BackupQueueItem(
              id: asset.id,
              mediaId: asset.id,
              albumId: path.id,
              albumName: path.name,
              fileName: title.isEmpty ? 'media_${asset.id}' : title,
              mimeType: asset.mimeType ?? '',
              mediaType: isVideo ? 'video' : 'image',
              sizeBytes: 0,
              createdAt: asset.createDateTime,
              modifiedAt: asset.modifiedDateTime,
            ),
          );
        }
        if (items.isNotEmpty) {
          if (cancelToken?.isCancelled == true ||
              (mayRun != null && !await mayRun())) {
            return discovered;
          }
          discovered += await _queue.upsertAll(items);
        }
        onProgress?.call(scanned, discovered);
        if (assets.length < 100) {
          break;
        }
        page++;
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (cancelToken?.isCancelled != true &&
        (mayRun == null || await mayRun())) {
      await _queue.saveScanCursor(
        jsonEncode({
          'filter': filter,
          'checkedAt': started.toIso8601String(),
          'fullAt': (cold ? started : cursor.fullAt).toIso8601String(),
        }),
      );
    }
    return discovered;
  }

  Future<({DateTime checkedAt, DateTime fullAt})?> _readCursor(
    String filter,
  ) async {
    final stored = await _queue.scanCursor();
    if (stored == null) return null;
    try {
      final cursor = jsonDecode(stored);
      if (cursor is! Map || cursor['filter'] != filter) return null;
      final checked = DateTime.tryParse(cursor['checkedAt']?.toString() ?? '');
      final full = DateTime.tryParse(cursor['fullAt']?.toString() ?? '');
      return checked != null && full != null && !full.isAfter(checked)
          ? (checkedAt: checked, fullAt: full)
          : null;
    } on FormatException {
      return null;
    }
  }
}
