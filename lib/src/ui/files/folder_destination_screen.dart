import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/file_sort.dart';
import '../../models/organessonium_file.dart';
import '../../services/crypto/metadata_codec.dart';
import '../../utils/path_rules.dart';
import '../search/search_screen.dart';
import '../widgets/file_item_card.dart';
import '../widgets/file_item_tile.dart';

enum FolderDestinationAction { move, copy, upload }

class FolderDestinationResult {
  const FolderDestinationResult({
    required this.path,
    required this.parentFolderId,
  });
  final String path;
  final String parentFolderId;
}

class FolderDestinationScreen extends StatefulWidget {
  const FolderDestinationScreen({
    super.key,
    required this.action,
    required this.entries,
  });
  final FolderDestinationAction action;
  final List<OrganessoniumFile> entries;
  @override
  State<FolderDestinationScreen> createState() =>
      _FolderDestinationScreenState();
}

class _FolderDestinationScreenState extends State<FolderDestinationScreen> {
  String _path = '/';
  String _parentFolderId = 'root';
  bool _loading = false;
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  String _sortLabel(AppLocalizations strings, FileSortField field) =>
      switch (field) {
        FileSortField.name => strings.name,
        FileSortField.date => strings.date,
        FileSortField.size => strings.size,
        FileSortField.type => strings.type,
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, AppAspect.catalog);
    AppScope.watch(context, AppAspect.fileLayout);
    final strings = AppStrings.of(context);
    final atRoot = _path == '/';
    final actionLabel = switch (widget.action) {
      FolderDestinationAction.upload => 'Upload',
      FolderDestinationAction.move => strings.move,
      FolderDestinationAction.copy => strings.copy,
    };
    final items = state.files
        .where(
          (entry) =>
              entry.parentFolderId == _parentFolderId &&
              !state.isInTrash(entry),
        )
        .toList();
    items.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return switch (state.sortField) {
        FileSortField.name => a.name.toLowerCase().compareTo(
          b.name.toLowerCase(),
        ),
        FileSortField.date => b.uploadedAt.compareTo(a.uploadedAt),
        FileSortField.size => b.sizeBytes.compareTo(a.sizeBytes),
        FileSortField.type => a.extension.compareTo(b.extension),
      };
    });
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.width >= 700;
    final tablet = size.shortestSide >= 600;
    final grid = state.viewMode == FileViewMode.grid;
    return PopScope(
      canPop: atRoot,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_loading) _goToParent();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: atRoot ? strings.cancel : strings.back,
            onPressed: _loading
                ? null
                : atRoot
                ? () => Navigator.pop(context)
                : _goToParent,
            icon: Icon(atRoot ? Icons.close : Icons.arrow_back),
          ),
          title: Text(
            atRoot
                ? strings.selectDestination
                : PathRules.breadcrumbs(_path).last,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (atRoot)
              IconButton(
                tooltip: strings.search,
                onPressed: _loading ? null : _search,
                icon: const Icon(Icons.search),
              ),
            IconButton(
              tooltip: strings.createFolder,
              onPressed: _loading ? null : _createFolder,
              icon: const Icon(Icons.create_new_folder_outlined),
            ),
          ],
        ),
        bottomNavigationBar: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(strings.cancel),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: _loading
                        ? null
                        : () => Navigator.pop(
                            context,
                            FolderDestinationResult(
                              path: _path,
                              parentFolderId: _parentFolderId,
                            ),
                          ),
                    child: Text(actionLabel),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    PopupMenuButton<FileSortField>(
                      tooltip: strings.sort,
                      initialValue: state.sortField,
                      onSelected: state.setSortField,
                      itemBuilder: (_) => FileSortField.values
                          .map(
                            (field) => PopupMenuItem(
                              value: field,
                              child: Text(_sortLabel(strings, field)),
                            ),
                          )
                          .toList(),
                      child: Row(
                        children: [
                          Text(
                            _sortLabel(strings, state.sortField),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 4),
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.secondaryContainer,
                            child: Icon(
                              state.sortField == FileSortField.name
                                  ? Icons.arrow_upward
                                  : Icons.sort,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    IconButton.filledTonal(
                      tooltip: grid ? strings.list : strings.grid,
                      onPressed: () => state.setViewMode(
                        grid ? FileViewMode.list : FileViewMode.grid,
                      ),
                      icon: Icon(grid ? Icons.view_list : Icons.grid_view),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : items.isEmpty
                    ? Center(child: Text(strings.noFiles))
                    : CustomScrollView(
                        controller: _scrollController,
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              landscape ? 24 : 20,
                              0,
                              landscape ? 24 : 20,
                              24,
                            ),
                            sliver: grid
                                ? SliverGrid(
                                    gridDelegate: landscape || tablet
                                        ? SliverGridDelegateWithMaxCrossAxisExtent(
                                            maxCrossAxisExtent: landscape
                                                ? 180
                                                : 260,
                                            mainAxisSpacing: 16,
                                            crossAxisSpacing: 16,
                                          )
                                        : const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisSpacing: 16,
                                            crossAxisSpacing: 16,
                                          ),
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) =>
                                          _item(items[index], true),
                                      childCount: items.length,
                                      addAutomaticKeepAlives: false,
                                    ),
                                  )
                                : SliverList(
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) =>
                                          _item(items[index], false),
                                      childCount: items.length,
                                      addAutomaticKeepAlives: false,
                                    ),
                                  ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(OrganessoniumFile file, bool grid) {
    final enabled = file.isFolder && _isAllowedDestination(file);
    return Semantics(
      enabled: enabled,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: grid
              ? FileItemCard(
                  file: file,
                  onOpen: () => _open(file),
                  onMore: () {},
                  showMore: false,
                )
              : FileItemTile(
                  file: file,
                  onOpen: () => _open(file),
                  onMore: () {},
                  showMore: false,
                ),
        ),
      ),
    );
  }

  bool _isAllowedDestination(OrganessoniumFile candidate) {
    final candidatePath = candidate.isFolder
        ? PathRules.childPath(
            parentPath: candidate.path,
            childName: candidate.name,
          )
        : candidate.path;
    for (final entry in widget.entries.where((entry) => entry.isFolder)) {
      final sourcePath = PathRules.childPath(
        parentPath: entry.path,
        childName: entry.name,
      );
      if (entry.id == candidate.id ||
          candidatePath == sourcePath ||
          PathRules.isInside(candidatePath, sourcePath)) {
        return false;
      }
    }
    return true;
  }

  Future<void> _search() async {
    final result = await Navigator.of(context).push<OrganessoniumFile>(
      MaterialPageRoute(
        builder: (searchContext) => SearchScreen(
          includeResult: _isAllowedDestination,
          onSelectDestination: (file) => Navigator.pop(searchContext, file),
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (result.isFolder) {
      await _open(result);
    } else {
      await _navigate(result.path, result.parentFolderId);
    }
  }

  Future<void> _open(OrganessoniumFile folder) => _navigate(
    PathRules.childPath(parentPath: folder.path, childName: folder.name),
    folder.id,
  );

  Future<void> _navigate(String path, String folderId) async {
    setState(() => _loading = true);
    try {
      final loaded = await AppScope.read(
        context,
      ).loadFolderContents(folderId: folderId, folderPath: path);
      if (!mounted) return;
      if (loaded) {
        setState(() {
          _path = path;
          _parentFolderId = folderId;
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.of(context).syncWillRetry)),
        );
      }
    } on MetadataCodecException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(localizedError(error, AppStrings.of(context))),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _goToParent() {
    final parentPath = PathRules.parentOf(_path);
    final parent = AppScope.read(context).files
        .where(
          (entry) =>
              entry.isFolder &&
              PathRules.childPath(
                    parentPath: entry.path,
                    childName: entry.name,
                  ) ==
                  parentPath,
        )
        .firstOrNull;
    _navigate(parentPath, parent?.id ?? 'root');
  }

  Future<void> _createFolder() async {
    final strings = AppStrings.of(context);
    var draftName = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(strings.createFolder),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(labelText: strings.name),
          onChanged: (value) => draftName = value,
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, draftName),
            child: Text(strings.create),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() => _loading = true);
    try {
      await AppScope.read(context).createFolderAt(
        name.trim(),
        parentPath: _path,
        parentFolderId: _parentFolderId,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(localizedError(error, AppStrings.of(context))),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}
