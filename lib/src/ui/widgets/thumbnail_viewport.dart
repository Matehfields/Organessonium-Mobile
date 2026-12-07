import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../services/preview_diagnostics.dart';
import '../../services/preview_load_coordinator.dart';

typedef ThumbnailPlacement = ({PreviewLoadPriority priority, double order});

/// Tracks a mounted thumbnail through the layout of its enclosing scrollable.
/// All thumbnails in the scrollable share one position listener.
class ThumbnailVisibility {
  static const visible = (priority: PreviewLoadPriority.visible, order: 0.0);
  static const distant = (
    priority: PreviewLoadPriority.distant,
    order: double.maxFinite,
  );
  static final _viewports = Expando<_ThumbnailViewport>();

  static ThumbnailVisibility watch({
    required ScrollableState scrollable,
    ScrollableState? enclosingPage,
    required RenderObject? Function() anchor,
    required ValueChanged<ThumbnailPlacement> onChanged,
  }) {
    final viewport = _of(scrollable.position);
    viewport.bindPage(scrollable, enclosingPage);
    return viewport.watch(anchor, onChanged);
  }

  /// Invalidates layout offsets when a sliver reuses children in a new order.
  static void invalidateLayout(BuildContext context) {
    final position = Scrollable.maybeOf(context)?.position;
    if (position != null) _viewports[position]?.invalidateLayout();
  }

  static _ThumbnailViewport _of(ScrollPosition position) =>
      _viewports[position] ??= _ThumbnailViewport(position);

  ThumbnailVisibility._(this._owner, this._anchor, this._onChanged);

  final _ThumbnailViewport _owner;
  final RenderObject? Function() _anchor;
  final ValueChanged<ThumbnailPlacement> _onChanged;
  ({_ThumbnailSliver sliver, RenderBox child})? _slot;
  ThumbnailPlacement? _local;
  PreviewLoadPriority? _publishedPriority;

  void invalidate() => _owner.invalidateLayout();

  void dispose() => _owner.remove(this);

  void _publish() {
    final local = _local;
    if (local == null) return;
    final page = _owner.pagePriority;
    final priority = page.rank > local.priority.rank ? page : local.priority;
    if (_publishedPriority == priority) return;
    _publishedPriority = priority;
    _onChanged((priority: priority, order: local.order));
  }
}

class _ThumbnailViewport {
  _ThumbnailViewport(this.position) {
    position.addListener(_scrollChanged);
    PreviewDiagnostics.instance.event('visibility.listeners');
  }

  final ScrollPosition position;
  final _members = <ThumbnailVisibility>{};
  final _pending = <ThumbnailVisibility>{};
  final _slivers = <RenderSliverMultiBoxAdaptor, _ThumbnailSliver>{};
  ThumbnailVisibility? _page;
  ScrollPosition? _pagePosition;
  PreviewLoadPriority pagePriority = PreviewLoadPriority.visible;
  bool _scheduled = false;

  void bindPage(ScrollableState scrollable, ScrollableState? page) {
    final next = page?.position;
    if (identical(_pagePosition, next) || identical(position, next)) return;
    _page?.dispose();
    _pagePosition = next;
    _page = next == null
        ? null
        : ThumbnailVisibility._of(next).watch(
            () => scrollable.mounted
                ? scrollable.context.findRenderObject()
                : null,
            (placement) => _setPagePriority(placement.priority),
          );
    _setPagePriority(
      next == null ? PreviewLoadPriority.visible : PreviewLoadPriority.distant,
    );
  }

  void _setPagePriority(PreviewLoadPriority priority) {
    if (pagePriority == priority) return;
    pagePriority = priority;
    for (final member in _members) {
      member._publish();
    }
  }

  ThumbnailVisibility watch(
    RenderObject? Function() anchor,
    ValueChanged<ThumbnailPlacement> onChanged,
  ) {
    final member = ThumbnailVisibility._(this, anchor, onChanged);
    _members.add(member);
    _pending.add(member);
    _schedule();
    return member;
  }

  void remove(ThumbnailVisibility member) {
    if (!_members.remove(member)) return;
    _pending.remove(member);
    final slot = member._slot;
    if (slot != null) {
      slot.sliver.remove(slot.child, member);
      if (slot.sliver.members.isEmpty) {
        _slivers.remove(slot.sliver.renderObject);
      }
    }
    if (_members.isEmpty) {
      position.removeListener(_scrollChanged);
      ThumbnailVisibility._viewports[position] = null;
      _page?.dispose();
    }
  }

  void _scrollChanged() {
    PreviewDiagnostics.instance.event('visibility.scroll_callbacks');
    _schedule();
  }

  void invalidateLayout() {
    for (final sliver in _slivers.values) {
      sliver.range = null;
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    final binding = SchedulerBinding.instance;
    binding.addPostFrameCallback((_) {
      _scheduled = false;
      if (_members.isEmpty) return;
      PreviewDiagnostics.instance.event('visibility.frame_callbacks');
      if (_pending.isNotEmpty) {
        final added = _pending.toList(growable: false);
        _pending.clear();
        for (final member in added) {
          _attachToSliver(member);
        }
      }
      for (final sliver in _slivers.values) {
        sliver.update();
      }
    });
    binding.ensureVisualUpdate();
  }

  void _attachToSliver(ThumbnailVisibility member) {
    var child = member._anchor();
    while (child != null && child is! RenderAbstractViewport) {
      final parent = child.parent;
      if (parent is RenderSliverMultiBoxAdaptor && child is RenderBox) {
        final sliver = _slivers.putIfAbsent(
          parent,
          () => _ThumbnailSliver(parent),
        );
        member._slot = (sliver: sliver, child: child);
        sliver.add(child, member);
        return;
      }
      child = parent;
    }
    member._local = ThumbnailVisibility.visible;
    member._publish();
  }
}

class _ThumbnailSliver {
  _ThumbnailSliver(this.renderObject);

  final RenderSliverMultiBoxAdaptor renderObject;
  final members = <RenderBox, Set<ThumbnailVisibility>>{};
  Set<RenderBox> _positioned = {};
  _VisibilityRange? range;

  void add(RenderBox child, ThumbnailVisibility member) {
    members.putIfAbsent(child, () => {}).add(member);
    if ((child.parentData as SliverMultiBoxAdaptorParentData).keptAlive) {
      member._local = ThumbnailVisibility.distant;
      member._publish();
    }
    range = null;
  }

  void remove(RenderBox child, ThumbnailVisibility member) {
    final subscribers = members[child]!;
    subscribers.remove(member);
    if (subscribers.isEmpty) {
      members.remove(child);
      _positioned.remove(child);
    }
  }

  void update() {
    final sliver = renderObject;
    final geometry = sliver.geometry;
    if (!sliver.attached || geometry == null) return;
    final constraints = sliver.constraints;
    final start = constraints.scrollOffset;
    final end = start + constraints.remainingPaintExtent;
    final paints = geometry.paintExtent > 0;
    if (range?.contains(start, end, paints) == true) return;
    final next = range = _VisibilityRange(start, end, paints);
    final positioned = <RenderBox>{};
    // The live child chain excludes the sliver's keep-alive bucket.
    for (
      var child = sliver.firstChild;
      child != null;
      child = sliver.childAfter(child)
    ) {
      final subscribers = members[child];
      if (subscribers == null) continue;
      positioned.add(child);
      _publish(subscribers, _placement(sliver, child, next));
    }
    for (final child in _positioned) {
      if (!positioned.contains(child)) {
        _publish(members[child]!, ThumbnailVisibility.distant);
      }
    }
    _positioned = positioned;
  }

  void _publish(
    Set<ThumbnailVisibility> subscribers,
    ThumbnailPlacement placement,
  ) {
    for (final member in subscribers) {
      member._local = placement;
      member._publish();
    }
  }

  ThumbnailPlacement _placement(
    RenderSliverMultiBoxAdaptor sliver,
    RenderBox child,
    _VisibilityRange range,
  ) {
    PreviewDiagnostics.instance.event('visibility.geometry_reads');
    if (!child.hasSize) {
      return ThumbnailVisibility.distant;
    }
    final start = sliver.childScrollOffset(child);
    if (start == null) return ThumbnailVisibility.distant;
    final extent = sliver.constraints.axis == Axis.vertical
        ? child.size.height
        : child.size.width;
    final end = start + extent;
    final near = extent.clamp(80.0, 360.0);
    final priority = range.paints && range.overlaps(start, end)
        ? PreviewLoadPriority.visible
        : range.overlaps(start - near, end + near)
        ? PreviewLoadPriority.nearViewport
        : range.overlaps(start - 3 * near, end + 3 * near)
        ? PreviewLoadPriority.nearby
        : PreviewLoadPriority.distant;
    return (
      priority: priority,
      order: sliver.constraints.precedingScrollExtent + start,
    );
  }
}

// A sliver's child offsets are in content coordinates. Cache the next edges
// where a slot can change priority, including rows with different heights.
class _VisibilityRange {
  _VisibilityRange(this.start, this.end, this.paints);

  final double start;
  final double end;
  final bool paints;
  double _minStart = double.negativeInfinity;
  double _maxStart = double.infinity;
  double _minEnd = double.negativeInfinity;
  double _maxEnd = double.infinity;

  bool contains(double start, double end, bool paints) =>
      this.paints == paints &&
      start >= _minStart &&
      start < _maxStart &&
      end > _minEnd &&
      end <= _maxEnd;

  bool overlaps(double itemStart, double itemEnd) {
    final beforeEnd = start < itemEnd;
    final afterStart = end > itemStart;
    if (beforeEnd) {
      _maxStart = math.min(_maxStart, itemEnd);
    } else {
      _minStart = math.max(_minStart, itemEnd);
    }
    if (afterStart) {
      _minEnd = math.max(_minEnd, itemStart);
    } else {
      _maxEnd = math.min(_maxEnd, itemStart);
    }
    return beforeEnd && afterStart;
  }
}
