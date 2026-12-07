import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../features/library/domain/library_storage_summary.dart';
import '../models/backup_queue_item.dart';
import '../models/organessonium_file.dart';
import '../models/persistent_transfer_state.dart';
import '../models/transfer_task.dart';
import 'app_state.dart' show AppState;

/// Observable parts of the compatibility facade used by the presentation.
enum AppAspect {
  identity,
  language,
  navigation,
  catalog,
  library,
  librarySummary,
  fileLayout,
  favorites,
  trash,
  transfers,
  backupStatus,
  backupControls,
  backupPreferences,
  backupQueue,
  backupActivity,
  settings,
  previews,
}

/// Provides [AppState] actions and publishes comparable snapshots for the UI.
///
/// [of] retains the broad subscription for older consumers. [watch] subscribes
/// to a feature, and [read] is for actions that do not render state.
class AppScope extends StatelessWidget {
  const AppScope({required this.notifier, required this.child, super.key});

  final AppState notifier;
  final Widget child;

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppScopeModel>()!.state;

  static AppState watch(BuildContext context, AppAspect aspect) =>
      InheritedModel.inheritFrom<_AppScopeModel>(
        context,
        aspect: aspect,
      )!.state;

  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScopeModel>()!.state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: notifier,
    child: child,
    builder: (context, child) => _AppScopeModel(state: notifier, child: child!),
  );
}

class _AppScopeModel extends InheritedModel<AppAspect> {
  _AppScopeModel({required this.state, required super.child})
    : views = _AppViews(state);

  final AppState state;
  final _AppViews views;

  @override
  bool updateShouldNotify(_AppScopeModel oldWidget) => true;

  @override
  bool updateShouldNotifyDependent(
    _AppScopeModel oldWidget,
    Set<AppAspect> dependencies,
  ) =>
      !identical(state, oldWidget.state) ||
      dependencies.any((aspect) => views.changed(oldWidget.views, aspect));
}

/// A snapshot is taken once per frame, including when several callbacks from a
/// transfer arrive together. Collections are immutable snapshots from AppState.
class _AppViews {
  _AppViews(AppState state)
    : catalog = state.files,
      folderItems = state.selectableItems,
      summary = state.librarySummary,
      transfers = state.transfers,
      checkpoints = state.persistentTransfers,
      backupItems = state.activeBackupItems,
      values = {
        AppAspect.language: state.settings.language,
        AppAspect.navigation: (
          state.currentPath,
          state.startupLoading,
          state.startupError,
          state.offline,
          state.demoMode,
          state.hasActiveTransfers,
        ),
        AppAspect.library: (
          state.currentPath,
          state.query,
          state.sortField,
          state.viewMode,
          state.startupLoading,
          state.libraryLoading,
          state.currentFolderLoading,
          state.currentFolderMetadataError,
          state.performanceProfile.preloadPolicy,
        ),
        AppAspect.librarySummary: (
          state.librarySummaryRevision,
          state.hasCompleteLibrarySummary,
          state.startupLoading,
          state.serverLoading,
          state.librarySummaryLoading,
          state.librarySummaryReadingLocal,
          state.settings.isConfigured,
          state.demoMode,
          state.offline,
        ),
        AppAspect.fileLayout: (state.sortField, state.viewMode),
        AppAspect.favorites: (state.favoritesRevision, state.sortField),
        AppAspect.trash: state.trashRevision,
        AppAspect.transfers: state.hasInterruptedTransfers,
        AppAspect.backupStatus: (
          state.galleryBackupSettings,
          state.backupSummary,
          state.backupRunState,
          state.backupRunning,
          state.backupProgress,
          state.backupMessage,
          state.backupError,
          state.backupPosition,
          state.backupTotal,
        ),
        AppAspect.backupControls: (
          state.galleryBackupSettings,
          state.backupRunning,
          state.backupSummary.failed,
        ),
        AppAspect.backupPreferences: state.galleryBackupSettings,
        AppAspect.backupQueue: state.backupQueueRevision,
        AppAspect.backupActivity: (
          state.backupRunning,
          state.backupQueueRevision,
        ),
        AppAspect.settings: (
          state.settings,
          state.performanceBaseMode,
          state.effectivePerformanceMode,
          state.resourceBudgetStatus,
          state.performanceProfile.maxConcurrentDownloads,
          state.performanceProfile.maxConcurrentUploads,
          state.performanceProfile.maxConcurrentPreviewLoads,
          state.performanceProfile.videoPrefetchChunks,
          state.runtimeMemoryInfo?.totalBytes,
        ),
        AppAspect.previews: (
          state.encryptionKeyRevision,
          state.offline,
          state.performanceProfile.previewPolicy,
          state.performanceProfile.releaseOffscreenPreviews,
          state.performanceProfile.preloadPolicy,
        ),
      };

  final List<OrganessoniumFile> catalog;
  final List<OrganessoniumFile> folderItems;
  final LibraryStorageSummary summary;
  final List<TransferTask> transfers;
  final List<PersistentTransferState> checkpoints;
  final List<BackupQueueItem> backupItems;
  final Map<AppAspect, Object?> values;

  bool changed(_AppViews previous, AppAspect aspect) {
    if (values[aspect] != previous.values[aspect]) return true;
    return switch (aspect) {
      AppAspect.catalog => !listEquals(catalog, previous.catalog),
      AppAspect.library =>
        !listEquals(catalog, previous.catalog) ||
            !listEquals(folderItems, previous.folderItems),
      AppAspect.librarySummary => !_sameSummary(summary, previous.summary),
      AppAspect.transfers =>
        !listEquals(transfers, previous.transfers) ||
            !listEquals(checkpoints, previous.checkpoints),
      AppAspect.backupActivity => !listEquals(
        backupItems,
        previous.backupItems,
      ),
      _ => false,
    };
  }

  static bool _sameSummary(LibraryStorageSummary a, LibraryStorageSummary b) {
    if (identical(a, b)) return true;
    if (a.totalItems != b.totalItems ||
        a.totalBytes != b.totalBytes ||
        a.fileCount != b.fileCount ||
        a.folderCount != b.folderCount ||
        a.imageCount != b.imageCount ||
        a.videoCount != b.videoCount ||
        a.typeCounts.length != b.typeCounts.length) {
      return false;
    }
    for (var index = 0; index < a.typeCounts.length; index++) {
      final left = a.typeCounts[index];
      final right = b.typeCounts[index];
      if (left.extension != right.extension || left.count != right.count) {
        return false;
      }
    }
    return true;
  }
}
