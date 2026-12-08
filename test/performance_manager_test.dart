import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/services/performance_manager.dart';
import 'package:organessonium/src/services/runtime_memory_service.dart';

const _mib = 1024 * 1024;
const _gib = 1024 * _mib;
const _manual = AppSettings(
  performanceMode: 'manual',
  downloadThreads: 16,
  maxParallelUploads: 16,
  previewLoadConcurrency: 8,
  videoPrefetchChunks: 6,
);
const _fast = RuntimeResourceSignals(
  network: RuntimeNetworkInfo(downstreamKbps: 100000, upstreamKbps: 100000),
);

RuntimeMemoryInfo memory({
  int total = 12 * _gib,
  int available = 4 * _gib,
  int heap = 512 * _mib,
  int used = 48 * _mib,
}) => RuntimeMemoryInfo(
  totalBytes: total,
  availableBytes: available,
  thresholdBytes: 128 * _mib,
  lowMemory: false,
  lowRamDevice: false,
  processHeapLimitBytes: heap,
  processHeapUsedBytes: used,
);

void main() {
  test('unknown or small device keeps visible previews with bounded work', () {
    final controller = ResourceBudgetController();
    addTearDown(controller.dispose);
    expect(controller.status, ResourceBudgetStatus.measuring);
    expect(controller.profile.maxConcurrentUploads, 1);
    expect(controller.profile.previewsEnabled, isTrue);

    controller.sample(
      memory: memory(total: 3 * _gib, available: 900 * _mib, heap: 128 * _mib),
      signals: _fast,
    );
    expect(controller.baseMode, PerformanceMode.standard);
    expect(controller.profile.previewPolicy, PreviewPolicy.visibleOnly);
    expect(controller.profile.maxConcurrentDownloads, 1);
    expect(controller.profile.thumbnailDecodeUnits, 1);
    expect(controller.profile.thumbnailDecodeExtent, 512);
    expect(controller.profile.preloadPolicy, PreloadPolicy.visibleOnly);
  });

  test(
    'manual requests and legacy values remain saved under safe ceilings',
    () {
      final controller = ResourceBudgetController()
        ..configure(mode: PerformanceMode.manual, settings: _manual)
        ..sample(memory: memory(), signals: _fast);
      addTearDown(controller.dispose);
      expect(controller.profile.maxConcurrentUploads, 16);
      expect(controller.profile.maxConcurrentDownloads, 6);
      expect(controller.profile.maxConcurrentDownloadParts, 16);
      expect(controller.profile.maxConcurrentUploadParts, 16);
      expect(controller.profile.maxConcurrentPreviewLoads, 4);
      expect(controller.profile.videoPrefetchChunks, 6);

      final optOut = _manual.copyWith(previewEnabled: false);
      controller.configure(mode: PerformanceMode.manual, settings: optOut);
      expect(controller.profile.previewsEnabled, isFalse);
      controller.configure(mode: PerformanceMode.minimum, settings: optOut);
      expect(controller.profile.previewsEnabled, isTrue);
      final reopened = AppSettings.fromPreferences(
        optOut.copyWith(performanceMode: 'automatic').toPreferences(),
        botToken: '',
      );
      expect(reopened.performanceMode, 'automatic');
      expect(reopened.maxParallelUploads, 16);
      expect(reopened.downloadThreads, 16);
      expect(reopened.previewLoadConcurrency, 8);
      expect(reopened.previewEnabled, isFalse);
    },
  );

  test(
    'pressure reduces admissions immediately and recovers after stability',
    () {
      var now = Duration.zero;
      final controller = ResourceBudgetController(elapsed: () => now)
        ..configure(mode: PerformanceMode.manual, settings: _manual)
        ..sample(memory: memory(), signals: _fast);
      addTearDown(controller.dispose);
      final healthy = controller.profile;
      final warning = memory(available: 800 * _mib);
      controller.sample(memory: warning);
      expect(controller.profile, same(healthy));
      now += const Duration(seconds: 15);
      controller.sample(memory: warning);
      expect(controller.profile.maxConcurrentUploads, 16);
      expect(
        controller.profile.imageCacheMaximumSizeBytes,
        lessThan(healthy.imageCacheMaximumSizeBytes),
      );

      now += const Duration(seconds: 15);
      controller.sample(memory: memory(used: 490 * _mib));
      expect(controller.status, ResourceBudgetStatus.constrained);
      expect(controller.profile.uploadBatchAttachments, 2);
      expect(controller.profile.imageCacheMaximumSizeBytes, 12 * _mib);
      expect(controller.profile.previewsEnabled, isTrue);

      controller.configure(mode: PerformanceMode.full, settings: _manual);
      now += const Duration(seconds: 15);
      controller.sample(memory: memory());
      now += const Duration(seconds: 119);
      controller.sample(memory: memory());
      expect(controller.profile.maxConcurrentDownloads, 1);
      now += const Duration(seconds: 1);
      controller.sample(memory: memory());
      expect(controller.profile.maxConcurrentDownloads, 6);
      controller.onMemoryPressure();
      expect(controller.profile.maxConcurrentDownloads, 1);
      expect(controller.profile.previewsEnabled, isTrue);
    },
  );

  test('link estimates and measured RX/TX bound independent queues', () {
    var now = Duration.zero;
    final controller = ResourceBudgetController(elapsed: () => now)
      ..sample(memory: memory());
    addTearDown(controller.dispose);
    const work = (uploads: 1, downloads: 2, previews: 0, video: false);
    void sample(int rx, int tx, {int downHint = 100000}) {
      controller.sample(
        workload: work,
        signals: RuntimeResourceSignals(
          network: RuntimeNetworkInfo(
            downstreamKbps: downHint,
            upstreamKbps: 100000,
            receivedBytes: rx,
            sentBytes: tx,
          ),
        ),
      );
      now += const Duration(seconds: 15);
    }

    sample(0, 0);
    sample(1 * _mib, 60 * _mib);
    expect(controller.profile.maxConcurrentDownloads, 6);
    sample(2 * _mib, 120 * _mib);
    expect(controller.downstreamBytesPerSecond, 2 * _mib ~/ 30);
    expect(controller.upstreamBytesPerSecond, 4 * _mib);
    expect(controller.profile.maxConcurrentDownloads, 2);
    expect(controller.profile.maxConcurrentUploads, 4);
    expect(controller.status, ResourceBudgetStatus.network);

    sample(0, 0, downHint: 4000);
    expect(controller.downstreamBytesPerSecond, isNull);
    sample(1 * _mib, 60 * _mib, downHint: 4000);
    expect(controller.profile.maxConcurrentDownloads, 1);
    controller.setOnline(false);
    expect(controller.status, ResourceBudgetStatus.offline);
    expect(controller.profile.previewsEnabled, isTrue);
    expect(controller.downstreamBytesPerSecond, isNull);
    controller.setOnline(true);
    sample(120 * _mib, 120 * _mib);
    sample(240 * _mib, 240 * _mib);
    sample(360 * _mib, 360 * _mib);
    expect(controller.profile.maxConcurrentDownloads, 6);
  });

  test('UI and raster windows restrain optional work independently', () {
    var now = Duration.zero;
    final controller = ResourceBudgetController(elapsed: () => now)
      ..sample(memory: memory(), signals: _fast);
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications++);
    const slowUi = (frames: 90, slowUi: 25, slowRaster: 0);
    controller.sample(frames: slowUi);
    expect(notifications, 0);
    now += const Duration(seconds: 15);
    controller.sample(frames: slowUi);
    expect(controller.profile.preloadPolicy, PreloadPolicy.visibleOnly);
    expect(controller.profile.thumbnailDecodeUnits, 1);
    expect(controller.profile.thumbnailDecodeExtent, 640);
    expect(controller.profile.maxConcurrentDownloads, 6);
    expect(controller.profile.maxConcurrentUploads, 4);

    const slowRaster = (frames: 90, slowUi: 0, slowRaster: 25);
    now += const Duration(seconds: 15);
    controller.sample(frames: slowRaster);
    now += const Duration(seconds: 15);
    controller.sample(frames: slowRaster);
    expect(controller.profile.thumbnailDecodeExtent, 512);
    expect(controller.profile.previewsEnabled, isTrue);

    const smooth = (frames: 90, slowUi: 0, slowRaster: 0);
    now += const Duration(seconds: 15);
    controller.sample(frames: smooth);
    now += const Duration(seconds: 30);
    controller.sample(frames: smooth);
    expect(controller.profile.preloadPolicy, PreloadPolicy.moderate);
    expect(controller.profile.thumbnailDecodeExtent, 768);
    final stable = notifications;
    controller.sample(frames: smooth);
    expect(notifications, stable);
  });

  test(
    'concurrent work, power saver and background preserve essential lanes',
    () {
      var now = Duration.zero;
      final controller = ResourceBudgetController(elapsed: () => now)
        ..configure(mode: PerformanceMode.manual, settings: _manual)
        ..sample(memory: memory(), signals: _fast);
      addTearDown(controller.dispose);
      const busy = (uploads: 1, downloads: 1, previews: 3, video: false);
      controller.sample(workload: busy);
      now += const Duration(seconds: 15);
      controller.sample(workload: busy);
      expect(controller.profile.preloadPolicy, PreloadPolicy.visibleOnly);
      expect(
        controller.profile.diagnosticFlushInterval,
        const Duration(seconds: 4),
      );
      expect(controller.profile.maxConcurrentDownloads, 6);

      controller.sample(
        signals: const RuntimeResourceSignals(powerSaveMode: true),
      );
      expect(controller.profile.videoPrefetchChunks, 0);
      expect(controller.profile.previewsEnabled, isTrue);
      controller.sample(
        signals: const RuntimeResourceSignals(thermalThrottling: true),
      );
      expect(controller.profile.maxConcurrentUploads, 16);
      controller.setForeground(false);
      controller.sample(signals: _fast, memory: memory());
      now += const Duration(seconds: 30);
      controller.sample(signals: _fast, memory: memory());
      expect(controller.profile.maxConcurrentUploads, 16);
      expect(controller.profile.videoPrefetchChunks, 0);
      expect(controller.profile.maxConcurrentPreviewLoads, 1);
      controller.setForeground(true);
      expect(controller.profile.maxConcurrentUploads, 16);
    },
  );
}
