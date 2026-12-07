import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/organessonium_file.dart';
import '../../models/trash_metadata.dart';
import '../details/file_details_screen.dart';
import '../details/file_versions_screen.dart';
import '../files/folder_destination_screen.dart';
import 'file_icons.dart';

Future<void> showFileActionSheet(
  BuildContext context,
  OrganessoniumFile file, {
  bool includePreview = true,
  VoidCallback? onOpenFolder,
}) {
  final strings = AppStrings.of(context);
  final fileIcon = iconForFile(file);
  if (AppScope.read(context).isInTrash(file)) {
    return _showTrashActionSheet(context, file, onOpenFolder: onOpenFolder);
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    enableDrag: true,
    isDismissible: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (sheetContext) {
      final maxSheetHeight = MediaQuery.sizeOf(sheetContext).height * 0.9;

      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Row(
                  children: [
                    Icon(fileIcon.icon, color: fileIcon.color, size: 28),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        file.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(sheetContext).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (includePreview && file.isFolder)
                      ListTile(
                        leading: const Icon(
                          Symbols.folder_open_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(strings.openFolder),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          if (onOpenFolder != null) {
                            onOpenFolder();
                          } else {
                            AppScope.of(context).openFolder(file);
                          }
                        },
                      ),
                    if (file.isFile)
                      ListTile(
                        leading: const Icon(
                          Symbols.share_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(strings.share),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _run(
                            context,
                            () => AppScope.of(context).shareEntry(file),
                          );
                        },
                      ),
                    ListTile(
                      leading: Icon(
                        Symbols.star_rounded,
                        fill: file.favorite ? 1 : 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(
                        file.favorite
                            ? strings.removeFromStarred
                            : strings.addToStarred,
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        _run(
                          context,
                          () => AppScope.of(
                            context,
                          ).setFavorite([file], !file.favorite),
                        );
                      },
                    ),
                    if (file.isFile)
                      ListTile(
                        leading: const Icon(
                          Symbols.offline_pin_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(
                          file.availableOffline
                              ? strings.removeOfflineAvailability
                              : strings.makeAvailableOfflineAction,
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _run(
                            context,
                            () => file.availableOffline
                                ? AppScope.of(
                                    context,
                                  ).removeOfflineAvailability([file])
                                : AppScope.of(
                                    context,
                                  ).makeAvailableOffline([file]),
                          );
                        },
                      ),
                    const Divider(indent: 64, endIndent: 16),
                    if (file.isFile)
                      ListTile(
                        leading: const Icon(
                          Symbols.file_copy_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(strings.makeCopy),
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _copy(context, file);
                        },
                      ),
                    ListTile(
                      leading: const Icon(
                        Symbols.download_rounded,
                        fill: 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(strings.downloadAction),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        _run(context, () async {
                          await AppScope.of(context).saveToDownloads(file);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(strings.savedToDownloads)),
                            );
                          }
                        });
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Symbols.edit_square_rounded,
                        fill: 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(strings.rename),
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await _rename(context, file);
                      },
                    ),
                    if (file.isFolder)
                      ListTile(
                        leading: const Icon(
                          Symbols.palette_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(strings.changeFolderColor),
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _changeFolderColor(context, file);
                        },
                      ),
                    ListTile(
                      leading: const Icon(
                        Symbols.drive_file_move_rounded,
                        fill: 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(strings.move),
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await _move(context, file);
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Symbols.info_rounded,
                        fill: 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(strings.viewInformation),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => FileDetailsScreen(file: file),
                          ),
                        );
                      },
                    ),
                    if (file.isFile)
                      ListTile(
                        leading: const Icon(
                          Symbols.history_rounded,
                          fill: 0,
                          weight: 400,
                          opticalSize: 24,
                        ),
                        title: Text(strings.fileVersions),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => FileVersionsScreen(file: file),
                            ),
                          );
                        },
                      ),
                    ListTile(
                      leading: const Icon(
                        Symbols.delete_rounded,
                        fill: 0,
                        weight: 400,
                        opticalSize: 24,
                      ),
                      title: Text(strings.moveToTrashAction),
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await _delete(context, file);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _changeFolderColor(
  BuildContext context,
  OrganessoniumFile folder,
) async {
  context = Navigator.of(context).context;
  final color = await showDialog<String>(
    context: context,
    builder: (_) => _FolderColorDialog(initialColor: iconForFile(folder).color),
  );
  if (color == null || !context.mounted) return;
  await _run(
    context,
    () => AppScope.read(context).setFolderColor(folder, color),
  );
}

class _FolderColorDialog extends StatefulWidget {
  const _FolderColorDialog({required this.initialColor});

  final Color initialColor;

  @override
  State<_FolderColorDialog> createState() => _FolderColorDialogState();
}

class _FolderColorDialogState extends State<_FolderColorDialog> {
  late int _rgb = widget.initialColor.toARGB32() & 0xFFFFFF;
  late final _hex = TextEditingController(text: _hexValue);
  bool _valid = true;

  String get _hexValue =>
      '#${_rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  void _editHex(String value) {
    final normalized = value.trim().replaceFirst('#', '');
    setState(() {
      _valid = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(normalized);
      if (_valid) _rgb = int.parse(normalized, radix: 16);
    });
  }

  Widget _channel(String label, int shift) {
    final value = (_rgb >> shift) & 0xFF;
    return Row(
      children: [
        SizedBox(width: 68, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            max: 255,
            divisions: 255,
            label: '$value',
            onChanged: (value) => setState(() {
              _rgb = (_rgb & ~(0xFF << shift)) | (value.round() << shift);
              _valid = true;
              _hex.text = _hexValue;
            }),
          ),
        ),
        SizedBox(width: 28, child: Text('$value', textAlign: TextAlign.end)),
      ],
    );
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return AlertDialog(
      title: Text(strings.changeFolderColor),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder,
                key: const ValueKey('folder-color-preview'),
                color: Color(0xFF000000 | _rgb),
                size: 80,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('folder-color-hex'),
                controller: _hex,
                maxLength: 7,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: strings.hexColor,
                  hintText: '#RRGGBB',
                  counterText: '',
                  errorText: _valid ? null : strings.invalidHexColor,
                ),
                onChanged: _editHex,
              ),
              const SizedBox(height: 12),
              _channel(strings.red, 16),
              _channel(strings.green, 8),
              _channel(strings.blue, 0),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: _valid ? () => Navigator.pop(context, _hexValue) : null,
          child: Text(strings.save),
        ),
      ],
    );
  }
}

Future<void> _rename(BuildContext context, OrganessoniumFile file) async {
  final strings = AppStrings.of(context);
  var name = file.name;
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(strings.rename),
      content: TextFormField(
        initialValue: name,
        autofocus: true,
        decoration: InputDecoration(labelText: strings.name),
        onChanged: (text) => name = text,
        onFieldSubmitted: (text) => Navigator.pop(context, text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, name),
          child: Text(strings.save),
        ),
      ],
    ),
  );
  if (value == null || value.trim().isEmpty || !context.mounted) {
    return;
  }
  await _run(context, () => AppScope.of(context).renameEntry(file, value));
}

Future<void> _move(BuildContext context, OrganessoniumFile file) async {
  // The source card can be disposed when the destination changes view mode
  // or the device rotates. Keep the route context for the completed action.
  context = Navigator.of(context).context;
  final destination = await Navigator.of(context).push<FolderDestinationResult>(
    MaterialPageRoute(
      builder: (_) => FolderDestinationScreen(
        action: FolderDestinationAction.move,
        entries: [file],
      ),
    ),
  );
  if (destination == null || !context.mounted) {
    return;
  }
  await _run(
    context,
    () => AppScope.of(context).moveEntry(
      file,
      destination.path,
      destinationFolderId: destination.parentFolderId,
    ),
  );
}

Future<void> _copy(BuildContext context, OrganessoniumFile file) async {
  final strings = AppStrings.of(context);
  final destination = await Navigator.of(context).push<FolderDestinationResult>(
    MaterialPageRoute(
      builder: (_) => FolderDestinationScreen(
        action: FolderDestinationAction.copy,
        entries: [file],
      ),
    ),
  );
  if (destination == null || !context.mounted) {
    return;
  }
  await _run(context, () async {
    await AppScope.of(context).duplicateEntry(
      file,
      destinationPath: destination.path,
      destinationFolderId: destination.parentFolderId,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.copyCreated)));
    }
  });
}

Future<void> _delete(BuildContext context, OrganessoniumFile file) async {
  final strings = AppStrings.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(strings.moveToTrashAction),
      content: Text(strings.trashConfirmation(1)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(strings.moveToTrashAction),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) {
    return;
  }
  await _run(context, () async => AppScope.of(context).deleteEntries([file]));
}

Future<void> confirmPermanentDeletion(
  BuildContext context,
  List<OrganessoniumFile> entries, {
  String? actionLabel,
  VoidCallback? onQueued,
}) async {
  final strings = AppStrings.of(context);
  final state = AppScope.read(context);
  final label = actionLabel ?? strings.permanentlyDelete;
  late final preparation = state.preparePermanentDeletion(entries);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => FutureBuilder(
      future: preparation,
      builder: (context, plan) => AlertDialog(
        title: Text(label),
        content: Text(
          plan.hasError
              ? localizedError(plan.error, strings)
              : strings.permanentDeletionConfirmation(entries.length),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: plan.hasData
                ? () => Navigator.pop(dialogContext, true)
                : null,
            child: Text(label),
          ),
        ],
      ),
    ),
  );
  if (confirmed == true && context.mounted) {
    await _run(context, () async {
      await state.permanentlyDeleteEntries(
        entries,
        approval: await preparation,
      );
      if (context.mounted) onQueued?.call();
    });
  }
}

Future<void> _showTrashActionSheet(
  BuildContext context,
  OrganessoniumFile file, {
  VoidCallback? onOpenFolder,
}) {
  final strings = AppStrings.of(context);
  final state = AppScope.read(context);
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(
              iconForFile(file).icon,
              color: iconForFile(file).color,
            ),
            title: Text(file.name, maxLines: 2),
          ),
          const Divider(),
          if (file.isFolder && onOpenFolder != null)
            ListTile(
              leading: const Icon(Symbols.folder_open_rounded),
              title: Text(strings.openFolder),
              onTap: () {
                Navigator.pop(sheetContext);
                onOpenFolder();
              },
            ),
          ListTile(
            leading: const Icon(Symbols.restore_from_trash_rounded),
            title: Text(strings.restore),
            subtitle: file.parentFolderId == organessoniumTrashFolderId
                ? null
                : Text(strings.restoreParentFirst),
            enabled: file.parentFolderId == organessoniumTrashFolderId,
            onTap: () {
              Navigator.pop(sheetContext);
              _run(context, () async {
                await state.restoreEntries([file]);
              });
            },
          ),
          ListTile(
            leading: const Icon(Symbols.delete_forever_rounded),
            title: Text(strings.permanentlyDelete),
            onTap: () {
              Navigator.pop(sheetContext);
              confirmPermanentDeletion(context, [file]);
            },
          ),
        ],
      ),
    ),
  );
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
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
