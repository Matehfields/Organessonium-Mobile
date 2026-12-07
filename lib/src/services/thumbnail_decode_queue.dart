import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

/// Bounds disk reads and decoder work for card thumbnails in this isolate.
class ThumbnailDecodeQueue {
  static final shared = ThumbnailDecodeQueue();

  final _waiting = Queue<({int cost, Future<void> Function() run})>();
  int _maxUnits = 2;
  int _activeUnits = 0;

  int get activeUnits => _activeUnits;

  void setMaxUnits(int units) {
    final next = units.clamp(1, 2);
    if (next == _maxUnits) return;
    _maxUnits = next;
    _pump();
  }

  Future<T> run<T>(int cost, Future<T> Function() decode) {
    final result = Completer<T>();
    _waiting.add((
      cost: cost,
      run: () async {
        try {
          result.complete(await decode());
        } catch (error, stack) {
          result.completeError(error, stack);
        }
      },
    ));
    _pump();
    return result.future;
  }

  void _pump() {
    while (_waiting.isNotEmpty) {
      // The largest decode can still run alone at the minimum limit.
      final cost = math.min(_waiting.first.cost, _maxUnits);
      if (_activeUnits + cost > _maxUnits) return;
      final job = _waiting.removeFirst();
      _activeUnits += cost;
      unawaited(
        job.run().whenComplete(() {
          _activeUnits -= cost;
          _pump();
        }),
      );
    }
  }
}
