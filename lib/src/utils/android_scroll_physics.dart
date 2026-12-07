import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Scroll physics that follows Android's native [OverScroller] fling curve.
///
/// Flutter's [ClampingScrollSimulation] uses the same distance and deceleration
/// constants as Android, but replaces the native spline with a shorter power
/// curve. Android uses a 100-sample cubic spline, so reproducing that spline
/// here keeps the fling timing and velocity profile consistent with Android
/// scroll views while retaining Flutter's normal clamping and spring behavior.
class AndroidOverScrollerScrollPhysics extends ClampingScrollPhysics {
  const AndroidOverScrollerScrollPhysics({super.parent});

  // Weak keys keep each scroll position's fling separate without retaining
  // disposed lists. Lazy rows can change maxScrollExtent during the same fling.
  static final _flings = Expando<AndroidOverScrollerSimulation>();

  @override
  AndroidOverScrollerScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return AndroidOverScrollerScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    _flings[position] = null;
    return super.applyPhysicsToUserOffset(position, offset);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final tolerance = toleranceFor(position);
    if (position.outOfRange) {
      _flings[position] = null;
      double? end;
      if (position.pixels > position.maxScrollExtent) {
        end = position.maxScrollExtent;
      }
      if (position.pixels < position.minScrollExtent) {
        end = position.minScrollExtent;
      }
      assert(end != null);
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        end!,
        math.min(0.0, velocity),
        tolerance: tolerance,
      );
    }
    if (velocity.abs() < tolerance.velocity) {
      _flings[position] = null;
      return null;
    }
    if (velocity > 0.0 && position.pixels >= position.maxScrollExtent) {
      _flings[position] = null;
      return null;
    }
    if (velocity < 0.0 && position.pixels <= position.minScrollExtent) {
      _flings[position] = null;
      return null;
    }
    if (position is ScrollPosition) {
      final previous = _flings[position];
      final elapsed = previous?._timeAt(position.pixels);
      if (previous != null &&
          elapsed != null &&
          (previous.dx(elapsed) - velocity).abs() < tolerance.velocity) {
        return _ContinuingAndroidFling(previous, elapsed);
      }
    }
    final simulation = AndroidOverScrollerSimulation(
      position: position.pixels,
      velocity: velocity,
      tolerance: tolerance,
    );
    _flings[position] = simulation;
    return simulation;
  }
}

class _ContinuingAndroidFling extends Simulation {
  _ContinuingAndroidFling(this.original, this.elapsed)
    : super(tolerance: original.tolerance);

  final AndroidOverScrollerSimulation original;
  final double elapsed;

  @override
  double x(double time) => original.x(elapsed + time);

  @override
  double dx(double time) => original.dx(elapsed + time);

  @override
  bool isDone(double time) => original.isDone(elapsed + time);
}

/// Dart implementation of Android's `SplineOverScroller` SPLINE state.
class AndroidOverScrollerSimulation extends Simulation {
  AndroidOverScrollerSimulation({
    required this.position,
    required this.velocity,
    this.friction = 0.015,
    super.tolerance,
  }) {
    _duration = _flingDuration();
    _distance = _flingDistance();
  }

  /// Position at the start of the fling, in logical pixels.
  final double position;

  /// Initial velocity, in logical pixels per second.
  final double velocity;

  /// Android's scroll friction. The default is ViewConfiguration's value.
  final double friction;

  /// Total fling duration in seconds.
  late final double _duration;

  /// Signed total fling distance in logical pixels.
  late final double _distance;

  static final double _decelerationRate = math.log(0.78) / math.log(0.9);
  static const double _inflexion = 0.35;
  static const double _physicalCoeff = 9.80665 * 39.37 * 160.0 * 0.84;
  static const double _startTension = 0.5;
  static const double _endTension = 1.0;
  static const double _p1 = _startTension * _inflexion;
  static const double _p2 = 1.0 - _endTension * (1.0 - _inflexion);
  static const int _sampleCount = 100;

  static final List<double> _splinePosition = _buildSplinePosition();

  /// Exposed for focused physics tests and diagnostics.
  double get duration => _duration;

  /// Exposed for focused physics tests and diagnostics.
  double get distance => _distance;

  static double _cubicBezier(double t, double p1, double p2) {
    final inverse = 1.0 - t;
    final coefficient = 3.0 * t * inverse;
    return coefficient * (inverse * p1 + t * p2) + t * t * t;
  }

  static List<double> _buildSplinePosition() {
    final positions = List<double>.filled(_sampleCount + 1, 0.0);
    var xMin = 0.0;
    var yMin = 0.0;

    for (var i = 0; i < _sampleCount; i++) {
      final alpha = i / _sampleCount;

      var xMax = 1.0;
      var x = xMin;
      while (true) {
        x = xMin + (xMax - xMin) / 2.0;
        final tx = _cubicBezier(x, _p1, _p2);
        if ((tx - alpha).abs() < 1e-5) {
          break;
        }
        if (tx > alpha) {
          xMax = x;
        } else {
          xMin = x;
        }
      }
      positions[i] = _cubicBezier(x, _startTension, _endTension);

      var yMax = 1.0;
      var y = yMin;
      while (true) {
        y = yMin + (yMax - yMin) / 2.0;
        final dy = _cubicBezier(y, _startTension, _endTension);
        if ((dy - alpha).abs() < 1e-5) {
          break;
        }
        if (dy > alpha) {
          yMax = y;
        } else {
          yMin = y;
        }
      }
    }

    positions[_sampleCount] = 1.0;
    return positions;
  }

  double _flingDuration() {
    final referenceVelocity = friction * _physicalCoeff / _inflexion;
    final logarithmicVelocity = math.log(velocity.abs() / referenceVelocity);
    final durationMs =
        1000.0 * math.exp(logarithmicVelocity / (_decelerationRate - 1.0));
    return math.max(1.0, durationMs.floorToDouble()) / 1000.0;
  }

  double _flingDistance() {
    final logarithmicVelocity = math.log(
      _inflexion * velocity.abs() / (friction * _physicalCoeff),
    );
    final distance =
        friction *
        _physicalCoeff *
        math.exp(
          _decelerationRate / (_decelerationRate - 1.0) * logarithmicVelocity,
        );
    final signedDistance = distance.truncateToDouble();
    return velocity.isNegative ? -signedDistance : signedDistance;
  }

  double _normalizedTime(double time) {
    return (time / _duration).clamp(0.0, 1.0).toDouble();
  }

  double? _timeAt(double pixels) {
    if (_distance == 0) return null;
    final fraction = (pixels - position) / _distance;
    if (fraction < 0 || fraction >= 1) return null;
    var lower = 0;
    var upper = _sampleCount;
    while (upper - lower > 1) {
      final middle = (lower + upper) ~/ 2;
      if (_splinePosition[middle] <= fraction) {
        lower = middle;
      } else {
        upper = middle;
      }
    }
    final between =
        (fraction - _splinePosition[lower]) /
        (_splinePosition[upper] - _splinePosition[lower]);
    return (lower + between) / _sampleCount * _duration;
  }

  double _positionCoefficient(double normalizedTime) {
    if (normalizedTime <= 0.0) {
      return 0.0;
    }
    if (normalizedTime >= 1.0) {
      return 1.0;
    }
    final scaledTime = normalizedTime * _sampleCount;
    final index = scaledTime.floor();
    final fraction = scaledTime - index;
    final lower = _splinePosition[index];
    final upper = _splinePosition[index + 1];
    return lower + fraction * (upper - lower);
  }

  @override
  double x(double time) {
    return position + _distance * _positionCoefficient(_normalizedTime(time));
  }

  @override
  double dx(double time) {
    final normalizedTime = _normalizedTime(time);
    if (normalizedTime >= 1.0) {
      return 0.0;
    }
    final scaledTime = normalizedTime * _sampleCount;
    final index = scaledTime.floor();
    final slope =
        (_splinePosition[index + 1] - _splinePosition[index]) * _sampleCount;
    return _distance * slope / _duration;
  }

  @override
  bool isDone(double time) => time >= _duration;
}
