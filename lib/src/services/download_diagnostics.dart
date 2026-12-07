import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kProfileMode;

/// Source of the HTTP traffic within one download.
enum DownloadStage {
  metadata,
  journal,
  channelListing,
  chunkMessage,
  urlRenewal,
  cdn,
}

/// Opt-in per-download measurements with numeric fields only.
///
/// Context follows the initiating download across async calls. A GET shared
/// with another download is counted once, in the context that started it.
class DownloadDiagnostics {
  static const enabled = bool.fromEnvironment(
    'ORGANESSONIUM_DOWNLOAD_TRACE',
    defaultValue: kProfileMode,
  );
  static final _traceKey = Object();
  static final _stageKey = Object();

  static _DownloadTrace? get _current =>
      Zone.current[_traceKey] as _DownloadTrace?;

  /// Observe response body bytes at the adapter without buffering the payload.
  static void instrument(Dio dio) {
    if (enabled && dio.httpClientAdapter is! _MeasuredAdapter) {
      dio.httpClientAdapter = _MeasuredAdapter(dio.httpClientAdapter);
    }
  }

  /// Emit one Timeline event on exit, including failed and cancelled attempts.
  /// An enclosing trace keeps metadata and payload requests in the same event.
  static Future<T> trace<T>(
    Future<T> Function() action, {
    void Function(Map<String, Object>)? onComplete,
  }) {
    if (!enabled || _current != null) return action();
    final trace = _DownloadTrace();
    return runZoned(() async {
      var completed = false;
      try {
        final result = await action();
        completed = true;
        return result;
      } finally {
        final fields = trace.finish(completed);
        developer.Timeline.instantSync(
          'organessonium.download',
          arguments: fields,
        );
        onComplete?.call(fields);
      }
    }, zoneValues: {_traceKey: trace});
  }

  /// Attribute requests and wall time to a download stage.
  static Future<T> stage<T>(DownloadStage stage, Future<T> Function() action) {
    if (!enabled) return action();
    final trace = _current;
    if (trace == null || Zone.current[_stageKey] == stage) return action();
    return runZoned(() async {
      final clock = Stopwatch()..start();
      try {
        return await action();
      } finally {
        trace.stages[stage]!.wallUs += clock.elapsedMicroseconds;
      }
    }, zoneValues: {_stageKey: stage});
  }

  static void setChunkCount(int count) {
    _current?.chunks = count;
  }

  static void recordLegacy404Fallback() {
    final trace = _current;
    if (trace != null) trace.legacy404Fallbacks++;
  }
}

class _DownloadTrace {
  final clock = Stopwatch()..start();
  final stages = {
    for (final stage in DownloadStage.values) stage: _StageTiming(),
  };
  final pending = <_RequestTiming>{};
  int chunks = 0;
  int legacy404Fallbacks = 0;
  bool closed = false;

  Map<String, Object> finish(bool completed) {
    for (final request in pending.toList()) {
      request.finish();
    }
    closed = true;
    return {
      'chunks': chunks,
      'complete': completed ? 1 : 0,
      'elapsedUs': clock.elapsedMicroseconds,
      'legacy404Fallbacks': legacy404Fallbacks,
      for (final entry in stages.entries) ...{
        '${entry.key.name}.requests': entry.value.requests,
        '${entry.key.name}.responseBytes': entry.value.responseBytes,
        '${entry.key.name}.httpUs': entry.value.httpUs,
        '${entry.key.name}.wallUs': entry.value.wallUs,
      },
    };
  }
}

class _StageTiming {
  int requests = 0;
  int responseBytes = 0;
  int httpUs = 0;
  int wallUs = 0;
}

class _RequestTiming {
  _RequestTiming(this.trace, this.stage) {
    stage.requests++;
    trace.pending.add(this);
  }

  final _DownloadTrace trace;
  final _StageTiming stage;
  final clock = Stopwatch()..start();

  void finish() {
    if (trace.pending.remove(this)) {
      stage.httpUs += clock.elapsedMicroseconds;
    }
  }
}

class _MeasuredAdapter implements HttpClientAdapter {
  _MeasuredAdapter(this.inner);

  final HttpClientAdapter inner;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final trace = DownloadDiagnostics._current;
    final stage = Zone.current[DownloadDiagnostics._stageKey] as DownloadStage?;
    if (trace == null || trace.closed || stage == null) {
      return inner.fetch(options, requestStream, cancelFuture);
    }
    final timing = _RequestTiming(trace, trace.stages[stage]!);
    try {
      final response = await inner.fetch(options, requestStream, cancelFuture);
      response.stream = response.stream.transform(
        StreamTransformer.fromHandlers(
          handleData: (bytes, sink) {
            if (!trace.closed) timing.stage.responseBytes += bytes.length;
            sink.add(bytes);
          },
          handleError: (error, stack, sink) {
            timing.finish();
            sink.addError(error, stack);
          },
          handleDone: (sink) {
            timing.finish();
            sink.close();
          },
        ),
      );
      return response;
    } catch (_) {
      timing.finish();
      rethrow;
    }
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}
