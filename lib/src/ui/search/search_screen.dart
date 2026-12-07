import 'dart:async';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../models/file_sort.dart';
import '../../models/organessonium_file.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_motion.dart';
import '../preview/preview_screen.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_action_sheet.dart';
import '../widgets/file_item_tile.dart';

Route<void> searchRoute(BuildContext context) {
  final transitionDuration = AppMotion.duration(
    context,
    const Duration(milliseconds: 280),
  );
  return PageRouteBuilder<void>(
    transitionDuration: transitionDuration,
    reverseTransitionDuration: AppMotion.duration(
      context,
      const Duration(milliseconds: 220),
    ),
    pageBuilder: (context, animation, secondaryAnimation) =>
        const SearchScreen(),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (transitionDuration == Duration.zero) {
        return child;
      }
      return FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: const Interval(0.18, 1, curve: Curves.easeOutCubic),
          reverseCurve: Curves.easeInCubic,
        ),
        child: child,
      );
    },
  );
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.onSelectDestination, this.includeResult});

  final ValueChanged<OrganessoniumFile>? onSelectDestination;
  final bool Function(OrganessoniumFile)? includeResult;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  Animation<double>? _routeAnimation;
  AnimationStatusListener? _routeStatusListener;
  bool _focusScheduled = false;
  FileSortField _sortField = FileSortField.date;
  AppState? _state;
  List<OrganessoniumFile> _entries = const [];
  Timer? _catalogRefresh;
  bool _complete = false;
  int _searchGeneration = 0;
  bool _searching = false;
  Object? _searchError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.identity);
    if (!identical(state, _state)) {
      _state?.searchCatalogRevision.removeListener(_onCatalogChanged);
      _state = state;
      state.searchCatalogRevision.addListener(_onCatalogChanged);
      _sortField = state.sortField;
      _onCatalogChanged();
    }
    if (!_focusScheduled) {
      _focusScheduled = true;
      _routeAnimation = ModalRoute.of(context)?.animation;
      final animation = _routeAnimation;
      if (animation == null || animation.status == AnimationStatus.completed) {
        _requestFocus();
      } else {
        _routeStatusListener = (status) {
          if (status != AnimationStatus.completed) {
            return;
          }
          animation.removeStatusListener(_routeStatusListener!);
          _routeStatusListener = null;
          _requestFocus();
        };
        animation.addStatusListener(_routeStatusListener!);
      }
    }
  }

  @override
  void dispose() {
    _catalogRefresh?.cancel();
    _state?.searchCatalogRevision.removeListener(_onCatalogChanged);
    final listener = _routeStatusListener;
    if (listener != null) {
      _routeAnimation?.removeStatusListener(listener);
    }
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _requestFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  void _onQueryChanged(String value) {
    _catalogRefresh?.cancel();
    final generation = ++_searchGeneration;
    final query = value.trim();
    setState(() {
      _entries = const [];
      _complete = false;
      _searchError = null;
      _searching = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    unawaited(_loadEntries(query, generation));
  }

  void _onCatalogChanged() {
    if (_controller.text.trim().isEmpty || _catalogRefresh?.isActive == true) {
      return;
    }
    _catalogRefresh = Timer(Duration.zero, () {
      if (mounted) {
        unawaited(_loadEntries(_controller.text.trim(), ++_searchGeneration));
      }
    });
  }

  Future<void> _loadEntries(String query, int generation) async {
    try {
      final result = await _state!.queryLibrary(
        query,
        shouldCancel: () => !mounted || generation != _searchGeneration,
      );
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _entries = result.entries;
          _complete = result.complete;
          _searchError = null;
          _searching = false;
        });
      }
    } catch (error) {
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _searchError = error;
          _searching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final strings = AppStrings.of(context);
    final query = _controller.text.trim().toLowerCase();
    final results = query.isEmpty ? <OrganessoniumFile>[] : _results(_entries);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              children: [
                _SearchTopBar(
                  controller: _controller,
                  focusNode: _focusNode,
                  onChanged: _onQueryChanged,
                ),
                _SortFilters(
                  selected: _sortField,
                  onSelected: (value) {
                    setState(() => _sortField = value);
                    state.setSortField(value);
                  },
                ),
                if (_searching) const LinearProgressIndicator(minHeight: 2),
                if (_searchError != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      localizedError(_searchError, AppStrings.of(context)),
                    ),
                  ),
                if (query.isNotEmpty &&
                    !_searching &&
                    !_complete &&
                    _searchError == null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(strings.searchCoveragePartial),
                  ),
                Expanded(
                  child: query.isEmpty
                      ? const SizedBox.shrink()
                      : results.isEmpty &&
                            _complete &&
                            !_searching &&
                            _searchError == null
                      ? EmptyState(
                          icon: Icons.search_off,
                          title: strings.noResults,
                          message: strings.noResultsMessage,
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount: results.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final file = results[index];
                            return FileItemTile(
                              file: file,
                              showMore: widget.onSelectDestination == null,
                              onOpen: () => _open(context, file, results),
                              onMore: () => showFileActionSheet(context, file),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<OrganessoniumFile> _results(List<OrganessoniumFile> files) {
    final results = files
        .where((file) => widget.includeResult?.call(file) ?? true)
        .toList();
    results.sort(_compareFiles);
    return results;
  }

  int _compareFiles(OrganessoniumFile a, OrganessoniumFile b) {
    if (a.isFolder != b.isFolder) {
      return a.isFolder ? -1 : 1;
    }
    return switch (_sortField) {
      FileSortField.name => a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ),
      FileSortField.date => b.uploadedAt.compareTo(a.uploadedAt),
      FileSortField.size => b.sizeBytes.compareTo(a.sizeBytes),
      FileSortField.type => a.extension.compareTo(b.extension),
    };
  }

  void _open(
    BuildContext context,
    OrganessoniumFile file,
    List<OrganessoniumFile> results,
  ) {
    if (widget.onSelectDestination != null) {
      widget.onSelectDestination!(file);
      return;
    }
    final state = AppScope.read(context);
    if (file.isFolder) {
      state.openFolder(file);
      Navigator.pop(context);
      return;
    }
    Navigator.of(context).push(previewRoute(file: file, files: results));
  }
}

class _SearchTopBar extends StatelessWidget {
  const _SearchTopBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = AppStrings.of(context);
    final scheme = theme.colorScheme;
    final foreground = scheme.onSurfaceVariant.withValues(alpha: 0.92);
    final surface = AppTheme.vividSurface(
      scheme,
      scheme.surfaceContainerHigh,
      alpha: scheme.brightness == Brightness.dark ? 0.065 : 0.028,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 14, 8),
      child: SizedBox(
        height: 56,
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              IconButton(
                tooltip: strings.back,
                onPressed: () => Navigator.pop(context),
                color: foreground,
                icon: const Icon(Icons.arrow_back, size: 28),
              ),
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  onChanged: onChanged,
                  textAlignVertical: TextAlignVertical.center,
                  decoration: InputDecoration(
                    hintText: strings.search,
                    prefixIcon: const Icon(Icons.search),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SortFilters extends StatelessWidget {
  const _SortFilters({required this.selected, required this.onSelected});

  final FileSortField selected;
  final ValueChanged<FileSortField> onSelected;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return SizedBox(
      height: 48,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        children: [
          _chip(context, FileSortField.name, strings.name),
          _chip(context, FileSortField.date, strings.date),
          _chip(context, FileSortField.size, strings.size),
          _chip(context, FileSortField.type, strings.type),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, FileSortField field, String label) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        selected: selected == field,
        label: Text(label),
        avatar: selected == field
            ? Icon(Icons.check, size: 16, color: color)
            : null,
        onSelected: (_) => onSelected(field),
      ),
    );
  }
}
