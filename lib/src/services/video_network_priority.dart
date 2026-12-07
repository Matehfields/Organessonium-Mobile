import 'dart:async';
import 'package:dio/dio.dart';

extension VideoCancellation on CancelToken {
  void checkVideoCancellation() {
    final error = cancelError;
    if (error != null) throw error;
  }
}

/// Gives a buffering player a short head start while queued downloads can
/// still progress if buffering continues.
class VideoNetworkPriority {
  static const _maximumDelay = Duration(milliseconds: 750);
  static final Set<int> _busy = {};
  static Completer<void>? _idle;
  static void update(int player, bool busy) {
    if (busy) {
      _busy.add(player);
      _idle ??= Completer<void>();
    } else {
      _busy.remove(player);
      if (_busy.isEmpty) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  static Future<void> wait(CancelToken? token) async {
    token?.checkVideoCancellation();
    final idle = _idle;
    if (idle != null) {
      final deadline = Completer<void>();
      final timer = Timer(_maximumDelay, deadline.complete);
      try {
        await Future.any([
          idle.future,
          deadline.future,
          if (token != null) token.whenCancel,
        ]);
      } finally {
        timer.cancel();
      }
    }
    token?.checkVideoCancellation();
  }
}
