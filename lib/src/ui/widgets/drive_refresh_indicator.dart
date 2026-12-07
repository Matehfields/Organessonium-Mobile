import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../../utils/app_motion.dart';

bool isRefreshPullDevice(PointerDeviceKind? kind) =>
    kind == PointerDeviceKind.touch ||
    kind == PointerDeviceKind.stylus ||
    kind == PointerDeviceKind.invertedStylus;

/// Material refresh circle with bounded drag travel and linear return motion.
/// https://android.googlesource.com/platform/frameworks/support/+/androidx-main/swiperefreshlayout/
class DriveRefreshIndicator extends StatefulWidget {
  const DriveRefreshIndicator({
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
    this.onPullStart,
    super.key,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final double edgeOffset;
  final VoidCallback? onPullStart;

  @override
  State<DriveRefreshIndicator> createState() => _DriveRefreshIndicatorState();
}

enum _RefreshPhase { idle, drag, settling, refreshing, canceling, done }

class _DriveRefreshIndicatorState extends State<DriveRefreshIndicator>
    with TickerProviderStateMixin {
  // Drag distances stay density-independent, not a viewport-height ratio.
  static const _diameter = 40.0;
  static const _triggerDistance = 64.0;
  static const _returnDuration = Duration(milliseconds: 200);
  static const _refreshDisplayLimit = Duration(seconds: 5);
  late final AnimationController _offset;
  late final AnimationController _scale;
  late ScrollBehavior _scrollBehavior;
  _RefreshPhase _phase = _RefreshPhase.idle;
  double _distancePulled = 0;
  double _progress = 0;
  double _pullRotation = 0;
  double _arcStart = -math.pi / 4;
  int? _pullPointer;
  bool _atLeadingEdge = true;
  bool _touchBeganAtEdge = false;
  bool _pullEligible = false;
  bool _pointerCanceled = false;
  bool _refreshInFlight = false;

  @override
  void initState() {
    super.initState();
    _offset = AnimationController.unbounded(vsync: this, value: -_diameter);
    _scale = AnimationController(vsync: this, value: 1);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inherited = ScrollConfiguration.of(context);
    // Keep the ScrollPosition alive when only the refresh state changes.
    _scrollBehavior = inherited.copyWith(
      physics: _RefreshPullPhysics(
        distancePulled: () => _distancePulled,
        parent: inherited.getScrollPhysics(context),
      ),
    );
  }

  bool get _refreshActive =>
      _refreshInFlight ||
      _phase == _RefreshPhase.settling ||
      _phase == _RefreshPhase.refreshing ||
      _phase == _RefreshPhase.done;

  void _trackLeadingEdge(ScrollMetrics metrics) {
    _atLeadingEdge = metrics.pixels == metrics.minScrollExtent;
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    _trackLeadingEdge(notification.metrics);
    if (notification is ScrollStartNotification) {
      _pullEligible =
          _touchBeganAtEdge &&
          _atLeadingEdge &&
          isRefreshPullDevice(notification.dragDetails?.kind);
    }
    if (notification is ScrollUpdateNotification && !_atLeadingEdge) {
      // A drag that moved through the content cannot turn into a refresh pull.
      _touchBeganAtEdge = false;
      _pullEligible = false;
      if (_phase == _RefreshPhase.drag) unawaited(_finishPull(false));
    }
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        _pullEligible &&
        !_refreshActive) {
      if (_atLeadingEdge &&
          notification.overscroll < 0 &&
          _phase != _RefreshPhase.drag) {
        _offset.stop();
        _scale.value = 1;
        _distancePulled = 0;
        setState(() => _phase = _RefreshPhase.drag);
        widget.onPullStart?.call();
      }
      if (_phase == _RefreshPhase.drag) {
        _distancePulled = math.max(
          0,
          _distancePulled - notification.overscroll,
        );
        _updateDrag();
      }
    }
    if (notification is ScrollEndNotification) {
      _pullEligible = false;
      if (_phase == _RefreshPhase.drag) {
        final refresh =
            !_pointerCanceled && _distancePulled * 0.5 > _triggerDistance;
        unawaited(_finishPull(refresh));
      }
    }
    return false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_pullPointer != null || !isRefreshPullDevice(event.kind)) return;
    _pullPointer = event.pointer;
    _touchBeganAtEdge = _atLeadingEdge;
    _pointerCanceled = false;
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _pullPointer) return;
    _pullPointer = null;
    _touchBeganAtEdge = false;
    _pointerCanceled = event is PointerCancelEvent;
  }

  void _updateDrag() {
    final distance = _distancePulled * 0.5;
    final fraction = (distance / _triggerDistance).clamp(0.0, 1.0);
    final extra = math.max(distance - _triggerDistance, 0.0);
    // Approach the same travel limit continuously instead of hitting a clamp.
    final travel = distance <= _triggerDistance
        ? distance
        : _triggerDistance +
              _triggerDistance * extra / (_triggerDistance + extra);
    _progress = math.max(fraction - 0.4, 0) * 5 / 3 * 0.8;
    // Android's pull arc grows linearly, unlike Flutter's spinner head tween.
    // Derive its extra rotation from the existing travel, preserving the drag.
    final adjusted = _progress / 0.8;
    final tension = (travel / _triggerDistance - fraction) / 2;
    _arcStart = (-0.125 + 0.2 * adjusted + tension) * 2 * math.pi;
    // Seed the unchanged indeterminate spinner at the painted arrow's endpoint.
    _pullRotation =
        _arcStart + _progress * 2 * math.pi - _materialArrowEnd(_progress);
    _offset.value = -_diameter + travel;
  }

  // Matches RefreshProgressIndicator's arc/rotation in the installed Flutter SDK.
  // The widget test checks continuity at the first indeterminate spinner frame.
  static double _materialArrowEnd(double value) {
    const headInterval = 0.33;
    final growth = ((value - 0.1) / (headInterval - 0.1)).clamp(0.0, 1.0);
    final head = 1.05 * Curves.fastOutSlowIn.transform(growth);
    final rotation = value <= headInterval
        ? -0.1 - 0.1 * value / headInterval
        : -0.2 + 1.55 * (value - headInterval) / (1 - headInterval);
    return -math.pi / 2 +
        growth * 1333 / 2222 * math.pi +
        growth * math.pi / 4 +
        math.max(head * 3 / 2 * math.pi, 0.001) +
        rotation * math.pi;
  }

  Future<void> _finishPull(bool refresh) async {
    _distancePulled = 0;
    setState(
      () => _phase = refresh ? _RefreshPhase.settling : _RefreshPhase.canceling,
    );
    try {
      await _offset
          .animateTo(
            refresh ? _triggerDistance - _diameter : -_diameter,
            duration: AppMotion.duration(context, _returnDuration),
            curve: Curves.linear,
          )
          .orCancel;
      if (!mounted) return;
      if (refresh) {
        setState(() => _phase = _RefreshPhase.refreshing);
        _refreshInFlight = true;
        final displayLimit = Completer<void>();
        final displayTimer = Timer(_refreshDisplayLimit, displayLimit.complete);
        try {
          await Future.any<void>([
            Future<void>.sync(widget.onRefresh).whenComplete(() {
              _refreshInFlight = false;
            }),
            displayLimit.future,
          ]);
        } finally {
          displayTimer.cancel();
          if (mounted) {
            setState(() => _phase = _RefreshPhase.done);
            await _scale
                .animateTo(
                  0,
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 150),
                  ),
                )
                .orCancel;
            if (mounted) setState(() => _phase = _RefreshPhase.idle);
          }
        }
      }
      if (mounted && !refresh) setState(() => _phase = _RefreshPhase.idle);
    } on TickerCanceled {
      // A new pull or disposal can interrupt the return animation.
    }
  }

  @override
  void dispose() {
    _offset.dispose();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final showPullArrow =
        _phase != _RefreshPhase.refreshing && _phase != _RefreshPhase.done;
    return NotificationListener<ScrollNotification>(
      onNotification: _handleScroll,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              ((_pullEligible && notification.leading && !_refreshActive) ||
                  _phase != _RefreshPhase.idle)) {
            notification.disallowIndicator();
          }
          return false;
        },
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _trackLeadingEdge(notification.metrics);
            }
            return false;
          },
          child: Listener(
            onPointerDown: _handlePointerDown,
            onPointerUp: _handlePointerEnd,
            onPointerCancel: _handlePointerEnd,
            child: ScrollConfiguration(
              behavior: _scrollBehavior,
              child: Stack(
                children: [
                  widget.child,
                  if (_phase != _RefreshPhase.idle)
                    Positioned.fill(
                      top: widget.edgeOffset,
                      child: IgnorePointer(
                        child: ClipRect(
                          child: AnimatedBuilder(
                            animation: Listenable.merge([_offset, _scale]),
                            builder: (context, _) => Align(
                              alignment: Alignment.topCenter,
                              child: Transform.translate(
                                offset: Offset(0, _offset.value),
                                child: Transform.scale(
                                  scale: _scale.value,
                                  child: SizedBox.square(
                                    dimension: _diameter,
                                    child: FittedBox(
                                      child: CustomPaint(
                                        foregroundPainter: showPullArrow
                                            ? _PullArrowPainter(
                                                color:
                                                    scheme.onPrimaryContainer,
                                                arcStart: _arcStart,
                                                arcSweep:
                                                    _progress * 2 * math.pi,
                                                arrowScale: _progress / 0.8,
                                              )
                                            : null,
                                        child: Transform.rotate(
                                          angle: _pullRotation,
                                          child: RefreshProgressIndicator(
                                            value: showPullArrow
                                                ? _progress
                                                : null,
                                            color: showPullArrow
                                                ? Colors.transparent
                                                : scheme.onPrimaryContainer,
                                            backgroundColor:
                                                scheme.primaryContainer,
                                            semanticsLabel:
                                                MaterialLocalizations.of(
                                                  context,
                                                ).refreshIndicatorSemanticLabel,
                                            indicatorMargin: EdgeInsets.zero,
                                            indicatorPadding:
                                                const EdgeInsets.all(10),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Android pull geometry, without the indeterminate spinner's easing.
class _PullArrowPainter extends CustomPainter {
  const _PullArrowPainter({
    required this.color,
    required this.arcStart,
    required this.arcSweep,
    required this.arrowScale,
  });

  final Color color;
  final double arcStart;
  final double arcSweep;
  final double arrowScale;

  @override
  void paint(Canvas canvas, Size size) {
    if (arcSweep == 0) return;
    const strokeWidth = RefreshProgressIndicator.defaultStrokeWidth;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 10;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      arcStart,
      arcSweep,
      false,
      paint,
    );
    final halfWidth = strokeWidth * 2 * arrowScale;
    // Overlap the butt-ended arc instead of leaving an antialiased gap.
    final arrow = Path()
      ..moveTo(radius - halfWidth, -strokeWidth / 2)
      ..lineTo(radius + halfWidth, -strokeWidth / 2)
      ..lineTo(radius, strokeWidth / 2 + halfWidth)
      ..close();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(arcStart + arcSweep);
    canvas.drawPath(arrow, paint..style = PaintingStyle.fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PullArrowPainter oldDelegate) =>
      color != oldDelegate.color ||
      arcStart != oldDelegate.arcStart ||
      arcSweep != oldDelegate.arcSweep ||
      arrowScale != oldDelegate.arrowScale;
}

/// Consumes the return portion of a pull before the list starts scrolling.
/// Fling, friction and all ordinary scrolling remain delegated to the parent.
class _RefreshPullPhysics extends ScrollPhysics {
  const _RefreshPullPhysics({required this.distancePulled, super.parent});

  final double Function() distancePulled;

  @override
  _RefreshPullPhysics applyTo(ScrollPhysics? ancestor) => _RefreshPullPhysics(
    distancePulled: distancePulled,
    parent: buildParent(ancestor),
  );

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final delta = value - position.pixels;
    if (position.pixels == position.minScrollExtent && delta > 0) {
      final heldDistance = distancePulled();
      if (heldDistance > 0) {
        final consumed = math.min(delta, heldDistance);
        if (consumed == delta) return consumed;
        return consumed +
            super.applyBoundaryConditions(position, value - consumed);
      }
    }
    return super.applyBoundaryConditions(position, value);
  }
}
