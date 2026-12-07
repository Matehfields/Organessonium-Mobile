import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import 'runtime_memory_service.dart';

enum PerformanceMode { automatic, minimum, standard, balanced, full, manual }

enum PreviewPolicy { disabled, visibleOnly, cached, full }

enum MemoryCachePolicy { minimal, moderate, large }

enum PreloadPolicy { none, visibleOnly, moderate, full }

enum ResourceBudgetStatus { measuring, ready, constrained, network, offline }

extension PerformanceModeStorage on PerformanceMode {
  String get storageValue => name;
}

PerformanceMode performanceModeFromStorage(String? value) {
  return switch (value) {
    'minimum' => PerformanceMode.minimum,
    'standard' => PerformanceMode.standard,
    'balanced' => PerformanceMode.balanced,
    'full' => PerformanceMode.full,
    'manual' => PerformanceMode.manual,
    _ => PerformanceMode.automatic,
  };
}

/// Effective limits for new work. Already admitted operations retain their
/// slots and finish or checkpoint normally when a limit is lowered.
class PerformanceProfile {
  const PerformanceProfile({
    required this.mode,
    required this.maxConcurrentDownloads,
    required this.maxConcurrentUploads,
    int? maxConcurrentDownloadParts,
    int? maxConcurrentUploadParts,
    required this.maxConcurrentPreviewLoads,
    required this.previewPolicy,
    required this.releaseOffscreenPreviews,
    required this.memoryCachePolicy,
    required this.preloadPolicy,
    required this.imageCacheMaximumSize,
    required this.imageCacheMaximumSizeBytes,
    this.thumbnailDecodeExtent = 768,
    this.thumbnailDecodeUnits = 2,
    this.localPreviewLoads = 2,
    this.videoPrefetchChunks = 6,
    this.uploadBatchAttachments = 10,
    this.uploadPayloadSlots = 2,
    this.diagnosticFlushInterval = const Duration(seconds: 2),
  }) : maxConcurrentDownloadParts =
           maxConcurrentDownloadParts ?? maxConcurrentDownloads,
       maxConcurrentUploadParts =
           maxConcurrentUploadParts ?? maxConcurrentUploads;

  final PerformanceMode mode;
  final int maxConcurrentDownloads;
  final int maxConcurrentUploads;
  final int maxConcurrentDownloadParts;
  final int maxConcurrentUploadParts;
  final int maxConcurrentPreviewLoads;
  final PreviewPolicy previewPolicy;
  final bool releaseOffscreenPreviews;
  final MemoryCachePolicy memoryCachePolicy;
  final PreloadPolicy preloadPolicy;
  final int imageCacheMaximumSize;
  final int imageCacheMaximumSizeBytes;
  final int thumbnailDecodeExtent;
  final int thumbnailDecodeUnits;
  final int localPreviewLoads;
  final int videoPrefetchChunks;
  final int uploadBatchAttachments;
  final int uploadPayloadSlots;
  final Duration diagnosticFlushInterval;

  bool get previewsEnabled => previewPolicy != PreviewPolicy.disabled;

  Object get _key => (
    mode,
    maxConcurrentDownloads,
    maxConcurrentUploads,
    maxConcurrentDownloadParts,
    maxConcurrentUploadParts,
    maxConcurrentPreviewLoads,
    previewPolicy,
    releaseOffscreenPreviews,
    memoryCachePolicy,
    preloadPolicy,
    imageCacheMaximumSize,
    imageCacheMaximumSizeBytes,
    thumbnailDecodeExtent,
    thumbnailDecodeUnits,
    localPreviewLoads,
    videoPrefetchChunks,
    uploadBatchAttachments,
    uploadPayloadSlots,
    diagnosticFlushInterval,
  );
}

/// Active work sampled at the same cadence as device and network observations.
typedef ResourceWorkload = ({
  int uploads,
  int downloads,
  int previews,
  bool video,
});

/// Counts frames that exceeded their display's budget for each pipeline stage.
typedef ResourceFrameWindow = ({int frames, int slowUi, int slowRaster});

/// Converts device observations and saved preferences into stable limits.
///
/// Android sampling and queue ownership stay outside this controller. The
/// observable profile changes only when effective limits or visible status
/// change. Rate samples describe observed traffic, in bytes per second.
class ResourceBudgetController extends ChangeNotifier {
  ResourceBudgetController({this._elapsed});

  static const _mib = 1024 * 1024;
  static const _gib = 1024 * _mib;
  static const _idle = (uploads: 0, downloads: 0, previews: 0, video: false);
  static const _renderRecovery = Duration(seconds: 30);
  static const _presets = [
    PerformanceProfile(
      mode: PerformanceMode.minimum,
      maxConcurrentDownloads: 1,
      maxConcurrentUploads: 1,
      maxConcurrentPreviewLoads: 1,
      previewPolicy: PreviewPolicy.visibleOnly,
      releaseOffscreenPreviews: true,
      memoryCachePolicy: MemoryCachePolicy.minimal,
      preloadPolicy: PreloadPolicy.visibleOnly,
      imageCacheMaximumSize: 48,
      imageCacheMaximumSizeBytes: 24 * _mib,
      thumbnailDecodeExtent: 512,
      thumbnailDecodeUnits: 1,
      localPreviewLoads: 1,
      videoPrefetchChunks: 1,
      uploadBatchAttachments: 2,
      uploadPayloadSlots: 1,
      diagnosticFlushInterval: Duration(seconds: 4),
    ),
    PerformanceProfile(
      mode: PerformanceMode.standard,
      maxConcurrentDownloads: 2,
      maxConcurrentUploads: 1,
      maxConcurrentPreviewLoads: 2,
      previewPolicy: PreviewPolicy.visibleOnly,
      releaseOffscreenPreviews: true,
      memoryCachePolicy: MemoryCachePolicy.minimal,
      preloadPolicy: PreloadPolicy.visibleOnly,
      imageCacheMaximumSize: 96,
      imageCacheMaximumSizeBytes: 32 * _mib,
      thumbnailDecodeExtent: 640,
      localPreviewLoads: 1,
      videoPrefetchChunks: 2,
      uploadBatchAttachments: 4,
      diagnosticFlushInterval: Duration(seconds: 3),
    ),
    PerformanceProfile(
      mode: PerformanceMode.balanced,
      maxConcurrentDownloads: 4,
      maxConcurrentUploads: 2,
      maxConcurrentPreviewLoads: 3,
      previewPolicy: PreviewPolicy.cached,
      releaseOffscreenPreviews: false,
      memoryCachePolicy: MemoryCachePolicy.moderate,
      preloadPolicy: PreloadPolicy.moderate,
      imageCacheMaximumSize: 160,
      imageCacheMaximumSizeBytes: 64 * _mib,
      videoPrefetchChunks: 4,
    ),
    PerformanceProfile(
      mode: PerformanceMode.full,
      maxConcurrentDownloads: 6,
      maxConcurrentUploads: 4,
      maxConcurrentPreviewLoads: 4,
      previewPolicy: PreviewPolicy.full,
      releaseOffscreenPreviews: false,
      memoryCachePolicy: MemoryCachePolicy.large,
      preloadPolicy: PreloadPolicy.moderate,
      imageCacheMaximumSize: 224,
      imageCacheMaximumSizeBytes: 96 * _mib,
    ),
  ];

  final Duration Function()? _elapsed;
  final _clock = Stopwatch()..start();
  Duration get _now => _elapsed?.call() ?? _clock.elapsed;
  final _memoryLimit = _StableLimit(3, const Duration(minutes: 2));
  final _uiLimit = _StableLimit(1, _renderRecovery);
  final _rasterLimit = _StableLimit(1, _renderRecovery);
  final _workLimit = _StableLimit(1, _renderRecovery);
  final _systemLimit = _StableLimit(2, _renderRecovery);
  final _downloadLimit = _StableLimit(6, _renderRecovery);
  final _uploadLimit = _StableLimit(4, _renderRecovery);

  PerformanceMode _selectedMode = PerformanceMode.automatic;
  int _preferredDownloads = 4;
  int _preferredUploads = 2;
  int _preferredPreviews = 1;
  int _preferredVideoPrefetch = 1;
  bool _manualPreviewsEnabled = true;
  bool _keepThumbnails = true;
  RuntimeMemoryInfo? _memoryInfo;
  RuntimeNetworkInfo? _networkInfo;
  PerformanceProfile _profile = _presets.first;
  ResourceBudgetStatus _status = ResourceBudgetStatus.measuring;
  bool _foreground = true;
  bool _online = true;
  ({Duration at, RuntimeNetworkInfo network, ResourceWorkload work})? _traffic;
  int? _downstreamBytesPerSecond;
  int? _upstreamBytesPerSecond;

  PerformanceProfile get profile => _profile;
  ResourceBudgetStatus get status => _status;
  RuntimeMemoryInfo? get memoryInfo => _memoryInfo;
  RuntimeNetworkInfo? get networkInfo => _networkInfo;
  int? get downstreamBytesPerSecond => _downstreamBytesPerSecond;
  int? get upstreamBytesPerSecond => _upstreamBytesPerSecond;
  PerformanceMode get baseMode => _selectedMode == PerformanceMode.automatic
      ? modeForRamBytes(_memoryInfo?.totalBytes ?? 0)
      : _selectedMode;
  PerformanceMode get effectiveMode => profile.mode;

  /// Changes preferences without clearing live pressure or link history.
  void configure({
    required PerformanceMode mode,
    required AppSettings settings,
  }) {
    _selectedMode = mode;
    _preferredDownloads = settings.downloadThreads.clamp(1, 16);
    _preferredUploads = settings.maxParallelUploads.clamp(1, 16);
    _preferredPreviews = settings.previewLoadConcurrency.clamp(
      1,
      AppSettings.maxPreviewLoadConcurrency,
    );
    _preferredVideoPrefetch = settings.videoPrefetchChunks.clamp(0, 6);
    _manualPreviewsEnabled = settings.previewEnabled;
    _keepThumbnails = settings.keepPreviewThumbnails;
    _recompute();
  }

  /// Applies the background ceiling immediately and resets the traffic window.
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    _resetTraffic();
    _memoryLimit.interruptRecovery();
    _uiLimit.interruptRecovery();
    _rasterLimit.interruptRecovery();
    _recompute();
  }

  void setOnline(bool online) {
    if (_online == online) return;
    _online = online;
    _networkInfo = null;
    _resetTraffic();
    _recompute();
  }

  /// Tightens resource limits before the next periodic memory sample.
  void onMemoryPressure() {
    _memoryLimit.observe(0, _now, immediate: true);
    _recompute();
  }

  /// Consumes one amortized observation. Missing signals keep the last safe
  /// limits. A traffic counter reset, idle period or invalid interval is ignored.
  void sample({
    RuntimeMemoryInfo? memory,
    RuntimeResourceSignals? signals,
    ResourceWorkload workload = _idle,
    ResourceFrameWindow? frames,
  }) {
    final now = _now;
    if (memory != null) {
      final critical =
          memory.lowMemory ||
          memory.memoryPressure == 'critical' ||
          (memory.thresholdBytes > 0 &&
              memory.availableBytes <= memory.thresholdBytes);
      final lowHeap = _heapHeadroom(memory) <= 48 * _mib;
      final measured = memory.totalBytes > 0 && memory.availableBytes > 0;
      if (measured) _memoryInfo = memory;
      if (critical || lowHeap) {
        _memoryLimit.observe(0, now, immediate: true);
      } else if (measured) {
        final warning =
            memory.availableRatio < 0.14 || memory.memoryPressure == 'warning';
        _memoryLimit.observe(warning ? 1 : 3, now);
      }
    }
    if (signals != null) {
      final network = signals.network;
      if (_online && network != null) _sampleNetwork(network, workload, now);
      final constrained = signals.thermalThrottling || signals.powerSaveMode;
      _systemLimit.observe(
        signals.thermalThrottling ? 0 : (signals.powerSaveMode ? 1 : 2),
        now,
        immediate: constrained,
      );
    }
    if (_foreground && frames != null && frames.frames >= 30) {
      _observeFrames(_uiLimit, frames.slowUi / frames.frames, now);
      _observeFrames(_rasterLimit, frames.slowRaster / frames.frames, now);
    }
    final competing =
        workload.video ||
        (workload.uploads + workload.downloads >= 2 && workload.previews >= 1);
    _workLimit.observe(competing ? 0 : 1, now, immediate: workload.video);
    _recompute();
  }

  void _sampleNetwork(
    RuntimeNetworkInfo network,
    ResourceWorkload work,
    Duration now,
  ) {
    final first = _networkInfo == null;
    _networkInfo = network;
    final previous = _traffic;
    _traffic = (at: now, network: network, work: work);
    final elapsed = previous == null ? Duration.zero : now - previous.at;
    final validWindow =
        previous != null &&
        elapsed >= const Duration(seconds: 5) &&
        elapsed <= const Duration(minutes: 1);
    _downstreamBytesPerSecond =
        validWindow && work.downloads > 0 && previous.work.downloads > 0
        ? _observedRate(
            previous.network.receivedBytes,
            network.receivedBytes,
            elapsed,
          )
        : null;
    _upstreamBytesPerSecond =
        validWindow && work.uploads > 0 && previous.work.uploads > 0
        ? _observedRate(previous.network.sentBytes, network.sentBytes, elapsed)
        : null;
    final down = _linkLimit(
      network.downstreamKbps,
      _downstreamBytesPerSecond,
      4,
    );
    final up = _linkLimit(network.upstreamKbps, _upstreamBytesPerSecond, 2);
    _downloadLimit.observe(down, now, immediate: first);
    _uploadLimit.observe(up, now, immediate: first);
  }

  void _resetTraffic() {
    _traffic = null;
    _downstreamBytesPerSecond = null;
    _upstreamBytesPerSecond = null;
  }

  static void _observeFrames(
    _StableLimit limit,
    double fraction,
    Duration now,
  ) {
    if (fraction >= 0.25) {
      limit.observe(0, now);
    } else if (fraction <= 0.10) {
      limit.observe(1, now);
    } else {
      limit.interruptRecovery();
    }
  }

  static int? _observedRate(int? before, int? after, Duration interval) {
    // A tiny burst may be metadata, ACKs or transfer preparation.
    if (before == null || after == null || after - before < 128 * 1024) {
      return null;
    }
    return (after - before) * 1000 ~/ interval.inMilliseconds;
  }

  static int _linkLimit(int hint, int? observed, int fallback) {
    final ceiling = hint > 0 ? _kbpsLimit(hint) : fallback;
    if (observed == null) return ceiling;
    // Disk, encryption and server pauses also reduce observed throughput.
    // The observation can temper parallelism but keeps room for another slot.
    return math.min(ceiling, math.max(2, _kbpsLimit(observed * 8 ~/ 1000)));
  }

  static int _kbpsLimit(int kbps) => switch (kbps) {
    <= 5000 => 1,
    <= 15000 => 2,
    <= 50000 => 4,
    _ => 6,
  };

  static PerformanceMode modeForRamBytes(int totalBytes) =>
      switch (totalBytes) {
        <= 2 * _gib => PerformanceMode.minimum,
        <= 4 * _gib => PerformanceMode.standard,
        <= 6 * _gib => PerformanceMode.balanced,
        _ => PerformanceMode.full,
      };

  static int _rank(PerformanceMode mode) => switch (mode) {
    PerformanceMode.minimum || PerformanceMode.automatic => 0,
    PerformanceMode.standard => 1,
    PerformanceMode.balanced => 2,
    PerformanceMode.full || PerformanceMode.manual => 3,
  };

  static PerformanceProfile profileForMode(PerformanceMode mode) =>
      _presets[_rank(mode)];

  static int _heapHeadroom(RuntimeMemoryInfo memory) =>
      memory.processHeapLimitBytes <= 0 || memory.processHeapUsedBytes <= 0
      ? 1 << 62
      : math.max(0, memory.processHeapLimitBytes - memory.processHeapUsedBytes);

  int get _deviceRank {
    final memory = _memoryInfo;
    if (memory == null || memory.lowRamDevice) return 0;
    final heap = memory.processHeapLimitBytes;
    final heapRank = switch (heap) {
      <= 0 => 1,
      <= 128 * _mib => 0,
      <= 256 * _mib => 1,
      <= 384 * _mib => 2,
      _ => 3,
    };
    return math.min(_rank(modeForRamBytes(memory.totalBytes)), heapRank);
  }

  void _recompute() {
    final manual = _selectedMode == PerformanceMode.manual;
    final memoryRank = math.min(_deviceRank, _memoryLimit.value);
    final allowed = !_foreground || _systemLimit.value == 0
        ? 0
        : math.min(memoryRank, _rank(baseMode));
    final preset = _presets[allowed];
    final renderTight = _uiLimit.value == 0 || _rasterLimit.value == 0;
    final conserve = _systemLimit.value < 2;
    final deferPrefetch =
        !_foreground || conserve || renderTight || _workLimit.value == 0;
    final visual =
        _presets[renderTight || conserve ? math.min(allowed, 1) : allowed];
    final previewsEnabled = !manual || _manualPreviewsEnabled;
    final allowRetention = allowed > 0 && _keepThumbnails && previewsEnabled;
    final downloads = math.min(
      preset.maxConcurrentDownloads,
      manual ? _preferredDownloads : 16,
    );
    final uploads = math.min(
      preset.maxConcurrentUploads,
      manual ? _preferredUploads : 16,
    );
    final downLimit = !_online
        ? 1
        : (_networkInfo == null ? 4 : _downloadLimit.value);
    final upLimit = !_online
        ? 1
        : (_networkInfo == null ? 2 : _uploadLimit.value);
    final maxPreviews = manual && _foreground && _online
        ? _preferredPreviews
        : math.min(visual.maxConcurrentPreviewLoads, downLimit);
    final next = PerformanceProfile(
      mode: manual ? PerformanceMode.manual : preset.mode,
      maxConcurrentDownloads: math.min(downloads, downLimit),
      maxConcurrentUploads: math.min(uploads, upLimit),
      // The disk-backed part window has a separate, bounded crypto stage.
      maxConcurrentDownloadParts: manual
          ? _preferredDownloads
          : math.min(downloads, downLimit),
      maxConcurrentUploadParts: manual
          ? _preferredUploads
          : math.min(uploads, upLimit),
      maxConcurrentPreviewLoads: maxPreviews,
      previewPolicy: previewsEnabled
          ? visual.previewPolicy
          : PreviewPolicy.disabled,
      releaseOffscreenPreviews: !allowRetention,
      memoryCachePolicy: visual.memoryCachePolicy,
      preloadPolicy:
          deferPrefetch ||
              !previewsEnabled ||
              (manual && _preferredPreviews < 8)
          ? PreloadPolicy.visibleOnly
          : visual.preloadPolicy,
      imageCacheMaximumSize: visual.imageCacheMaximumSize,
      imageCacheMaximumSizeBytes: _memoryLimit.value == 0
          ? 12 * _mib
          : visual.imageCacheMaximumSizeBytes,
      thumbnailDecodeExtent: _rasterLimit.value == 0
          ? _presets.first.thumbnailDecodeExtent
          : visual.thumbnailDecodeExtent,
      thumbnailDecodeUnits: renderTight ? 1 : visual.thumbnailDecodeUnits,
      localPreviewLoads: visual.localPreviewLoads,
      videoPrefetchChunks: !_foreground || conserve
          ? 0
          : math.min(visual.videoPrefetchChunks, _preferredVideoPrefetch),
      uploadBatchAttachments: preset.uploadBatchAttachments,
      uploadPayloadSlots: preset.uploadPayloadSlots,
      diagnosticFlushInterval: deferPrefetch
          ? _presets.first.diagnosticFlushInterval
          : preset.diagnosticFlushInterval,
    );
    final status = !_online
        ? ResourceBudgetStatus.offline
        : (!_foreground || _memoryLimit.value < 3 || renderTight || conserve
              ? ResourceBudgetStatus.constrained
              : (_memoryInfo == null
                    ? ResourceBudgetStatus.measuring
                    : (downLimit < downloads || upLimit < uploads
                          ? ResourceBudgetStatus.network
                          : ResourceBudgetStatus.ready)));
    if (_profile._key == next._key && _status == status) return;
    _profile = next;
    _status = status;
    notifyListeners();
  }
}

/// Compatibility name for consumers of the performance policy.
typedef PerformanceManager = ResourceBudgetController;

class _StableLimit {
  _StableLimit(this.value, this.recovery);

  final Duration recovery;
  int value;
  int _lowerSamples = 0;
  Duration? _stableSince;

  void observe(int target, Duration now, {bool immediate = false}) {
    if (target < value) {
      _stableSince = null;
      if (immediate || ++_lowerSamples >= 2) {
        value = target;
        _lowerSamples = 0;
      }
      return;
    }
    _lowerSamples = 0;
    if (target == value) {
      _stableSince = null;
      return;
    }
    _stableSince ??= now;
    if (now - _stableSince! >= recovery) {
      value = target;
      _stableSince = null;
    }
  }

  void interruptRecovery() {
    _lowerSamples = 0;
    _stableSince = null;
  }
}
