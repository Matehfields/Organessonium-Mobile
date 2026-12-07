import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'upload_diagnostics.dart';

class RuntimeMemoryInfo {
  const RuntimeMemoryInfo({
    required this.availableBytes,
    required this.thresholdBytes,
    required this.lowMemory,
    required this.lowRamDevice,
    this.totalBytes = 0,
    this.processHeapLimitBytes = 0,
    this.processHeapUsedBytes = 0,
    this.memoryPressure = 'unknown',
  });

  final int availableBytes;
  final int thresholdBytes;
  final bool lowMemory;
  final bool lowRamDevice;
  final int totalBytes;
  final int processHeapLimitBytes;
  final int processHeapUsedBytes;
  final String memoryPressure;

  bool get isConstrained =>
      lowMemory ||
      lowRamDevice ||
      (thresholdBytes > 0 && availableBytes <= thresholdBytes);

  double get availableRatio =>
      totalBytes <= 0 ? 1 : (availableBytes / totalBytes).clamp(0, 1);
}

class RuntimeNetworkInfo {
  const RuntimeNetworkInfo({
    required this.downstreamKbps,
    required this.upstreamKbps,
    this.receivedBytes,
    this.sentBytes,
  });

  final int downstreamKbps;
  final int upstreamKbps;
  final int? receivedBytes;
  final int? sentBytes;
}

/// Android signals observed together. Traffic counters belong to the app UID.
class RuntimeResourceSignals {
  const RuntimeResourceSignals({
    this.network,
    this.powerSaveMode = false,
    this.thermalThrottling = false,
  });

  final RuntimeNetworkInfo? network;
  final bool powerSaveMode;
  final bool thermalThrottling;
}

class RuntimeMemoryService {
  static const MethodChannel _channel = MethodChannel('organessonium/device');

  /// Subscribes the app state to native pressure, excluding ordinary UI hiding.
  void setMemoryPressureListener(void Function()? listener) {
    _channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method == 'memoryPressure') listener();
            },
    );
  }

  Future<RuntimeMemoryInfo?> read() async {
    if (!Platform.isAndroid) {
      return null;
    }
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>('memory');
      if (value == null) {
        return null;
      }
      return RuntimeMemoryInfo(
        availableBytes: _intValue(value['availableBytes']),
        thresholdBytes: _intValue(value['thresholdBytes']),
        lowMemory: value['lowMemory'] == true,
        lowRamDevice: value['lowRamDevice'] == true,
        totalBytes: _intValue(value['totalBytes']),
        processHeapLimitBytes: _intValue(value['processHeapLimitBytes']),
        processHeapUsedBytes: _intValue(value['processHeapUsedBytes']),
        memoryPressure: value['memoryPressure'] is String
            ? value['memoryPressure'] as String
            : 'unknown',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<RuntimeResourceSignals?> readSignals() async {
    if (!Platform.isAndroid) {
      return null;
    }
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>('network');
      if (value == null) {
        return null;
      }
      return RuntimeResourceSignals(
        network: RuntimeNetworkInfo(
          downstreamKbps: _intValue(value['downstreamKbps']),
          upstreamKbps: _intValue(value['upstreamKbps']),
          receivedBytes: _counter(value['receivedBytes']),
          sentBytes: _counter(value['sentBytes']),
        ),
        powerSaveMode: value['powerSaveMode'] == true,
        thermalThrottling: value['thermalThrottling'] == true,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static int _intValue(Object? value) {
    return value is num ? value.toInt().clamp(0, 1 << 62).toInt() : 0;
  }

  static int? _counter(Object? value) =>
      value is int && value >= 0 ? value : null;
}

/// Shares a recent Android memory observation across upload decisions in one
/// Dart isolate. Missing samples retry sooner and keep a conservative budget.
class UploadMemorySampler {
  UploadMemorySampler({
    required this.isAndroid,
    required this._readMemory,
    this._elapsed,
  });

  static final shared = UploadMemorySampler(
    isAndroid: Platform.isAndroid,
    readMemory: RuntimeMemoryService().read,
  );
  static const _validFor = Duration(seconds: 15);
  static const _retryAfter = Duration(seconds: 5);
  static const _pressureHold = Duration(seconds: 30);

  final bool isAndroid;
  final Future<RuntimeMemoryInfo?> Function() _readMemory;
  final Duration Function()? _elapsed;
  final _clock = Stopwatch()..start();
  Duration get _now => _elapsed?.call() ?? _clock.elapsed;

  RuntimeMemoryInfo? _sample;
  Future<RuntimeMemoryInfo?>? _reading;
  Duration? _expiresAt;
  Duration _constrainedUntil = Duration.zero;
  int _generation = 0;

  /// Restrict admission while Android is recovering from a pressure event.
  bool get underPressure => _now < _constrainedUntil;

  void onMemoryPressure() {
    if (!isAndroid) return;
    _generation++;
    _expiresAt = null;
    _constrainedUntil = _now + _pressureHold;
    UploadDiagnostics.event(UploadEvent.memoryPressure);
  }

  /// Reuse a sample until its deadline, merging simultaneous platform reads.
  Future<RuntimeMemoryInfo?> sample() {
    if (!isAndroid) return Future.value();
    final expires = _expiresAt;
    if (expires != null && _now < expires) return Future.value(_sample);
    return _reading ??= _load(_generation).whenComplete(() => _reading = null);
  }

  Future<RuntimeMemoryInfo?> _load(int generation) async {
    RuntimeMemoryInfo? value;
    try {
      value = await _readMemory().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Platform sampling failure uses the same budget as an unavailable probe.
    }
    if (generation != _generation) return null;
    _sample = value;
    _expiresAt = _now + (value == null ? _retryAfter : _validFor);
    UploadDiagnostics.event(
      value == null ? UploadEvent.memoryFallback : UploadEvent.memorySample,
    );
    return value;
  }
}
