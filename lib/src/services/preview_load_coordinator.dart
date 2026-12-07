import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../models/app_settings.dart';
import 'preview_diagnostics.dart';

enum PreviewLoadPriority {
  visible(0),
  nearViewport(1),
  nearby(2),
  distant(3);

  const PreviewLoadPriority(this.rank);

  final int rank;
}

typedef PreviewLocalLookup = Future<String?> Function();
typedef PreviewRemoteLoad = Future<String?> Function(CancelToken cancelToken);

/// A single consumer of a shared preview. Cancelling resolves its future to null.
class PreviewLoadHandle {
  factory PreviewLoadHandle.completed([String? value]) =>
      PreviewLoadHandle._(Future.value(value), (_, _) {}, () {});

  PreviewLoadHandle._(this.future, this._updatePriority, this._cancel);

  final Future<String?> future;
  final void Function(PreviewLoadPriority, double) _updatePriority;
  final void Function() _cancel;
  bool _cancelled = false;

  void updatePriority(PreviewLoadPriority priority, double order) {
    if (!_cancelled) _updatePriority(priority, order);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancel();
  }
}

/// Schedules disk lookup, remote work and delivery for versioned preview keys.
class PreviewLoadCoordinator {
  PreviewLoadCoordinator({int maxConcurrency = 1, int localConcurrency = 1})
    : _localConcurrency = localConcurrency.clamp(1, 4),
      _maxConcurrency = maxConcurrency.clamp(
        1,
        AppSettings.maxPreviewLoadConcurrency,
      );

  static const _deliveryInterval = Duration(milliseconds: 16);

  int _localConcurrency;
  final _tasks = <String, _PreviewLoadTask>{};
  final _local = SplayTreeSet<_PreviewLoadTask>(_compareTasks);
  final _remote = SplayTreeSet<_PreviewLoadTask>(_compareTasks);
  final _ready = SplayTreeSet<_PreviewLoadTask>(_compareTasks);
  int _maxConcurrency;
  int _nextSequence = 0;
  int _activeLocal = 0;
  int _activeRemote = 0;
  int _remoteUnits = 0;
  bool _pumpScheduled = false;
  bool _disposed = false;
  Timer? _deliveryTimer;

  int get maxConcurrency => _maxConcurrency;
  int get localConcurrency => _localConcurrency;
  int get activeLocal => _activeLocal;
  int get activeRemote => _activeRemote;
  int get queuedCount => _local.length + _remote.length;

  void setMaxConcurrency(int value) =>
      setLimits(remote: value, local: _localConcurrency);

  /// Applies both limits to new loads. Running consumers retain their results.
  void setLimits({required int remote, required int local}) {
    final nextRemote = remote.clamp(1, AppSettings.maxPreviewLoadConcurrency);
    final nextLocal = local.clamp(1, 4);
    if (_maxConcurrency == nextRemote && _localConcurrency == nextLocal) return;
    _maxConcurrency = nextRemote;
    _localConcurrency = nextLocal;
    _schedulePump();
  }

  /// Shares work for the same [key]. A [remoteCost] of two reserves extra
  /// capacity for legacy previews that may need to read the original.
  PreviewLoadHandle request({
    required String key,
    required PreviewLocalLookup localLookup,
    required PreviewRemoteLoad remoteLoad,
    PreviewLoadPriority priority = PreviewLoadPriority.distant,
    double order = double.maxFinite,
    int remoteCost = 1,
  }) {
    if (_disposed) return PreviewLoadHandle.completed();

    final existing = _tasks[key];
    final task =
        existing ??
        _PreviewLoadTask(
          key,
          localLookup,
          remoteLoad,
          _nextSequence++,
          remoteCost,
        );
    if (existing == null) {
      _tasks[key] = task;
      _local.add(task);
    } else {
      PreviewDiagnostics.instance.event('queue.join');
    }
    final subscriber = _PreviewSubscriber((priority: priority, order: order));
    task.subscribers.add(subscriber);
    _refreshPriority(task);
    PreviewDiagnostics.instance.event('queue.request');
    _schedulePump();

    return PreviewLoadHandle._(subscriber.result.future, (priority, order) {
      final next = (priority: priority, order: order);
      if (subscriber.result.isCompleted || subscriber.placement == next) {
        return;
      }
      if (subscriber.placement.priority != priority) {
        PreviewDiagnostics.instance.event('queue.priority');
      }
      subscriber.placement = next;
      if (_refreshPriority(task)) _schedulePump();
    }, () => _cancelSubscriber(task, subscriber));
  }

  bool _refreshPriority(_PreviewLoadTask task) {
    var best = task.subscribers.first.placement;
    for (final subscriber in task.subscribers.skip(1)) {
      if (_comparePlacements(subscriber.placement, best) < 0) {
        best = subscriber.placement;
      }
    }
    if (best == task.placement) return false;
    final queue = _queueFor(task.stage);
    queue?.remove(task);
    task.placement = best;
    queue?.add(task);
    return true;
  }

  void _cancelSubscriber(_PreviewLoadTask task, _PreviewSubscriber subscriber) {
    if (!task.subscribers.remove(subscriber)) return;
    subscriber.result.complete();
    PreviewDiagnostics.instance.event('queue.unsubscribe');
    if (task.subscribers.isEmpty) {
      _queueFor(task.stage)?.remove(task);
      task.cancelToken?.cancel('Preview has no consumers');
      _finish(task, null);
    } else {
      _refreshPriority(task);
    }
    _schedulePump();
  }

  Future<void> dispose() async {
    _disposed = true;
    _deliveryTimer?.cancel();
    _deliveryTimer = null;
    final tasks = _tasks.values.toList(growable: false);
    for (final task in tasks) {
      task.cancelToken?.cancel('Preview coordinator disposed');
      _finish(task, null);
    }
    _local.clear();
    _remote.clear();
    _ready.clear();
  }

  SplayTreeSet<_PreviewLoadTask>? _queueFor(_PreviewTaskStage stage) =>
      switch (stage) {
        _PreviewTaskStage.localQueued => _local,
        _PreviewTaskStage.remoteQueued => _remote,
        _PreviewTaskStage.ready => _ready,
        _ => null,
      };

  void _schedulePump() {
    if (_disposed || _pumpScheduled) return;
    _pumpScheduled = true;
    scheduleMicrotask(() {
      _pumpScheduled = false;
      if (!_disposed) _pump();
    });
  }

  // Reserve space for in-flight results so fast cache hits cannot outrun
  // delivery to the image widgets.
  bool get _canAcceptResult =>
      _ready.length + _activeLocal + _activeRemote <
      math.max(4, localConcurrency + _maxConcurrency);

  void _pump() {
    while (_canAcceptResult &&
        _activeLocal < localConcurrency &&
        _local.isNotEmpty) {
      final task = _takeFirst(_local);
      task.stage = _PreviewTaskStage.localRunning;
      _activeLocal++;
      unawaited(_runLocal(task));
    }
    while (_canAcceptResult && _remote.isNotEmpty) {
      final cost = _remote.first.remoteCost.clamp(1, _maxConcurrency);
      if (_remoteUnits + cost > _maxConcurrency) break;
      final task = _takeFirst(_remote);
      task.stage = _PreviewTaskStage.remoteRunning;
      task.cancelToken = CancelToken();
      _activeRemote++;
      _remoteUnits += cost;
      unawaited(_runRemote(task, cost));
    }
  }

  _PreviewLoadTask _takeFirst(SplayTreeSet<_PreviewLoadTask> queue) {
    final task = queue.first;
    queue.remove(task);
    PreviewDiagnostics.instance.event('queue.candidates');
    return task;
  }

  Future<void> _runLocal(_PreviewLoadTask task) async {
    PreviewDiagnostics.instance.event('cache.disk_check_start');
    String? path;
    try {
      path = await task.localLookup();
    } catch (_) {
      // A failed local lookup can still recover from the remote copy.
      PreviewDiagnostics.instance.event('cache.disk_error');
    } finally {
      _activeLocal--;
    }

    if (_isCurrent(task)) {
      if (path != null && path.trim().isNotEmpty) {
        PreviewDiagnostics.instance.event('cache.disk_hit');
        _deliver(task, path);
      } else {
        PreviewDiagnostics.instance.event('cache.disk_miss');
        task.stage = _PreviewTaskStage.remoteQueued;
        _remote.add(task);
      }
    }
    _schedulePump();
  }

  Future<void> _runRemote(_PreviewLoadTask task, int cost) async {
    PreviewDiagnostics.instance.event('download.start');
    String? path;
    try {
      path = await task.remoteLoad(task.cancelToken!);
      PreviewDiagnostics.instance.event('download.end');
    } catch (_) {
      PreviewDiagnostics.instance.event(
        task.cancelToken!.isCancelled ? 'download.cancelled' : 'download.error',
      );
    } finally {
      _activeRemote--;
      _remoteUnits -= cost;
    }
    if (_isCurrent(task)) _deliver(task, path);
    _schedulePump();
  }

  bool _isCurrent(_PreviewLoadTask task) =>
      !_disposed && identical(_tasks[task.key], task);

  void _deliver(_PreviewLoadTask task, String? value) {
    if (value == null || value.trim().isEmpty) {
      _finish(task, null);
      return;
    }
    task
      ..stage = _PreviewTaskStage.ready
      ..value = value;
    _ready.add(task);
    _scheduleDelivery();
  }

  void _scheduleDelivery() {
    if (_disposed || _deliveryTimer != null || _ready.isEmpty) return;
    _deliveryTimer = Timer(_deliveryInterval, () {
      _deliveryTimer = null;
      if (_ready.isNotEmpty) {
        final task = _takeFirst(_ready);
        _finish(task, task.value);
      }
      _schedulePump();
      _scheduleDelivery();
    });
  }

  void _finish(_PreviewLoadTask task, String? value) {
    if (identical(_tasks[task.key], task)) _tasks.remove(task.key);
    task.stage = _PreviewTaskStage.completed;
    for (final subscriber in task.subscribers) {
      subscriber.result.complete(value);
    }
    task.subscribers.clear();
  }

  static int _compareTasks(_PreviewLoadTask a, _PreviewLoadTask b) {
    final placement = _comparePlacements(a.placement, b.placement);
    return placement == 0 ? a.sequence.compareTo(b.sequence) : placement;
  }

  static int _comparePlacements(_Placement a, _Placement b) {
    final priority = a.priority.rank.compareTo(b.priority.rank);
    return priority == 0 ? a.order.compareTo(b.order) : priority;
  }
}

typedef _Placement = ({PreviewLoadPriority priority, double order});

enum _PreviewTaskStage {
  localQueued,
  localRunning,
  remoteQueued,
  remoteRunning,
  ready,
  completed,
}

class _PreviewLoadTask {
  _PreviewLoadTask(
    this.key,
    this.localLookup,
    this.remoteLoad,
    this.sequence,
    this.remoteCost,
  );

  final String key;
  final PreviewLocalLookup localLookup;
  final PreviewRemoteLoad remoteLoad;
  final int sequence;
  final int remoteCost;
  final subscribers = <_PreviewSubscriber>{};
  _Placement placement = (
    priority: PreviewLoadPriority.distant,
    order: double.maxFinite,
  );
  _PreviewTaskStage stage = _PreviewTaskStage.localQueued;
  CancelToken? cancelToken;
  String? value;
}

class _PreviewSubscriber {
  _PreviewSubscriber(this.placement);

  _Placement placement;
  final result = Completer<String?>();
}
