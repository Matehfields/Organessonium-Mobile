import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/file_sort.dart';
import '../../models/organessonium_file.dart';
import '../../models/trash_metadata.dart';
import '../../state/app_state.dart';
import '../../utils/app_motion.dart';
import '../../utils/path_rules.dart';
import '../files/file_selection_controller.dart';
import '../preview/preview_screen.dart';
import '../widgets/drive_refresh_indicator.dart';
import '../widgets/file_action_sheet.dart';
import '../widgets/file_item_card.dart';
import '../widgets/file_item_tile.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  final _selection = FileSelectionController();
  int? _pointer;
  Offset? _pointerPosition;
  String? _anchorId;
  RenderBox? _dragViewport;
  EdgeDraggingAutoScroller? _autoScroller;
  List<String> _orderedIds = const [];
  final _navigation = <({String id, String path, String title})>[
    (id: organessoniumTrashFolderId, path: organessoniumTrashPath, title: ''),
  ];
  AppState? _state;
  int _revision = -1;
  int _loadGeneration = 0;
  List<OrganessoniumFile> _items = const [];
  Iterable<OrganessoniumFile> get _visibleItems =>
      _items.where((file) => !_state!.isPendingPermanentDeletion(file.id));
  bool _loading = true;
  bool _working = false;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.trash);
    if (!identical(state, _state) || state.trashRevision != _revision) {
      _state = state;
      _revision = state.trashRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_load());
        }
      });
    }
  }

  Future<void> _load({bool refresh = false}) async {
    final generation = ++_loadGeneration;
    final folder = _navigation.last;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await _state!.loadTrashContents(
        folderId: folder.id,
        folderPath: folder.path,
        refresh: refresh,
      );
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _items = items;
        _selection.retain(_visibleItems.map((item) => item.id));
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _open(OrganessoniumFile file) {
    if (file.isFolder) {
      _endSelectionDrag();
      _selection.clear();
      _navigation.add((
        id: file.id,
        path: PathRules.childPath(parentPath: file.path, childName: file.name),
        title: file.name,
      ));
      _items = const [];
      unawaited(_load());
    } else {
      Navigator.push(
        context,
        previewRoute(
          file: file,
          files: _items.where((file) => file.isFile).toList(),
          readOnly: true,
        ),
      );
    }
  }

  void _back() {
    _endSelectionDrag();
    if (_selection.active) {
      _selection.clear();
      return;
    }
    if (_navigation.length == 1) {
      Navigator.pop(context);
      return;
    }
    _navigation.removeLast();
    _items = const [];
    unawaited(_load());
  }

  Future<void> _restoreSelected() async {
    final entries = _items
        .where((file) => _selection.contains(file.id))
        .toList();
    setState(() => _working = true);
    try {
      await _state!.restoreEntries(entries);
      _selection.clear();
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(localizedError(error, AppStrings.of(context))),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _working = false);
      }
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _working) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.f5) {
      unawaited(_load(refresh: true));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.delete && _selection.active) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        unawaited(
          _delete(_visibleItems.where((file) => _selection.contains(file.id))),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.of(context).alreadyInTrash)),
        );
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _delete(
    Iterable<OrganessoniumFile> files, {
    String? actionLabel,
  }) async {
    final entries = files.toList();
    if (entries.isEmpty) return;
    _endSelectionDrag();
    await confirmPermanentDeletion(
      context,
      entries,
      actionLabel: actionLabel,
      onQueued: () => _selection.retain(_visibleItems.map((item) => item.id)),
    );
  }

  void _startSelectionDrag(String id, BuildContext itemContext) {
    _selection.selectOnly(id);
    final scrollable = Scrollable.maybeOf(itemContext);
    final viewport = RenderAbstractViewport.maybeOf(
      itemContext.findRenderObject(),
    );
    if (_pointerPosition == null ||
        scrollable == null ||
        viewport is! RenderBox) {
      return;
    }
    _anchorId = id;
    _dragViewport = viewport as RenderBox;
    _autoScroller = EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: 16,
      onScrollViewScrolled: _updateDragRange,
    );
    _updateDragRange();
  }

  void _updateDragRange() {
    final viewport = _dragViewport;
    final pointer = _pointerPosition;
    final anchor = _anchorId;
    if (viewport == null ||
        pointer == null ||
        anchor == null ||
        !viewport.attached ||
        !viewport.hasSize) {
      return;
    }
    final local = viewport.globalToLocal(pointer);
    final hit = BoxHitTestResult();
    viewport.hitTest(
      hit,
      position: Offset(
        local.dx.clamp(0.0, viewport.size.width - 1),
        local.dy.clamp(0.0, viewport.size.height - 1),
      ),
    );
    for (final entry in hit.path) {
      if (entry.target case RenderMetaData(metaData: final String id)) {
        _selection.selectRange(_orderedIds, anchorId: anchor, targetId: id);
        break;
      }
    }
    final edge = (viewport.size.height / 4).clamp(0.0, 52.0);
    _autoScroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(center: pointer, width: 1, height: edge * 2),
    );
  }

  void _endSelectionDrag() {
    _autoScroller?.stopAutoScroll();
    _autoScroller = null;
    _dragViewport = null;
    _anchorId = null;
    _pointer = null;
    _pointerPosition = null;
  }

  @override
  void dispose() {
    _endSelectionDrag();
    _loadGeneration++;
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final state = AppScope.watch(context, AppAspect.fileLayout);
    return AnimatedBuilder(
      animation: _selection,
      child: Listener(
        onPointerDown: (event) {
          if (_pointer != null) return;
          _pointer = event.pointer;
          _pointerPosition = event.position;
        },
        onPointerMove: (event) {
          if (_pointer != event.pointer) return;
          _pointerPosition = event.position;
          _updateDragRange();
        },
        onPointerUp: (event) {
          if (_pointer == event.pointer) _endSelectionDrag();
        },
        onPointerCancel: (event) {
          if (_pointer == event.pointer) _endSelectionDrag();
        },
        child: DriveRefreshIndicator(
          onRefresh: () => _load(refresh: true),
          child: _body(context),
        ),
      ),
      builder: (context, child) => PopScope(
        canPop: _navigation.length == 1 && !_selection.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_working) {
            _back();
          }
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _key,
          child: Scaffold(
            appBar: AppBar(
              key: ValueKey(_loading),
              leading: IconButton(
                onPressed: _working ? null : _back,
                icon: Icon(_selection.active ? Icons.close : Icons.arrow_back),
              ),
              title: Text(
                _selection.active
                    ? strings.selectedCount(_selection.count)
                    : _navigation.length == 1
                    ? strings.trash
                    : _navigation.last.title,
              ),
              actions: [
                if (_selection.active)
                  IconButton(
                    tooltip: strings.selectAll,
                    icon: const Icon(Icons.select_all),
                    onPressed: () => _selection.selectAll(
                      _visibleItems.map((file) => file.id),
                    ),
                  )
                else ...[
                  if (_navigation.length == 1 && _visibleItems.isNotEmpty)
                    IconButton(
                      tooltip: strings.emptyTrashAction,
                      onPressed: _working || _loading
                          ? null
                          : () => _delete(
                              _visibleItems,
                              actionLabel: strings.emptyTrashAction,
                            ),
                      icon: const Icon(Symbols.delete_forever_rounded),
                    ),
                  IconButton(
                    tooltip: state.viewMode == FileViewMode.grid
                        ? strings.list
                        : strings.grid,
                    icon: Icon(
                      state.viewMode == FileViewMode.grid
                          ? Icons.view_list_outlined
                          : Icons.grid_view,
                    ),
                    onPressed: () => state.setViewMode(
                      state.viewMode == FileViewMode.grid
                          ? FileViewMode.list
                          : FileViewMode.grid,
                    ),
                  ),
                ],
              ],
            ),
            body: child,
            bottomNavigationBar: _selection.active
                ? SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton.icon(
                              onPressed: _working || _navigation.length != 1
                                  ? null
                                  : _restoreSelected,
                              icon: const Icon(
                                Symbols.restore_from_trash_rounded,
                              ),
                              label: Text(strings.restore),
                            ),
                          ),
                          Expanded(
                            child: TextButton.icon(
                              onPressed: _working
                                  ? null
                                  : () => _delete(
                                      _visibleItems.where(
                                        (file) => _selection.contains(file.id),
                                      ),
                                    ),
                              icon: const Icon(Symbols.delete_forever_rounded),
                              label: Text(strings.permanentlyDelete),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  Widget _fill(Widget child) => CustomScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
  );

  Widget _body(BuildContext context) {
    final state = _state!;
    final strings = AppStrings.of(context);
    if (_loading && _items.isEmpty) {
      return _fill(
        Center(child: AppMotion.progressIndicator(context, size: 44)),
      );
    }
    if (_error != null) {
      return _fill(
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(localizedError(_error, AppStrings.of(context))),
                TextButton(
                  onPressed: () => _load(),
                  child: Text(strings.retry),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final items = _visibleItems.toList();
    if (items.isEmpty) {
      return _fill(
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Symbols.delete_rounded, size: 64),
              const SizedBox(height: 16),
              Text(strings.trashEmpty),
            ],
          ),
        ),
      );
    }
    items.sort((a, b) {
      if (a.isFolder != b.isFolder) {
        return a.isFolder ? -1 : 1;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    _orderedIds = [for (final file in items) file.id];
    Widget item(BuildContext itemContext, int index, bool grid) {
      final file = items[index];
      void more() => showFileActionSheet(
        context,
        file,
        onOpenFolder: file.isFolder ? () => _open(file) : null,
      );
      return MetaData(
        key: ValueKey(file.id),
        metaData: file.id,
        behavior: HitTestBehavior.translucent,
        child: grid
            ? FileItemCard(
                key: ValueKey(file.id),
                file: file,
                onOpen: () => _open(file),
                onMore: more,
                selectionController: _selection,
                allowLongPressInSelection: true,
                onToggleSelected: () => _selection.toggle(file.id),
                onLongPress: () => _startSelectionDrag(file.id, itemContext),
              )
            : FileItemTile(
                key: ValueKey(file.id),
                file: file,
                onOpen: () => _open(file),
                onMore: more,
                selectionController: _selection,
                allowLongPressInSelection: true,
                onToggleSelected: () => _selection.toggle(file.id),
                onLongPress: () => _startSelectionDrag(file.id, itemContext),
              ),
      );
    }

    if (state.viewMode == FileViewMode.list) {
      return ListView.separated(
        key: ValueKey(_navigation.last.id),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        itemBuilder: (context, i) => item(context, i, false),
        separatorBuilder: (_, i) => const Divider(height: 1),
      );
    }
    final size = MediaQuery.sizeOf(context);
    final tablet = size.shortestSide >= 600;
    final landscape = size.width > size.height;
    return GridView.builder(
      key: ValueKey(_navigation.last.id),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      gridDelegate: landscape || tablet
          ? SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: landscape ? 180 : 260,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 1,
            )
          : const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 1,
            ),
      itemCount: items.length,
      itemBuilder: (context, i) => item(context, i, true),
    );
  }
}
