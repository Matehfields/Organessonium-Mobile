import 'package:flutter/material.dart';

import '../../app.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/organessonium_file.dart';
import '../../utils/app_motion.dart';
import '../../utils/file_formatters.dart';
import '../preview/preview_screen.dart';
import '../widgets/file_icons.dart';

typedef _LoadedEntryDetails = ({
  OrganessoniumFile file,
  int? folderFileCount,
  int? folderSizeBytes,
});

class FileDetailsScreen extends StatefulWidget {
  const FileDetailsScreen({required this.file, super.key});

  final OrganessoniumFile file;

  @override
  State<FileDetailsScreen> createState() => _FileDetailsScreenState();
}

class _FileDetailsScreenState extends State<FileDetailsScreen> {
  Future<_LoadedEntryDetails>? _details;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _details ??= _loadDetails();
  }

  @override
  void didUpdateWidget(covariant FileDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.file.namesMessageId != widget.file.namesMessageId) {
      _details = _loadDetails();
    }
  }

  Future<_LoadedEntryDetails> _loadDetails() async {
    final state = AppScope.read(context);
    if (widget.file.isFolder) {
      final statistics = await state.loadFolderStatistics(widget.file);
      return (
        file: widget.file,
        folderFileCount: statistics.fileCount,
        folderSizeBytes: statistics.totalBytes,
      );
    }
    return (
      file: await state.loadEntryDetails(widget.file),
      folderFileCount: null,
      folderSizeBytes: null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.details)),
      body: FutureBuilder<_LoadedEntryDetails>(
        future: _details,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(child: AppMotion.progressIndicator(context));
          }
          if (snapshot.hasError) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_outlined, size: 48),
                      const SizedBox(height: 16),
                      SelectableText(
                        localizedError(snapshot.error, AppStrings.of(context)),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () {
                          setState(() {
                            _details = _loadDetails();
                          });
                        },
                        icon: const Icon(Icons.autorenew),
                        label: Text(
                          MaterialLocalizations.of(
                            context,
                          ).refreshIndicatorSemanticLabel,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          final details = snapshot.data;
          return _detailsBody(
            context,
            details?.file ?? widget.file,
            folderFileCount: details?.folderFileCount,
            folderSizeBytes: details?.folderSizeBytes,
          );
        },
      ),
    );
  }

  Widget _detailsBody(
    BuildContext context,
    OrganessoniumFile file, {
    int? folderFileCount,
    int? folderSizeBytes,
  }) {
    final icon = iconForFile(file);
    final strings = AppStrings.of(context);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Icon(icon.icon, size: 64, color: icon.color),
              const SizedBox(height: 16),
              Text(
                file.name,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              _InfoRow(
                label: strings.type,
                value: file.isFolder ? strings.folder : file.mimeType,
              ),
              _InfoRow(label: strings.folder, value: file.path),
              _InfoRow(
                label: strings.size,
                value: FileFormatters.bytes(folderSizeBytes ?? file.sizeBytes),
              ),
              if (folderFileCount != null)
                _InfoRow(
                  label: strings.filesInside,
                  value: folderFileCount.toString(),
                ),
              _InfoRow(
                label: strings.uploadInfoLabel,
                value: FileFormatters.dateTime(file.uploadedAt),
              ),
              _InfoRow(label: strings.thread, value: file.threadId),
              _InfoRow(label: strings.message, value: file.namesMessageId),
              if (file.chunkCount > 0)
                _InfoRow(
                  label: strings.chunks,
                  value: strings.formatCount(file.chunkCount),
                ),
              if (file.cacheLocalPath.isNotEmpty)
                _InfoRow(label: strings.cache, value: file.cacheLocalPath),
              const SizedBox(height: 20),
              if (file.isFile)
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        previewRoute(
                          file: file,
                          files: AppScope.of(context).files
                              .where((item) => item.isFile)
                              .toList(growable: false),
                        ),
                      ),
                      icon: const Icon(Icons.visibility_outlined),
                      label: Text(strings.preview),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _saveLocal(context, file),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(strings.downloadToDownloads),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _run(
                        context,
                        () => AppScope.of(context).shareEntry(file),
                      ),
                      icon: const Icon(Icons.ios_share),
                      label: Text(strings.share),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _run(
                        context,
                        () => AppScope.of(context).openExternally(file),
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: Text(strings.openWithOtherApp),
                    ),
                  ],
                ),
              if (file.isFolder)
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _saveLocal(context, file),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(strings.downloadToDownloads),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(localizedError(error, AppStrings.of(context)))),
      );
    }
  }

  Future<void> _saveLocal(BuildContext context, OrganessoniumFile file) async {
    final strings = AppStrings.of(context);
    await _run(context, () async {
      await AppScope.of(context).saveToDownloads(file);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(strings.savedToDownloads)));
      }
    });
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
          ),
          const SizedBox(height: 3),
          SelectableText(value),
        ],
      ),
    );
  }
}
