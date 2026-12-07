import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/file_sort.dart';
import '../../models/organessonium_file.dart';
import '../../state/app_state.dart';
import '../../utils/app_motion.dart';
import '../preview/preview_screen.dart';
import '../files/file_selection_controller.dart';
import '../widgets/empty_state.dart';
import '../widgets/drive_refresh_indicator.dart';
import '../widgets/file_action_sheet.dart';
import '../widgets/file_item_card.dart';
import '../widgets/file_item_tile.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({
    this.onOpenFolder,
    this.selectionController,
    this.isActive = true,
    this.contentTopPadding = 0,
    super.key,
  });

  final ValueChanged<OrganessoniumFile>? onOpenFolder;
  final FileSelectionController? selectionController;
  final bool isActive;
  final double contentTopPadding;

  @override
  State<FavoritesScreen> createState() => FavoritesScreenState();
}

enum _FavoritesViewStatus { loading, loaded, error }

class FavoritesScreenState extends State<FavoritesScreen>
    with AutomaticKeepAliveClientMixin<FavoritesScreen> {
  AppState? _state;
  Future<List<OrganessoniumFile>>? _loadTask;
  List<OrganessoniumFile> _items = const [];
  List<OrganessoniumFile>? _projectedSource;
  FileSortField? _projectedSort;
  List<OrganessoniumFile> _projectedItems = const [];
  Object? _error;
  _FavoritesViewStatus _status = _FavoritesViewStatus.loading;
  bool _pullRefreshing = false;
  int _observedRevision = -1;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _scrollViewportKey = GlobalKey();
  final Map<String, GlobalKey> _itemKeys = <String, GlobalKey>{};
  List<String> _orderedItemIds = const <String>[];
  Set<String> _projectedIds = const <String>{};
  int? _trackedPointer;
  Offset? _trackedPointerPosition;
  String? _dragSelectionAnchorId;
  String? _lastDragTargetId;
  bool _dragSelectionActive = false;
  bool _dragSelectionFrameScheduled = false;
  bool _dragAutoScrollFrameScheduled = false;
  double _dragAutoScrollStep = 0;

  @override
  bool get wantKeepAlive => true;

  List<OrganessoniumFile> get visibleItems => _sortedItems();

  Iterable<String> get visibleItemIds => visibleItems.map((item) => item.id);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.favorites);
    if (!identical(_state, state) ||
        state.favoritesRevision != _observedRevision) {
      _state = state;
      _loadFavorites(state);
    }
  }

  void _loadFavorites(AppState state) {
    _observedRevision = state.favoritesRevision;
    if (_items.isEmpty) _status = _FavoritesViewStatus.loading;
    _error = null;
    final task = state.loadFavoriteSerial();
    _loadTask = task;
    unawaited(_resolveLoad(task));
  }

  Future<void> _resolveLoad(Future<List<OrganessoniumFile>> task) async {
    try {
      final items = await task;
      if (!mounted || !identical(_loadTask, task)) {
        return;
      }
      setState(() {
        _items = List.unmodifiable(items);
        _status = _FavoritesViewStatus.loaded;
        _error = null;
      });
    } catch (error) {
      if (!mounted || !identical(_loadTask, task)) {
        return;
      }
      setState(() {
        if (_items.isEmpty) _status = _FavoritesViewStatus.error;
        _error = error;
      });
    }
  }

  Future<void> _refresh() async {
    final state = _state ?? AppScope.read(context);
    if (!mounted || _pullRefreshing) {
      return;
    }
    setState(() {
      _pullRefreshing = true;
      _status = _FavoritesViewStatus.loading;
      _error = null;
    });
    Future<List<OrganessoniumFile>>? task;
    try {
      task = state.loadFavoriteSerial(refresh: true);
      _loadTask = task;
      final items = await task;
      if (!mounted || !identical(_loadTask, task)) return;
      _observedRevision = state.favoritesRevision;
      setState(() {
        _items = List.unmodifiable(items);
        _status = _FavoritesViewStatus.loaded;
      });
    } catch (error) {
      if (!mounted ||
          !identical(_state, state) ||
          (task != null && !identical(_loadTask, task))) {
        return;
      }
      setState(() {
        _status = _items.isEmpty
            ? _FavoritesViewStatus.error
            : _FavoritesViewStatus.loaded;
        _error = error;
      });
    } finally {
      if (mounted) setState(() => _pullRefreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = AppStrings.of(context);
    return DriveRefreshIndicator(
      onRefresh: _refresh,
      child: _buildBody(context, strings),
    );
  }

  @override
  void dispose() {
    _dragAutoScrollStep = 0;
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildBody(BuildContext context, AppLocalizations strings) {
    final status = _pullRefreshing && _status == _FavoritesViewStatus.loading
        ? _FavoritesViewStatus.loaded
        : _status;
    switch (status) {
      case _FavoritesViewStatus.loading:
        return _FavoritesScrollableFill(
          topPadding: widget.contentTopPadding,
          child: Center(child: AppMotion.progressIndicator(context, size: 44)),
        );
      case _FavoritesViewStatus.error:
        return _FavoritesScrollableFill(
          topPadding: widget.contentTopPadding,
          child: _FavoritesErrorState(
            message: _error == null
                ? strings.backupError
                : localizedError(_error, strings),
            onRetry: _refresh,
          ),
        );
      case _FavoritesViewStatus.loaded:
        final items = _sortedItems();
        if (items.isEmpty) {
          return _FavoritesScrollableFill(
            topPadding: widget.contentTopPadding,
            child: IllustratedEmptyState(
              key: const ValueKey('favorites-empty'),
              assetName: 'assets/images/empty_favorites.png',
              title: strings.noFavorites,
              message: strings.noFavoritesMessage,
              illustrationCenterOffset: -32,
            ),
          );
        }
        final renderedIds = _projectedIds;
        final selectionController = widget.selectionController;
        if (selectionController != null && widget.isActive) {
          final selectedIds = selectionController.selectedIds;
          if (!selectedIds.every(renderedIds.contains)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  widget.isActive &&
                  identical(renderedIds, _projectedIds)) {
                selectionController.retain(renderedIds);
              }
            });
          }
        }
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerEnd,
          onPointerCancel: _handlePointerEnd,
          child: _FavoritesItems(
            items: items,
            topPadding: widget.contentTopPadding + 4,
            scrollController: _scrollController,
            scrollViewportKey: _scrollViewportKey,
            itemKeyFor: _itemKeyFor,
            selectionController: selectionController,
            onSelectOnly: _selectOnly,
            onToggleSelected: _toggleSelected,
            onOpen: _openItem,
          ),
        );
    }
  }

  List<OrganessoniumFile> _sortedItems() {
    final field = _state?.sortField ?? FileSortField.name;
    if (identical(_projectedSource, _items) && _projectedSort == field) {
      return _projectedItems;
    }
    final items = List<OrganessoniumFile>.of(_items);
    items.sort((a, b) {
      if (a.isFolder != b.isFolder) {
        return a.isFolder ? -1 : 1;
      }
      return switch (field) {
        FileSortField.name => a.name.toLowerCase().compareTo(
          b.name.toLowerCase(),
        ),
        FileSortField.date => b.uploadedAt.compareTo(a.uploadedAt),
        FileSortField.size => b.sizeBytes.compareTo(a.sizeBytes),
        FileSortField.type => a.extension.compareTo(b.extension),
      };
    });
    _projectedSource = _items;
    _projectedSort = field;
    _projectedItems = List.unmodifiable(items);
    _orderedItemIds = items.map((item) => item.id).toList(growable: false);
    _projectedIds = Set.unmodifiable(_orderedItemIds);
    _itemKeys.removeWhere((id, _) => !_projectedIds.contains(id));
    return _projectedItems;
  }

  void _selectOnly(OrganessoniumFile file) {
    final selectionController = widget.selectionController;
    if (selectionController == null) {
      return;
    }
    _dragSelectionAnchorId = file.id;
    _lastDragTargetId = null;
    _dragSelectionActive = _trackedPointer != null;
    selectionController.selectOnly(file.id);
    final position = _trackedPointerPosition;
    if (_dragSelectionActive && position != null) {
      _updateDragSelection(position);
      _updateDragAutoScroll(position);
    }
  }

  void _toggleSelected(OrganessoniumFile file) {
    widget.selectionController?.toggle(file.id);
  }

  GlobalKey _itemKeyFor(String id) => _itemKeys.putIfAbsent(
    id,
    () => GlobalKey(debugLabel: 'favorite-item-$id'),
  );

  void _handlePointerDown(PointerDownEvent event) {
    if (_trackedPointer != null) {
      return;
    }
    _trackedPointer = event.pointer;
    _trackedPointerPosition = event.position;
    _dragSelectionActive = false;
    _dragSelectionAnchorId = null;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _trackedPointer) {
      return;
    }
    _trackedPointerPosition = event.position;
    if (!_dragSelectionActive) {
      return;
    }
    _updateDragSelection(event.position);
    _updateDragAutoScroll(event.position);
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _trackedPointer) {
      return;
    }
    _trackedPointer = null;
    _trackedPointerPosition = null;
    _dragSelectionAnchorId = null;
    _lastDragTargetId = null;
    _dragSelectionActive = false;
    _stopDragAutoScroll();
  }

  void _updateDragSelection(Offset globalPosition) {
    final anchorId = _dragSelectionAnchorId;
    final selectionController = widget.selectionController;
    if (anchorId == null || selectionController == null) {
      return;
    }
    String? targetId;
    for (final entry in _itemKeys.entries) {
      final id = entry.key;
      final itemContext = entry.value.currentContext;
      final renderObject = itemContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.attached) {
        continue;
      }
      final bounds =
          renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (!bounds.contains(globalPosition)) {
        continue;
      }
      targetId = id;
      break;
    }
    final target = targetId;
    if (target == null) {
      _lastDragTargetId = null;
      return;
    }
    if (_lastDragTargetId == target) {
      return;
    }
    _lastDragTargetId = target;
    selectionController.selectRange(
      _orderedItemIds,
      anchorId: anchorId,
      targetId: target,
    );
  }

  void _updateDragAutoScroll(Offset globalPosition) {
    final renderObject = _scrollViewportKey.currentContext?.findRenderObject();
    if (!_dragSelectionActive ||
        !_scrollController.hasClients ||
        renderObject is! RenderBox ||
        !renderObject.attached) {
      _stopDragAutoScroll();
      return;
    }
    final localPosition = renderObject.globalToLocal(globalPosition);
    const edgeExtent = 96.0;
    const topEdge = 56.0;
    final bottomEdge = renderObject.size.height - edgeExtent;
    double step = 0;
    if (localPosition.dy < topEdge) {
      final intensity = ((topEdge - localPosition.dy) / edgeExtent)
          .clamp(0.0, 1.0)
          .toDouble();
      step = -(4.0 + 8.0 * intensity * intensity);
    } else if (localPosition.dy > bottomEdge) {
      final intensity = ((localPosition.dy - bottomEdge) / edgeExtent)
          .clamp(0.0, 1.0)
          .toDouble();
      step = 4.0 + 8.0 * intensity * intensity;
    }
    if (step == 0) {
      _stopDragAutoScroll();
      return;
    }
    _dragAutoScrollStep = step;
    _scheduleDragAutoScrollFrame();
  }

  void _scheduleDragAutoScrollFrame() {
    if (_dragAutoScrollFrameScheduled) {
      return;
    }
    _dragAutoScrollFrameScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _dragAutoScrollFrameScheduled = false;
      if (!mounted || !_dragSelectionActive || _dragAutoScrollStep == 0) {
        return;
      }
      _tickDragAutoScroll();
      if (mounted && _dragSelectionActive && _dragAutoScrollStep != 0) {
        _scheduleDragAutoScrollFrame();
      }
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _tickDragAutoScroll() {
    if (!mounted || !_dragSelectionActive || !_scrollController.hasClients) {
      _stopDragAutoScroll();
      return;
    }
    final position = _scrollController.position;
    final next = (position.pixels + _dragAutoScrollStep)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (next == position.pixels) {
      _stopDragAutoScroll();
      return;
    }
    _scrollController.jumpTo(next);
    _scheduleDragSelectionUpdate();
  }

  void _scheduleDragSelectionUpdate() {
    if (_dragSelectionFrameScheduled) {
      return;
    }
    _dragSelectionFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dragSelectionFrameScheduled = false;
      final pointerPosition = _trackedPointerPosition;
      if (mounted && _dragSelectionActive && pointerPosition != null) {
        _updateDragSelection(pointerPosition);
      }
    });
  }

  void _stopDragAutoScroll() {
    _dragAutoScrollStep = 0;
  }

  void _openItem(OrganessoniumFile item, List<OrganessoniumFile> items) {
    if (item.isFolder) {
      final callback = widget.onOpenFolder;
      if (callback != null) {
        callback(item);
      } else {
        (_state ?? AppScope.read(context)).openFolder(item);
      }
      return;
    }
    Navigator.of(context).push(previewRoute(file: item, files: items));
  }
}

class _FavoritesItems extends StatelessWidget {
  const _FavoritesItems({
    required this.items,
    required this.topPadding,
    required this.scrollController,
    required this.scrollViewportKey,
    required this.itemKeyFor,
    required this.selectionController,
    required this.onSelectOnly,
    required this.onToggleSelected,
    required this.onOpen,
  });

  final List<OrganessoniumFile> items;
  final double topPadding;
  final ScrollController scrollController;
  final GlobalKey scrollViewportKey;
  final GlobalKey Function(String id) itemKeyFor;
  final FileSelectionController? selectionController;
  final ValueChanged<OrganessoniumFile> onSelectOnly;
  final ValueChanged<OrganessoniumFile> onToggleSelected;
  final void Function(OrganessoniumFile item, List<OrganessoniumFile> items)
  onOpen;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, AppAspect.fileLayout);
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.width >= 700;
    final tablet = size.shortestSide >= 600;
    if (state.viewMode == FileViewMode.list) {
      return ListView.separated(
        key: scrollViewportKey,
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20, topPadding, 20, landscape ? 28 : 24),
        itemCount: items.length,
        separatorBuilder: (context, index) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = items[index];
          return FileItemTile(
            key: itemKeyFor(item.id),
            file: item,
            selectionController: selectionController,
            onToggleSelected: selectionController == null
                ? null
                : () => onToggleSelected(item),
            onLongPress: selectionController == null
                ? null
                : () => onSelectOnly(item),
            onOpen: () => onOpen(item, items),
            onMore: () => showFileActionSheet(
              context,
              item,
              onOpenFolder: item.isFolder ? () => onOpen(item, items) : null,
            ),
          );
        },
      );
    }

    final gridDelegate = landscape || tablet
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
          );
    return GridView.builder(
      key: scrollViewportKey,
      controller: scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        landscape ? 24 : 20,
        topPadding,
        landscape ? 24 : 20,
        landscape ? 28 : 24,
      ),
      gridDelegate: gridDelegate,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return FileItemCard(
          key: itemKeyFor(item.id),
          file: item,
          selectionController: selectionController,
          onToggleSelected: selectionController == null
              ? null
              : () => onToggleSelected(item),
          onLongPress: selectionController == null
              ? null
              : () => onSelectOnly(item),
          onOpen: () => onOpen(item, items),
          onMore: () => showFileActionSheet(
            context,
            item,
            onOpenFolder: item.isFolder ? () => onOpen(item, items) : null,
          ),
        );
      },
    );
  }
}

class _FavoritesScrollableFill extends StatelessWidget {
  const _FavoritesScrollableFill({
    required this.child,
    required this.topPadding,
  });

  final Widget child;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: constraints.maxHeight,
            child: Padding(
              padding: EdgeInsets.only(top: topPadding),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoritesErrorState extends StatelessWidget {
  const _FavoritesErrorState({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 56, color: colorScheme.error),
              const SizedBox(height: 16),
              Text(
                strings.backupError,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: () => unawaited(onRetry()),
                icon: const Icon(Icons.autorenew),
                label: Text(strings.retry),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
