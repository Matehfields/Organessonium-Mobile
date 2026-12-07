import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../../models/backup_queue_item.dart';
import '../../models/gallery_backup_settings.dart';
import '../../services/backup_queue_service.dart';
import '../../services/media_store_service.dart';
import '../../services/preview_diagnostics.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_motion.dart';
import 'backup_activity_screen.dart';

class GalleryBackupScreen extends StatefulWidget {
  const GalleryBackupScreen({super.key});

  @override
  State<GalleryBackupScreen> createState() => _GalleryBackupScreenState();
}

class _GalleryBackupScreenState extends State<GalleryBackupScreen> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.synchronization)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final useColumns = constraints.maxWidth >= 760;
          final horizontalPadding = useColumns ? 24.0 : 16.0;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: useColumns ? 1040 : 680),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  8,
                  horizontalPadding,
                  28,
                ),
                children: [
                  if (useColumns)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Builder(builder: _buildOverviewColumn),
                        ),
                        const SizedBox(width: 36),
                        Expanded(
                          flex: 6,
                          child: Builder(builder: _buildPreferencesColumn),
                        ),
                      ],
                    )
                  else ...[
                    Builder(builder: _buildOverviewColumn),
                    const SizedBox(height: 18),
                    Builder(builder: _buildPreferencesColumn),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildOverviewColumn(BuildContext context) {
    final state = AppScope.watch(context, AppAspect.backupControls);
    final strings = AppStrings.of(context);
    final settings = state.galleryBackupSettings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StatusPanel(),
        const SizedBox(height: 14),
        Text(
          strings.backupPrivacyNotice,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed:
              !settings.enabled ||
                  settings.paused ||
                  !settings.hasMediaTypes ||
                  state.backupRunning
              ? null
              : _syncGalleryNow,
          icon: settings.enabled && state.backupRunning
              ? AppMotion.progressIndicator(context, size: 18)
              : const Icon(Icons.autorenew),
          label: Text(strings.syncNow),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: !settings.enabled || _saving
              ? null
              : () => _setSettings(settings.copyWith(paused: !settings.paused)),
          icon: Icon(settings.paused ? Icons.play_arrow : Icons.pause),
          label: Text(
            settings.paused ? strings.resumeBackup : strings.pauseBackup,
          ),
        ),
        if (state.backupSummary.failed > 0) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () async {
              await state.clearFailedGalleryBackupItems();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(strings.backupQueueCleared)),
              );
            },
            icon: const Icon(Icons.delete_sweep_outlined),
            label: Text(strings.clearFailedQueue),
          ),
        ],
      ],
    );
  }

  Widget _buildPreferencesColumn(BuildContext context) {
    final state = AppScope.watch(context, AppAspect.backupPreferences);
    final strings = AppStrings.of(context);
    final settings = state.galleryBackupSettings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.enableAutomaticBackup),
          value: settings.enabled,
          onChanged: _saving
              ? null
              : (value) => _setSettings(
                  settings.copyWith(enabled: value, paused: false),
                  explainAndRequestMedia: value && settings.hasMediaTypes,
                  requestNotifications: value && settings.progressNotifications,
                ),
        ),
        const Divider(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.backupPhotos),
          value: settings.backupPhotos,
          onChanged: _saving
              ? null
              : (value) => _setSettings(
                  settings.copyWith(backupPhotos: value),
                  explainAndRequestMedia: settings.enabled && value,
                ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.backupVideos),
          value: settings.backupVideos,
          onChanged: _saving
              ? null
              : (value) => _setSettings(
                  settings.copyWith(backupVideos: value),
                  explainAndRequestMedia: settings.enabled && value,
                ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.wifiOnly),
          value: settings.wifiOnly,
          onChanged: _saving
              ? null
              : (value) => _setSettings(settings.copyWith(wifiOnly: value)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.chargingOnly),
          value: settings.chargingOnly,
          onChanged: _saving
              ? null
              : (value) => _setSettings(settings.copyWith(chargingOnly: value)),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.photo_library_outlined),
          title: Text(strings.chooseAlbums),
          subtitle: Text(
            strings.selectedAlbums(settings.selectedAlbumIds.length),
          ),
          trailing: const Icon(Icons.chevron_right),
          enabled: settings.hasMediaTypes && !_saving,
          onTap: () => _chooseAlbums(settings),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.progressNotifications),
          value: settings.progressNotifications,
          onChanged: !settings.enabled || _saving
              ? null
              : (value) => _setSettings(
                  settings.copyWith(progressNotifications: value),
                  requestNotifications: value,
                ),
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Text(strings.advancedSettings),
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(strings.backgroundSync),
              subtitle: Text(strings.backgroundSyncDescription),
              value: settings.backgroundSync,
              onChanged: !settings.enabled || _saving
                  ? null
                  : (value) => _setSettings(
                      settings.copyWith(backgroundSync: value),
                      explainAndRequestMedia: value,
                      requestNotifications:
                          value && settings.progressNotifications,
                    ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(strings.startWithSystem),
              subtitle: Text(strings.startWithSystemDescription),
              value: settings.startOnBoot,
              onChanged: !settings.backgroundSync || _saving
                  ? null
                  : (value) =>
                        _setSettings(settings.copyWith(startOnBoot: value)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.battery_saver_outlined),
              title: Text(strings.improveBackground),
              subtitle: Text(strings.improveBackgroundDescription),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: state.openBatteryOptimizationSettings,
                  icon: const Icon(Icons.battery_charging_full),
                  label: Text(strings.openBatterySettings),
                ),
                OutlinedButton.icon(
                  onPressed: state.openAutoStartSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(strings.openAppSettings),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _setSettings(
    GalleryBackupSettings next, {
    bool explainAndRequestMedia = false,
    bool requestNotifications = false,
  }) async {
    final state = AppScope.read(context);
    if (next.enabled && !state.galleryBackupSettings.disclosureAccepted) {
      if (!await _confirmMediaAccess()) return;
      next = next.copyWith(disclosureAccepted: true);
    }
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await state.updateGalleryBackupSettings(
        next,
        requestMediaPermission: explainAndRequestMedia,
        requestNotificationPermission: requestNotifications,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmMediaAccess({String? actionLabel}) async {
    final strings = AppStrings.of(context);
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(strings.automaticBackup),
            content: Text(strings.galleryPermissionExplanation),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(actionLabel ?? strings.enableBackupAction),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _syncGalleryNow() async {
    await _run(AppScope.read(context).syncGalleryNow);
  }

  Future<void> _chooseAlbums(GalleryBackupSettings settings) async {
    await _run(() async {
      final state = AppScope.read(context);
      final albums = await state.listGalleryAlbums();
      if (!mounted) return;
      final selected = await Navigator.of(context).push<List<String>>(
        MaterialPageRoute(
          builder: (_) => _AlbumSelectionScreen(
            albums: albums,
            selectedIds: settings.selectedAlbumIds,
          ),
        ),
      );
      if (selected == null || !mounted) return;
      await _setSettings(settings.copyWith(selectedAlbumIds: selected));
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.of(context).syncWillRetry)),
      );
    }
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel();

  @override
  Widget build(BuildContext context) {
    PreviewDiagnostics.instance.uiBuild(UiBuildRegion.backupStatus);
    final state = AppScope.watch(context, AppAspect.backupStatus);
    final strings = AppStrings.of(context);
    final theme = Theme.of(context);
    final status = _statusText(strings, state);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                !state.galleryBackupSettings.enabled ||
                        state.galleryBackupSettings.paused
                    ? Symbols.cloud_off_rounded
                    : switch (state.backupRunState) {
                        BackupRunState.uploading =>
                          Symbols.cloud_upload_rounded,
                        BackupRunState.scanning => Symbols.cloud_sync_rounded,
                        BackupRunState.waitingForNetwork ||
                        BackupRunState.waitingForWifi ||
                        BackupRunState.error => Symbols.cloud_off_rounded,
                        _ => Symbols.cloud_done_rounded,
                      },
                color: state.backupRunState == BackupRunState.error
                    ? AppColors.danger
                    : theme.colorScheme.tertiary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('expand-backup-activities'),
                tooltip: strings.expandActivities,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Symbols.open_in_full_rounded, size: 20),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const BackupActivityScreen(),
                  ),
                ),
              ),
            ],
          ),
          if (state.galleryBackupSettings.enabled &&
              state.backupRunning &&
              state.backupRunState != BackupRunState.waitingForNetwork) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: state.backupProgress > 0 ? state.backupProgress : null,
            ),
          ],
          const SizedBox(height: 8),
          _RunMessageSlot(
            message: state.galleryBackupSettings.paused
                ? strings.backupPaused
                : state.backupRunState == BackupRunState.waitingForNetwork
                ? strings.waitingNetwork
                : state.backupRunning
                ? state.backupMessage
                : strings.syncStatusIdle,
            muted:
                !state.backupRunning &&
                !state.galleryBackupSettings.paused &&
                state.backupRunState != BackupRunState.waitingForNetwork,
          ),
          if (state.backupError.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              strings.syncWillRetry,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              _Count(
                label: strings.sent,
                value: state.backupSummary.uploaded,
                onTap: () => _openQueueDetails(context, strings.sent, const {
                  BackupQueueStatus.uploaded,
                }),
              ),
              _Count(
                label: strings.pending,
                value: state.backupSummary.pending,
                onTap: () => _openQueueDetails(
                  context,
                  strings.pending,
                  BackupActivityScreen.queuedStatuses,
                ),
              ),
              _Count(
                label: strings.withError,
                value: state.backupSummary.failed,
                onTap: () => _openQueueDetails(
                  context,
                  strings.withError,
                  const {BackupQueueStatus.failed},
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _statusText(AppLocalizations strings, dynamic state) {
    if (!state.galleryBackupSettings.enabled) return strings.backupDisabled;
    if (state.galleryBackupSettings.paused) return strings.backupPaused;
    return switch (state.backupRunState as BackupRunState) {
      BackupRunState.scanning => strings.backupScanning,
      BackupRunState.uploading =>
        state.backupTotal > 0
            ? strings.backupUploadingCount(
                state.backupPosition as int,
                state.backupTotal as int,
              )
            : strings.backupUploading,
      BackupRunState.waitingForNetwork => strings.waitingNetwork,
      BackupRunState.waitingForWifi => strings.waitingWifi,
      BackupRunState.waitingForCharger => strings.waitingCharger,
      BackupRunState.error => strings.backupError,
      BackupRunState.paused => strings.backupPaused,
      BackupRunState.idle => strings.backupActive,
    };
  }

  void _openQueueDetails(
    BuildContext context,
    String title,
    Set<BackupQueueStatus> statuses,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            BackupQueueDetailsScreen(title: title, statuses: statuses),
      ),
    );
  }
}

class _RunMessageSlot extends StatelessWidget {
  const _RunMessageSlot({required this.message, required this.muted});

  final String message;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 38,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          message.trim().isEmpty ? ' ' : message,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: muted
                ? theme.colorScheme.onSurfaceVariant
                : theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, required this.onTap});

  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$value', style: theme.textTheme.titleLarge),
              Text(label, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class BackupQueueDetailsScreen extends StatelessWidget {
  const BackupQueueDetailsScreen({
    super.key,
    required this.title,
    required this.statuses,
  });

  final String title;
  final Set<BackupQueueStatus> statuses;

  @override
  Widget build(BuildContext context) =>
      BackupActivityScreen(title: title, statuses: statuses);
}

class _AlbumSelectionScreen extends StatefulWidget {
  const _AlbumSelectionScreen({
    required this.albums,
    required this.selectedIds,
  });

  final List<GalleryAlbum> albums;
  final List<String> selectedIds;

  @override
  State<_AlbumSelectionScreen> createState() => _AlbumSelectionScreenState();
}

class _AlbumSelectionScreenState extends State<_AlbumSelectionScreen> {
  late final Set<String> _selected = widget.selectedIds.toSet();

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.chooseAlbums),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _selected.toList()),
            child: Text(strings.save),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: widget.albums.isEmpty
              ? Center(child: Text(strings.noAlbums))
              : ListView.builder(
                  itemCount: widget.albums.length,
                  itemBuilder: (context, index) {
                    final album = widget.albums[index];
                    return CheckboxListTile(
                      title: Text(album.name),
                      subtitle: Text(strings.itemCount(album.count)),
                      value: _selected.contains(album.id),
                      onChanged: (value) {
                        setState(() {
                          if (value == true) {
                            _selected.add(album.id);
                          } else {
                            _selected.remove(album.id);
                          }
                        });
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}
