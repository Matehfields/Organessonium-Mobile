import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

class TransferConcurrencyGate {
  TransferConcurrencyGate({required int maxConcurrent})
    : _maxConcurrent = maxConcurrent < 1 ? 1 : maxConcurrent;

  final Queue<_TransferSlotWaiter> _waiting = Queue<_TransferSlotWaiter>();
  int _maxConcurrent;
  int _active = 0;

  int get maxConcurrent => _maxConcurrent;
  int get activeCount => _active;

  void setMaxConcurrent(int value) {
    final next = value < 1 ? 1 : value;
    if (next == _maxConcurrent) return;
    _maxConcurrent = next;
    _drain();
  }

  Future<void Function()> acquire({
    CancelToken? cancelToken,
    Duration? maxWait,
  }) {
    if (cancelToken?.isCancelled == true) {
      return Future.error(cancelToken!.cancelError!);
    }
    final waiter = _TransferSlotWaiter(cancelToken);
    _waiting.add(waiter);
    void reject(Object error) {
      if (waiter.granted || waiter.completer.isCompleted) {
        return;
      }
      _waiting.remove(waiter);
      waiter.completer.completeError(error);
      _drain();
    }

    cancelToken?.whenCancel.then(reject);
    _drain();
    if (maxWait == null || waiter.granted) return waiter.completer.future;
    final timer = Timer(
      maxWait,
      () => reject(TimeoutException('Upload queue wait expired.', maxWait)),
    );
    return waiter.completer.future.whenComplete(timer.cancel);
  }

  Future<T> run<T>(
    Future<T> Function() operation, {
    CancelToken? cancelToken,
    Duration? maxWait,
  }) async {
    final release = await acquire(cancelToken: cancelToken, maxWait: maxWait);
    try {
      if (cancelToken?.isCancelled == true) {
        throw cancelToken!.cancelError!;
      }
      return await operation();
    } finally {
      release();
    }
  }

  void _drain() {
    while (_active < _maxConcurrent && _waiting.isNotEmpty) {
      final waiter = _waiting.removeFirst();
      if (waiter.cancelToken?.isCancelled == true) {
        waiter.completer.completeError(waiter.cancelToken!.cancelError!);
        continue;
      }
      waiter.granted = true;
      _active++;
      var released = false;
      waiter.completer.complete(() {
        if (released) {
          return;
        }
        released = true;
        _active--;
        _drain();
      });
    }
  }
}

class _TransferSlotWaiter {
  _TransferSlotWaiter(this.cancelToken);

  final CancelToken? cancelToken;
  final Completer<void Function()> completer = Completer<void Function()>();
  bool granted = false;
}
