import 'package:flutter/material.dart';

import '../../app.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/organessonium_file.dart';
import '../../utils/app_motion.dart';
import '../../utils/file_formatters.dart';
import '../preview/preview_screen.dart';
import '../widgets/file_icons.dart';

class FileVersionsScreen extends StatefulWidget {
  const FileVersionsScreen({required this.file, super.key});

  final OrganessoniumFile file;

  @override
  State<FileVersionsScreen> createState() => _FileVersionsScreenState();
}

class _FileVersionsScreenState extends State<FileVersionsScreen> {
  Future<OrganessoniumFile>? _details;
  OrganessoniumFile? _current;
  bool _restoring = false;
  final Set<String> _downloads = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _details ??= AppScope.read(context).loadEntryDetails(widget.file);
  }

  @override
  void didUpdateWidget(covariant FileVersionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file != widget.file) {
      _current = null;
      _details = AppScope.read(context).loadEntryDetails(widget.file);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(AppStrings.of(context).fileVersions)),
      body: SafeArea(
        child: FutureBuilder<OrganessoniumFile>(
          future: _details,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Center(child: AppMotion.progressIndicator(context));
            }
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_outlined, size: 48),
                      const SizedBox(height: 16),
                      Text(
                        localizedError(snapshot.error, AppStrings.of(context)),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => setState(() {
                          _details = AppScope.read(
                            context,
                          ).loadEntryDetails(_current ?? widget.file);
                        }),
                        icon: const Icon(Icons.autorenew),
                        label: Text(AppStrings.of(context).retry),
                      ),
                    ],
                  ),
                ),
              );
            }
            final current = snapshot.requireData;
            _current = current;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(
                      current.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    _versionCard(current, current, isCurrent: true),
                    const SizedBox(height: 24),
                    Text(
                      AppStrings.of(context).previousVersions,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    if (current.previousVersions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          AppStrings.of(context).noPreviousVersions,
                          textAlign: TextAlign.center,
                        ),
                      )
                    else
                      for (final version in current.previousVersions)
                        _versionCard(current, version, isCurrent: false),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _versionCard(
    OrganessoniumFile current,
    OrganessoniumFile version, {
    required bool isCurrent,
  }) {
    final strings = AppStrings.of(context);
    final icon = iconForFile(version);
    final snapshotForActions = isCurrent
        ? version
        : version.copyWith(isHistoricalVersion: true, namesMessageId: '');
    return Card(
      key: ValueKey('version-${version.versionIdentity}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon.icon, color: icon.color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isCurrent
                        ? AppStrings.of(context).currentVersion
                        : FileFormatters.dateTime(
                            version.contentUploadedAt.toLocal(),
                          ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              [
                if (isCurrent)
                  FileFormatters.dateTime(version.contentUploadedAt.toLocal()),
                FileFormatters.bytes(version.sizeBytes),
              ].join(' · '),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _restoring
                      ? null
                      : () => Navigator.of(context).push(
                          previewRoute(
                            file: snapshotForActions,
                            readOnly: !isCurrent,
                          ),
                        ),
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(strings.preview),
                ),
                TextButton.icon(
                  onPressed:
                      _restoring || _downloads.contains(version.versionIdentity)
                      ? null
                      : () => _download(snapshotForActions),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(strings.download),
                ),
                if (!isCurrent)
                  OutlinedButton.icon(
                    onPressed: _restoring
                        ? null
                        : () => _restore(current, snapshotForActions),
                    icon: const Icon(Icons.restore),
                    label: Text(AppStrings.of(context).restore),
                  ),
              ],
            ),
            if (_restoring) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }

  Future<void> _download(OrganessoniumFile version) async {
    final state = AppScope.read(context);
    setState(() => _downloads.add(version.versionIdentity));
    try {
      await state.saveToDownloads(version);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.of(context).savedToDownloads)),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _downloads.remove(version.versionIdentity));
    }
  }

  Future<void> _restore(
    OrganessoniumFile current,
    OrganessoniumFile version,
  ) async {
    final state = AppScope.read(context);
    final strings = AppStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.of(context).restoreVersionTitle),
        content: Text(AppStrings.of(context).restoreVersionBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppStrings.of(context).restore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _restoring = true);
    try {
      final restored = await state.restoreFileVersion(current, version);
      if (!mounted) return;
      setState(() {
        _current = restored;
        _details = Future.value(restored);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.of(context).versionRestored)),
      );
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(localizedError(error, AppStrings.of(context)))),
    );
  }
}
