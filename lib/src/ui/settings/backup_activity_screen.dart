import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../../models/backup_queue_item.dart';
import '../../models/organessonium_file.dart';
import '../../models/transfer_task.dart';
import '../../services/preview_diagnostics.dart';
import '../../state/app_state.dart';
import '../../utils/app_motion.dart';
import '../../utils/file_formatters.dart';
import '../preview/preview_screen.dart';
import '../widgets/transfer_activity_tile.dart';

class BackupActivityScreen extends StatefulWidget {
  const BackupActivityScreen({
    super.key,
    this.title,
    this.statuses = queuedStatuses,
  });

  static const queuedStatuses = {
    BackupQueueStatus.pending,
    BackupQueueStatus.scanning,
    BackupQueueStatus.queued,
    BackupQueueStatus.uploading,
    BackupQueueStatus.paused,
  };

  final String? title;
  final Set<BackupQueueStatus> statuses;

  @override
  State<BackupActivityScreen> createState() => _BackupActivityScreenState();
}

class _BackupActivityScreenState extends State<BackupActivityScreen> {
  AppState? _state;
  int _revision = -1;
  int _load = 0;
  bool _loading = true;
  Object? _error;
  List<BackupQueueItem> _items = const [];
  Set<String> _activeIds = const {};
  List<BackupQueueItem>? _orderedItems;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.backupActivity);
    if (identical(state, _state) && _revision == state.backupQueueRevision) {
      return;
    }
    _state = state;
    _revision = state.backupQueueRevision;
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant BackupActivityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!setEquals(oldWidget.statuses, widget.statuses)) {
      _items = const [];
      _orderedItems = null;
      _loading = true;
      unawaited(_reload());
    }
  }

  Future<void> _reload() async {
    final load = ++_load;
    try {
      final items = await _state!.backupQueueItems(statuses: widget.statuses);
      if (!mounted || load != _load) return;
      setState(() {
        _items = items
            .where((item) => widget.statuses.contains(item.status))
            .toList(growable: false);
        _orderedItems = null;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || load != _load) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    PreviewDiagnostics.instance.uiBuild(UiBuildRegion.backupActivity);
    final strings = AppStrings.of(context);
    final active = {
      for (final item in _state!.activeBackupItems)
        if (widget.statuses.contains(item.status)) item.id: item,
    };
    final activeIds = active.keys.toSet();
    if (!setEquals(activeIds, _activeIds)) {
      _activeIds = activeIds;
      _orderedItems = null;
    }
    final items = _orderedItems ??= [
      ...active.values,
      ..._items.where(
        (item) =>
            item.status == BackupQueueStatus.uploading &&
            !activeIds.contains(item.id),
      ),
      ..._items.where(
        (item) =>
            item.status != BackupQueueStatus.uploading &&
            !activeIds.contains(item.id),
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? strings.backupActivities)),
      body: _loading && items.isEmpty
          ? Center(child: AppMotion.progressIndicator(context))
          : _error != null
          ? Center(
              child: TextButton(onPressed: _reload, child: Text(strings.retry)),
            )
          : items.isEmpty
          ? Center(child: Text(strings.noSyncItems))
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: LayoutBuilder(
                  builder: (context, constraints) => GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    gridDelegate: transferActivityGridDelegate(
                      context,
                      constraints.maxWidth,
                    ),
                    itemCount: items.length,
                    findChildIndexCallback: (key) {
                      final index = items.indexWhere(
                        (item) => ValueKey(item.id) == key,
                      );
                      return index < 0 ? null : index;
                    },
                    itemBuilder: (context, index) => _BackupActivityItem(
                      key: ValueKey(items[index].id),
                      item: _state!.liveBackupItem(
                        active[items[index].id] ?? items[index],
                      ),
                      state: _state!,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _BackupActivityItem extends StatefulWidget {
  const _BackupActivityItem({
    required this.item,
    required this.state,
    super.key,
  });
  final BackupQueueItem item;
  final AppState state;

  @override
  State<_BackupActivityItem> createState() => _BackupActivityItemState();
}

class _BackupActivityItemState extends State<_BackupActivityItem> {
  Future<OrganessoniumFile?>? _uploadedFile;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void didUpdateWidget(covariant _BackupActivityItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.uploadedFileId != widget.item.uploadedFileId ||
        oldWidget.item.status != widget.item.status) {
      _loadPreview();
    }
  }

  void _loadPreview() {
    final item = widget.item;
    _uploadedFile =
        item.status == BackupQueueStatus.uploaded &&
            item.uploadedFileId.isNotEmpty
        ? widget.state.uploadedBackupFile(item)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final strings = AppStrings.of(context);
    final status = switch (item.status) {
      BackupQueueStatus.uploading => TransferStatus.active,
      BackupQueueStatus.uploaded => TransferStatus.done,
      BackupQueueStatus.failed => TransferStatus.error,
      _ => TransferStatus.queued,
    };
    return FutureBuilder<OrganessoniumFile?>(
      future: _uploadedFile,
      builder: (context, snapshot) {
        final file = snapshot.data;
        final details = [
          if (item.albumName.trim().isNotEmpty) item.albumName.trim(),
          if ((status == TransferStatus.done ||
                  status == TransferStatus.error) &&
              item.sizeBytes > 0)
            FileFormatters.bytes(item.sizeBytes),
          if (item.retryCount > 0) strings.retryAttempt(item.retryCount),
        ].join(' · ');
        return TransferActivityTile(
          details: status == TransferStatus.active ? null : details,
          task: TransferTask(
            id: item.id,
            title: item.fileName,
            direction: TransferDirection.upload,
            status: status,
            progress: item.progress,
            message: switch (item.status) {
              BackupQueueStatus.uploading => item.stageMessage,
              BackupQueueStatus.uploaded => strings.sent,
              BackupQueueStatus.failed =>
                item.lastError.isNotEmpty
                    ? item.lastError
                    : strings.itemWillRetry,
              BackupQueueStatus.paused => strings.backupPaused,
              BackupQueueStatus.scanning => strings.backupScanning,
              BackupQueueStatus.pending => strings.pending,
              BackupQueueStatus.skipped => strings.skipped,
              _ => '',
            },
            createdAt: item.createdAt,
            sizeBytes: item.sizeBytes,
            transferredBytes: item.transferredBytes,
            resultFile: file,
            retryAt: item.retryAt,
          ),
          onPreview:
              file != null && isTransferMedia(file.mimeType, file.extension)
              ? () => Navigator.of(context).push(previewRoute(file: file))
              : null,
        );
      },
    );
  }
}
