import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// UI regions measured during an opt-in benchmark.
enum UiBuildRegion {
  files,
  drawer,
  fileCard,
  fileTile,
  fileSelection,
  transfers,
  transferItem,
  backupStatus,
  backupActivity,
}

/// Opt-in measurements kept in memory until a VM service client stops a session.
class PreviewDiagnostics {
  PreviewDiagnostics._();

  static final instance = PreviewDiagnostics._();
  static const _explicitlyEnabled = bool.fromEnvironment(
    'ORGANESSONIUM_PREVIEW_TRACE',
  );
  static final _scenarioPattern = RegExp(r'^[a-z][a-z0-9_-]{0,39}$');

  _Measurement? _active;
  bool _registered = false;
  Stopwatch? _startup;
  int? _firstFrameUs;
  int? _homeReadyUs;
  bool _homeMarkerScheduled = false;

  bool get enabled => _active != null;

  void start() {
    if ((!kProfileMode && !_explicitlyEnabled) || _registered) return;
    _registered = true;
    _startup = Stopwatch()..start();
    _begin('startup', const {});
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _firstFrameUs = _startup?.elapsedMicroseconds;
      developer.Timeline.instantSync('organessonium.firstFlutterFrame');
    });
    developer.registerExtension('ext.organessonium.benchmarkStart', (
      _,
      args,
    ) async {
      final scenario = args['scenario'] ?? 'navigation';
      if (!_scenarioPattern.hasMatch(scenario) || enabled) {
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.invalidParams,
          'Use a scenario slug and stop the active session first.',
        );
      }
      _begin(scenario, _heap(args));
      return developer.ServiceExtensionResponse.result(
        jsonEncode({'started': scenario}),
      );
    });
    developer.registerExtension('ext.organessonium.benchmarkStop', (
      _,
      args,
    ) async {
      final measurement = _end(_heap(args));
      if (measurement == null) {
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.invalidParams,
          'No active benchmark session.',
        );
      }
      return developer.ServiceExtensionResponse.result(jsonEncode(measurement));
    });
  }

  void homeReady() {
    if (_startup == null || _homeMarkerScheduled) return;
    _homeMarkerScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _homeReadyUs = _startup?.elapsedMicroseconds;
      _startup?.stop();
      developer.Timeline.instantSync('organessonium.homeReady');
    });
  }

  void stop() => _end(const {});

  void event(
    String name, {
    String? key,
    Map<String, Object?> fields = const {},
    bool coalesce = false,
    int amount = 1,
  }) {
    final active = _active;
    if (active == null) return;
    final previous = active.previewEvents[name];
    active.previewEvents[name] = (previous ?? 0) + amount;
    // Event keys and fields may contain user metadata. Measure only event kinds.
    if (previous == null) {
      developer.Timeline.instantSync('organessonium.preview.$name');
    }
  }

  void cardBuild(String key) {
    final active = _active;
    if (active != null) active.thumbnailBuilds++;
  }

  void collectionBuild({required int itemCount, required String viewMode}) {
    final active = _active;
    if (active != null) active.collectionBuilds++;
  }

  void shellBuild() {
    final active = _active;
    if (active != null) active.shellBuilds++;
  }

  void uiBuild(UiBuildRegion region) {
    final active = _active;
    if (active == null) return;
    active.uiBuilds.update(region, (count) => count + 1, ifAbsent: () => 1);
  }

  void stateNotification() {
    final active = _active;
    if (active != null) active.stateNotifications++;
  }

  void apiRequest() {
    final active = _active;
    if (active != null) active.apiRequests++;
  }

  void _begin(String scenario, Map<String, int> heap) {
    final displayHz =
        PlatformDispatcher.instance.views.firstOrNull?.display.refreshRate ?? 0;
    final refreshHz = displayHz.isFinite && displayHz >= 24 ? displayHz : 60.0;
    _active = _Measurement(scenario, refreshHz, heap);
    SchedulerBinding.instance.addTimingsCallback(_recordFrames);
  }

  void _recordFrames(List<FrameTiming> frames) {
    final active = _active;
    if (active == null) return;
    for (final frame in frames) {
      active.frames.record(
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
        frame.totalSpan.inMicroseconds,
      );
    }
  }

  Map<String, Object?>? _end(Map<String, int> heap) {
    final active = _active;
    if (active == null) return null;
    _active = null;
    SchedulerBinding.instance.removeTimingsCallback(_recordFrames);
    active.timeline.finish();
    return {
      'scenario': active.scenario,
      'durationUs': active.clock.elapsedMicroseconds,
      'refreshHz': active.refreshHz,
      'frameTimings': active.frames.summary(),
      'startup': {
        'firstFlutterFrameUs': _firstFrameUs,
        'firstHomeFrameUs': _homeReadyUs,
      },
      'dartHeapStart': active.heap.isEmpty ? null : active.heap,
      'dartHeapEnd': heap.isEmpty ? null : heap,
      'rssStartBytes': active.rssStart,
      'rssEndBytes': ProcessInfo.currentRss,
      'shellBuilds': active.shellBuilds,
      'collectionBuilds': active.collectionBuilds,
      'thumbnailBuilds': active.thumbnailBuilds,
      'uiBuilds': {
        for (final region in UiBuildRegion.values)
          region.name: active.uiBuilds[region] ?? 0,
      },
      'stateNotifications': active.stateNotifications,
      'previewEvents': active.previewEvents,
      'discordApiRequests': active.apiRequests,
    };
  }

  Map<String, int> _heap(Map<String, String> args) => {
    for (final field in ['heapUsage', 'heapCapacity', 'externalUsage'])
      if (int.tryParse(args[field] ?? '') case final int bytes when bytes >= 0)
        field: bytes,
  };
}

class _Measurement {
  _Measurement(this.scenario, this.refreshHz, this.heap)
    : frames = FrameMeasurement(budgetUs: (1000000 / refreshHz).round()) {
    timeline.start('organessonium.measure', arguments: {'scenario': scenario});
  }

  final String scenario;
  final double refreshHz;
  final Map<String, int> heap;
  final FrameMeasurement frames;
  final timeline = developer.TimelineTask();
  final clock = Stopwatch()..start();
  final rssStart = ProcessInfo.currentRss;
  final previewEvents = <String, int>{};
  final uiBuilds = <UiBuildRegion, int>{};
  int shellBuilds = 0;
  int collectionBuilds = 0;
  int thumbnailBuilds = 0;
  int stateNotifications = 0;
  int apiRequests = 0;
}

/// Counts every frame and bounds the samples retained for percentiles.
class FrameMeasurement {
  FrameMeasurement({required this.budgetUs, this.sampleLimit = 18000});

  final int budgetUs;
  final int sampleLimit;
  final _ui = <int>[];
  final _raster = <int>[];
  final _total = <int>[];
  int _count = 0;
  int _overBudget = 0;
  int _uiOverBudget = 0;
  int _rasterOverBudget = 0;

  void record(int uiUs, int rasterUs, int totalUs) {
    _count++;
    if (uiUs > budgetUs || rasterUs > budgetUs) _overBudget++;
    if (uiUs > budgetUs) _uiOverBudget++;
    if (rasterUs > budgetUs) _rasterOverBudget++;
    if (_ui.length >= sampleLimit) return;
    _ui.add(uiUs);
    _raster.add(rasterUs);
    _total.add(totalUs);
  }

  Map<String, Object?> summary() => {
    'budgetUs': budgetUs,
    'frames': _count,
    'sampledFrames': _ui.length,
    'unsampledFrames': _count - _ui.length,
    'uiOverBudget': _uiOverBudget,
    'rasterOverBudget': _rasterOverBudget,
    'framesOverBudget': _overBudget,
    'uiUs': _percentiles(_ui),
    'rasterUs': _percentiles(_raster),
    'totalUs': _percentiles(_total),
  };

  Map<String, int>? _percentiles(List<int> samples) {
    if (samples.isEmpty) return null;
    final sorted = List<int>.of(samples)..sort();
    return {
      for (final percentile in [50, 90, 95, 99])
        'p$percentile': sorted[(sorted.length * percentile / 100).ceil() - 1],
    };
  }
}
