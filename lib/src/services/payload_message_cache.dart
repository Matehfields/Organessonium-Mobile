import 'package:dio/dio.dart';

import '../models/discord_dtos.dart';

/// A caller never owns the cancellation token of a shared HTTP request.
class PayloadMessageCache {
  PayloadMessageCache({
    this.capacity = 256,
    this.ttl = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final int capacity;
  final Duration ttl;
  final DateTime Function() _clock;
  final _entries = <(String, String), _MessageTask>{};

  void invalidate(String threadId, String messageId) =>
      _entries.remove((threadId, messageId));

  Future<DiscordMessageDto> get(
    String threadId,
    String messageId,
    Future<DiscordMessageDto> Function() load, {
    bool fresh = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    final key = (threadId, messageId);
    var entry = _entries[key];
    if (entry != null &&
        entry.completedAt != null &&
        (fresh || _clock().difference(entry.completedAt!) >= ttl)) {
      _entries.remove(key);
      entry = null;
    }
    if (entry == null) {
      while (_entries.length >= capacity) {
        final finished = _entries.keys
            .where((k) => _entries[k]!.completedAt != null)
            .firstOrNull;
        if (finished != null) {
          _entries.remove(finished);
          break;
        }
        try {
          await _wait(_entries.values.first.future, cancelToken);
        } catch (_) {
          if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
        }
        if (_entries.containsKey(key)) {
          return get(threadId, messageId, load, cancelToken: cancelToken);
        }
      }
      entry = _MessageTask();
      _entries[key] = entry;
      final current = entry;
      current.future = Future.sync(load).then(
        (value) {
          current.completedAt = _clock();
          return value;
        },
        onError: (Object error, StackTrace stack) {
          if (identical(_entries[key], current)) _entries.remove(key);
          Error.throwWithStackTrace(error, stack);
        },
      );
    } else {
      _entries.remove(key);
      _entries[key] = entry;
    }
    return _wait(entry.future, cancelToken);
  }

  Future<DiscordMessageDto> _wait(
    Future<DiscordMessageDto> value,
    CancelToken? token,
  ) => token == null
      ? value
      : Future.any([
          value,
          token.whenCancel.then<DiscordMessageDto>((e) => throw e),
        ]);
}

class _MessageTask {
  late Future<DiscordMessageDto> future;
  DateTime? completedAt;
}
