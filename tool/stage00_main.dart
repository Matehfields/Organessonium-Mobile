import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/file_sort.dart';
import 'package:organessonium/src/services/app_error_capture.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'stage00_fixture.dart';

void main() => runWithAppErrorCapture(() => unawaited(_launchFixture()));

Future<void> _launchFixture() async {
  if ((await PackageInfo.fromPlatform()).packageName !=
      'com.matehfields.organessonium.stage00') {
    throw StateError(
      'The benchmark requires its isolated Android application ID.',
    );
  }
  const fileCount = int.fromEnvironment('STAGE00_FILES', defaultValue: 50);
  if (!const {0, 50, 500, 5000}.contains(fileCount)) {
    throw ArgumentError('STAGE00_FILES must be 0, 50, 500 or 5000.');
  }
  final state = Stage00Fixture(
    fileCount: fileCount,
    thumbnailPaths: const bool.fromEnvironment('STAGE00_THUMBS')
        ? await _sampleThumbnails()
        : const [],
    slowReads: const bool.fromEnvironment('STAGE00_SLOW_READS'),
    showOffline: const bool.fromEnvironment('STAGE00_OFFLINE'),
    simultaneousTransfers: const bool.fromEnvironment('STAGE00_TRANSFERS'),
  );
  final appZone = Zone.current;
  developer.registerExtension('ext.organessonium.fixtureLibrary', (
    _,
    args,
  ) async {
    final count = int.tryParse(args['count'] ?? '');
    final mode = switch (args['mode']) {
      'grid' => FileViewMode.grid,
      'list' => FileViewMode.list,
      _ => null,
    };
    if (count == null ||
        !const {0, 50, 500, 5000}.contains(count) ||
        mode == null) {
      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.invalidParams,
        'Use count 0, 50, 500 or 5000 and mode grid or list.',
      );
    }
    await appZone.run(() async {
      state.showLibrary(count);
      if (state.viewMode != mode) await state.setViewMode(mode);
    });
    return developer.ServiceExtensionResponse.result(
      jsonEncode({'count': count, 'mode': mode.name}),
    );
  });
  developer.registerExtension('ext.organessonium.fixtureError', (_, _) async {
    appZone.run(() {
      unawaited(
        Future<void>.microtask(() {
          throw StateError('stage00-private-marker');
        }),
      );
    });
    return developer.ServiceExtensionResponse.result(
      jsonEncode({'scheduled': true}),
    );
  });
  developer.registerExtension('ext.organessonium.fixtureBudget', (_, _) async {
    final profile = state.performanceProfile;
    final memory = state.runtimeMemoryInfo;
    return developer.ServiceExtensionResponse.result(
      jsonEncode({
        'mode': state.performanceMode.name,
        'status': state.resourceBudgetStatus.name,
        'memoryTotalBytes': memory?.totalBytes,
        'memoryAvailableBytes': memory?.availableBytes,
        'javaHeapLimitBytes': memory?.processHeapLimitBytes,
        'uploads': profile.maxConcurrentUploads,
        'downloads': profile.maxConcurrentDownloads,
        'previews': profile.maxConcurrentPreviewLoads,
        'previewsEnabled': profile.previewsEnabled,
        'thumbnailExtent': profile.thumbnailDecodeExtent,
        'imageCacheBytes': profile.imageCacheMaximumSizeBytes,
      }),
    );
  });
  runApp(AppScope(notifier: state, child: const OrganessoniumApp()));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    state.showHome();
    state.startResourceMonitoring();
  });
}

Future<List<String>> _sampleThumbnails() async {
  final directory = Directory(
    p.join((await getTemporaryDirectory()).path, 'stage00'),
  );
  await directory.create(recursive: true);
  final result = <String>[];
  for (var index = 0; index < 16; index++) {
    final file = File(p.join(directory.path, 'image-$index.png'));
    if (!await file.exists()) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(
        ui.Color(0xFF253060 + index * 0x070503),
        ui.BlendMode.src,
      );
      canvas.drawCircle(
        ui.Offset(32.0 + index * 3, 60),
        26,
        ui.Paint()..color = const ui.Color(0xFFF6CE88),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(128, 128);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await file.writeAsBytes(
          png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
      } finally {
        image.dispose();
        picture.dispose();
      }
    }
    result.add(file.path);
  }
  return result;
}
