import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../config/discord_limits.dart';
import 'preview_diagnostics.dart';

enum DiscordRequestPriority {
  navigation,
  operation,
  thumbnail,
  hydration,
  maintenance,
}

/// Coordinates authenticated API requests, including multiple storage clients
/// using the same bot. CDN downloads do not consume the bot's API quota.
class DiscordRateLimiter extends Interceptor {
  DiscordRateLimiter(String botToken)
    : _state = _states.putIfAbsent(
        sha256.convert(utf8.encode(botToken.trim())).toString(),
        _DiscordQuotaState.new,
      );

  static final Object waitCallbackZoneKey = Object();
  static const payloadUploadKey = 'organessonium.parallelPayloadUpload';
  static final Object _priorityZoneKey = Object();
  static const _leaseKey = 'organessonium.discordQuotaLease';
  static final _states = <String, _DiscordQuotaState>{};
  final _DiscordQuotaState _state;

  static T withPriority<T>(
    DiscordRequestPriority priority,
    T Function() action,
  ) => runZoned(action, zoneValues: {_priorityZoneKey: priority});

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      _validatePayload(options);
      final onWait =
          Zone.current[waitCallbackZoneKey] as void Function(Duration)?;
      final priority =
          Zone.current[_priorityZoneKey] as DiscordRequestPriority? ??
          DiscordRequestPriority.operation;
      options.extra[_leaseKey] = await _state.acquire(
        options,
        priority,
        onWait,
      );
      if (options.cancelToken?.isCancelled ?? false) {
        _finish(options, null);
        throw options.cancelToken!.cancelError!;
      }
      PreviewDiagnostics.instance.apiRequest();
      handler.next(options);
    } on DioException catch (error) {
      handler.reject(error);
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: options,
          error: error,
          stackTrace: stackTrace,
          type: DioExceptionType.badResponse,
          message: error.toString(),
          response: Response<dynamic>(
            requestOptions: options,
            statusCode: 400,
            data: {'message': error.toString()},
          ),
        ),
      );
    }
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _finish(response.requestOptions, response);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _finish(err.requestOptions, err.response);
    handler.next(err);
  }

  void _finish(RequestOptions options, Response<dynamic>? response) {
    final lease = options.extra.remove(_leaseKey) as _DiscordQuotaLease?;
    if (lease == null) return;
    try {
      _state.record(lease, response);
    } finally {
      lease.release();
      _state.wakeWaiters();
    }
  }

  void _validatePayload(RequestOptions options) {
    final data = options.data;
    Object? payload = data;
    if (data is FormData) {
      if (data.length > DiscordLimits.messageRequestBytes) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response<dynamic>(
            requestOptions: options,
            statusCode: 413,
            data: const {'message': 'Discord message request exceeds 25 MiB.'},
          ),
        );
      }
      if (data.files.length > DiscordLimits.attachmentsPerMessage) {
        throw ArgumentError('Discord message exceeds 10 attachments.');
      }
      for (final attachment in data.files) {
        if (attachment.value.length > DiscordLimits.attachmentBytes) {
          throw ArgumentError(
            'Discord attachment exceeds the configured limit.',
          );
        }
      }
      payload = null;
      for (final field in data.fields) {
        if (field.key == 'payload_json') payload = jsonDecode(field.value);
      }
    } else if (data is Map &&
        utf8.encode(jsonEncode(data)).length >
            DiscordLimits.messageRequestBytes) {
      throw ArgumentError('Discord message request exceeds 25 MiB.');
    }
    if (payload is! Map) return;
    final message = payload['message'];
    final content = message is Map ? message['content'] : payload['content'];
    if (content is String &&
        content.length > DiscordLimits.messageContentCharacters) {
      throw ArgumentError('Discord message exceeds 2000 characters.');
    }
    final name = payload['name'];
    if (name is String && name.length > DiscordLimits.threadNameCharacters) {
      throw ArgumentError(
        'Discord channel or thread name exceeds 100 characters.',
      );
    }
  }
}

class _DiscordQuotaState {
  final _clock = Stopwatch()..start();
  final _starts = Queue<int>();
  final _buckets = <String, _DiscordBucket>{};
  final _routes = <String, String>{};
  final _waiting = <_WaitingDiscordRequest>[];
  Completer<void> _queueChanged = Completer<void>();
  int _globalReset = 0;
  bool _unauthorized = false;

  Future<_DiscordQuotaLease> acquire(
    RequestOptions options,
    DiscordRequestPriority priority,
    void Function(Duration)? onWait,
  ) async {
    final route = _routeKey(options);
    final path = options.uri.pathSegments;
    final thumbnailMessage =
        priority == DiscordRequestPriority.thumbnail &&
        options.method == 'GET' &&
        path.length >= 4 &&
        path[path.length - 4] == 'channels' &&
        path[path.length - 2] == 'messages';
    final waiter = _WaitingDiscordRequest(
      route,
      priority,
      _clock.elapsedMilliseconds,
      options.cancelToken,
      options.extra[DiscordRateLimiter.payloadUploadKey] == true ||
          thumbnailMessage,
    );
    _waiting.add(waiter);
    try {
      return await _admit(waiter, options, onWait);
    } finally {
      _waiting.remove(waiter);
      wakeWaiters();
    }
  }

  void wakeWaiters() {
    final previous = _queueChanged;
    _queueChanged = Completer<void>();
    previous.complete();
  }

  bool _isFirstEligible(_WaitingDiscordRequest waiter, int now) {
    _WaitingDiscordRequest? best;
    for (final candidate in _waiting) {
      if (candidate.cancelToken?.isCancelled == true) continue;
      final bucket = _buckets[_routes[candidate.route] ?? candidate.route];
      if (bucket != null &&
          (!bucket.canStart(candidate.parallelPayload, now) ||
              (bucket.remaining == 0 && bucket.resetAt > now))) {
        continue;
      }
      if (best == null || candidate.rank(now) < best.rank(now)) {
        best = candidate;
      }
    }
    return identical(waiter, best);
  }

  Future<_DiscordQuotaLease> _admit(
    _WaitingDiscordRequest waiter,
    RequestOptions options,
    void Function(Duration)? onWait,
  ) async {
    final route = waiter.route;
    var reportedWait = false;
    while (true) {
      _throwIfCancelled(options.cancelToken);
      if (_unauthorized) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response<dynamic>(
            requestOptions: options,
            statusCode: 401,
            data: {'message': 'Discord bot token is unauthorized.'},
          ),
        );
      }
      final bucket = _buckets.putIfAbsent(
        _routes[route] ?? route,
        _DiscordBucket.new,
      );
      final now = _clock.elapsedMilliseconds;
      if (!bucket.canStart(waiter.parallelPayload, now)) {
        await _cancelAware(_queueChanged.future, options.cancelToken);
        continue;
      }
      while (_starts.isNotEmpty &&
          now - _starts.first >=
              1000 + DiscordLimits.rateLimitSafety.inMilliseconds) {
        _starts.removeFirst();
      }
      if (bucket.resetAt <= now) {
        bucket.remaining = bucket.limit;
        bucket.resetAt = 0;
      }
      var readyAt = _globalReset;
      final target = min(
        DiscordLimits.targetRequestsPerSecond,
        DiscordLimits.apiRequestsPerSecond,
      );
      if (_starts.length >= target) {
        readyAt = max(
          readyAt,
          _starts.first + 1000 + DiscordLimits.rateLimitSafety.inMilliseconds,
        );
      }
      if (bucket.remaining == 0) readyAt = max(readyAt, bucket.resetAt);
      if (readyAt > now) {
        final delay = Duration(milliseconds: readyAt - now);
        onWait?.call(delay);
        reportedWait = true;
        await _cancelAware(
          Future<void>.delayed(
            delay > const Duration(seconds: 1)
                ? const Duration(seconds: 1)
                : delay,
          ),
          options.cancelToken,
        );
        continue;
      }
      if (!_isFirstEligible(waiter, now)) {
        await _cancelAware(_queueChanged.future, options.cancelToken);
        continue;
      }
      if (reportedWait) onWait?.call(Duration.zero);
      _throwIfCancelled(options.cancelToken);
      _starts.addLast(now);
      if (bucket.remaining != null) bucket.remaining = bucket.remaining! - 1;
      final completion = Completer<void>();
      bucket.active.add(completion);
      return _DiscordQuotaLease(
        route,
        _majorResource(options),
        bucket,
        completion,
      );
    }
  }

  void record(_DiscordQuotaLease lease, Response<dynamic>? response) {
    if (response == null) return;
    final now = _clock.elapsedMilliseconds;
    final bucketId = response.headers.value('x-ratelimit-bucket');
    var bucket = lease.bucket;
    if (bucketId != null && bucketId.isNotEmpty) {
      final key = '$bucketId:${lease.majorResource}';
      _routes[lease.route] = key;
      bucket = _buckets.putIfAbsent(key, () => lease.bucket);
    }
    final limit = int.tryParse(
      response.headers.value('x-ratelimit-limit') ?? '',
    );
    final remaining = int.tryParse(
      response.headers.value('x-ratelimit-remaining') ?? '',
    );
    final resetAfter = double.tryParse(
      response.headers.value('x-ratelimit-reset-after') ?? '',
    );
    final reset = double.tryParse(
      response.headers.value('x-ratelimit-reset') ?? '',
    );
    if (limit != null) bucket.limit = limit;
    if (remaining != null) {
      bucket.remaining = bucket.resetAt > now && bucket.remaining != null
          ? min(bucket.remaining!, remaining)
          : remaining;
    }
    final int resetMilliseconds = resetAfter != null
        ? (resetAfter * 1000).ceil()
        : reset != null
        ? ((reset * 1000).ceil() - DateTime.now().millisecondsSinceEpoch)
              .toInt()
        : DiscordLimits.rateLimitFallback.inMilliseconds;
    bucket.resetAt = max(
      bucket.resetAt,
      now +
          max<int>(0, resetMilliseconds) +
          DiscordLimits.rateLimitSafety.inMilliseconds,
    );
    // An endpoint without quota headers is probed conservatively, not left
    // unlimited. Its actual bucket replaces this fallback once advertised.
    if (remaining == null) bucket.remaining = 0;
    if (response.statusCode == 401) _unauthorized = true;
    if (response.statusCode != 429) return;
    final data = response.data;
    final retryAfter = data is Map ? data['retry_after'] : null;
    final seconds = retryAfter is num
        ? retryAfter.toDouble()
        : double.tryParse(response.headers.value('retry-after') ?? '');
    final until =
        now +
        (seconds == null
            ? max<int>(0, resetMilliseconds)
            : (seconds * 1000).ceil()) +
        DiscordLimits.rateLimitSafety.inMilliseconds;
    final global =
        (data is Map && data['global'] == true) ||
        response.headers.value('x-ratelimit-global') == 'true' ||
        response.headers.value('x-ratelimit-scope') == 'global';
    if (global) {
      _globalReset = max(_globalReset, until);
    } else {
      bucket.remaining = 0;
      bucket.resetAt = max(bucket.resetAt, until);
    }
  }

  String _majorResource(RequestOptions options) {
    final segments = options.uri.pathSegments;
    for (var i = 0; i + 1 < segments.length; i++) {
      if (segments[i] == 'channels' || segments[i] == 'guilds') {
        return '${segments[i]}/${segments[i + 1]}';
      }
      if (segments[i] == 'webhooks') {
        return segments.skip(i).take(3).join('/');
      }
    }
    return '';
  }

  String _routeKey(RequestOptions options) {
    final major = _majorResource(options);
    final segments = options.uri.pathSegments;
    final route = <String>[];
    for (var i = 0; i < segments.length; i++) {
      final value = segments[i];
      route.add(RegExp(r'^\d+$').hasMatch(value) ? ':id' : value);
    }
    return '${options.method}:${route.join('/')}:$major';
  }

  Future<void> _cancelAware(Future<void> future, CancelToken? token) async {
    if (token == null) return future;
    await Future.any<void>([
      future,
      token.whenCancel.then<void>((error) => throw error),
    ]);
  }

  void _throwIfCancelled(CancelToken? token) {
    if (token?.isCancelled ?? false) throw token!.cancelError!;
  }
}

class _WaitingDiscordRequest {
  const _WaitingDiscordRequest(
    this.route,
    this.priority,
    this.queuedAt,
    this.cancelToken,
    this.parallelPayload,
  );

  final String route;
  final DiscordRequestPriority priority;
  final int queuedAt;
  final CancelToken? cancelToken;
  final bool parallelPayload;

  int rank(int now) => max(0, priority.index - (now - queuedAt) ~/ 500);
}

class _DiscordBucket {
  int? limit;
  int? remaining;
  int resetAt = 0;
  final active = <Completer<void>>{};

  bool canStart(bool parallelPayload, int now) =>
      active.isEmpty ||
      (parallelPayload && resetAt > now && (remaining ?? 0) > 0);
}

class _DiscordQuotaLease {
  _DiscordQuotaLease(
    this.route,
    this.majorResource,
    this.bucket,
    this.completion,
  );

  final String route;
  final String majorResource;
  final _DiscordBucket bucket;
  final Completer<void> completion;

  void release() {
    bucket.active.remove(completion);
    if (!completion.isCompleted) completion.complete();
  }
}
