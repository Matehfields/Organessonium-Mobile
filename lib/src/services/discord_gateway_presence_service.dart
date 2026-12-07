import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscordGatewayPresenceService {
  WebSocket? _socket;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  String _token = '';
  int? _sequence;
  bool _disposed = false;
  bool _connecting = false;
  Duration _backoff = const Duration(seconds: 2);

  Future<void> start(String token) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      await stop();
      return;
    }
    if (_token == cleanToken && _socket != null) {
      return;
    }
    await stop();
    _disposed = false;
    _token = cleanToken;
    unawaited(_connect());
  }

  Future<void> stop() async {
    _disposed = true;
    _token = '';
    _sequence = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close(WebSocketStatus.normalClosure, 'shutdown');
      } catch (_) {
        // The app is leaving the Gateway; close failures are not actionable.
      }
    }
  }

  void dispose() {
    unawaited(stop());
  }

  Future<void> _connect() async {
    if (_disposed || _connecting || _token.isEmpty) {
      return;
    }
    _connecting = true;
    try {
      final socket = await WebSocket.connect(
        'wss://gateway.discord.gg/?v=10&encoding=json',
      );
      if (_disposed || _token.isEmpty) {
        await socket.close(WebSocketStatus.normalClosure, 'shutdown');
        return;
      }
      _socket = socket;
      _backoff = const Duration(seconds: 2);
      socket.listen(
        _handleMessage,
        onDone: _scheduleReconnect,
        onError: (_, _) => _scheduleReconnect(),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) {
      return;
    }
    final payload = jsonDecode(raw);
    if (payload is! Map<String, dynamic>) {
      return;
    }
    final sequence = payload['s'];
    if (sequence is int) {
      _sequence = sequence;
    }

    switch (payload['op']) {
      case 10:
        final data = payload['d'];
        final interval = data is Map<String, dynamic>
            ? data['heartbeat_interval']
            : null;
        if (interval is num) {
          _startHeartbeat(Duration(milliseconds: interval.round()));
        }
        _identify();
      case 1:
        _sendHeartbeat();
      case 7:
        _scheduleReconnect();
      case 9:
        _scheduleReconnect();
    }
  }

  void _startHeartbeat(Duration interval) {
    _heartbeatTimer?.cancel();
    _sendHeartbeat();
    _heartbeatTimer = Timer.periodic(interval, (_) => _sendHeartbeat());
  }

  void _identify() {
    _send({
      'op': 2,
      'd': {
        'token': _token,
        'intents': 0,
        'properties': {
          'os': Platform.operatingSystem,
          'browser': 'organessonium-mobile',
          'device': 'organessonium-mobile',
        },
        'presence': {
          'status': 'online',
          'since': null,
          'activities': [],
          'afk': false,
        },
      },
    });
  }

  void _sendHeartbeat() {
    _send({'op': 1, 'd': _sequence});
  }

  void _send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      return;
    }
    socket.add(jsonEncode(payload));
  }

  void _scheduleReconnect() {
    if (_disposed || _token.isEmpty) {
      return;
    }
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close());
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_backoff, _connect);
    final nextSeconds = (_backoff.inSeconds * 2).clamp(2, 60);
    _backoff = Duration(seconds: nextSeconds);
  }
}
