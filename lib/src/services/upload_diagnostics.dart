import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, kProfileMode;

import '../config/phone_verification.dart';

/// Fixed phases of upload preparation, network and durable publication.
enum UploadStage {
  staging,
  checksums,
  preparationGate,
  encryption,
  journal,
  plan,
  payloadPost,
  receipt,
  checkpoint,
  publication,
}

enum UploadEvent {
  memorySample,
  memoryFallback,
  memoryPressure,
  batchFull,
  batchPartial,
  journalPages,
  catalogFromPage,
  catalogById,
  snapshotRestored,
  snapshotRejected,
  namesSnapshotReused,
  sourceVerifiedFromStaging,
  frontierReset,
  writerAcquired,
  payloadStarted,
  payloadStarterRecovered,
}

/// Profile upload work with numeric measurements and fixed event names.
class UploadDiagnostics {
  static const enabled = bool.fromEnvironment(
    'ORGANESSONIUM_UPLOAD_TRACE',
    defaultValue: kProfileMode,
  );

  static Future<T> measure<T>(UploadStage stage, Future<T> Function() action) {
    if (!enabled) return action();
    final task = developer.TimelineTask()
      ..start('organessonium.upload.${stage.name}');
    final clock = kDebugMode || phoneUploadVerification
        ? (Stopwatch()..start())
        : null;
    return Future<T>.sync(action).whenComplete(() {
      task.finish();
      if (clock != null) {
        debugPrint(
          'OrganessoniumUpload ${stage.name} ${clock.elapsedMilliseconds}ms',
        );
      }
    });
  }

  static void event(UploadEvent event, {int? count, int? elapsedUs}) {
    if (!enabled) return;
    if ((kDebugMode || phoneUploadVerification) &&
        (event == UploadEvent.namesSnapshotReused ||
            event == UploadEvent.payloadStarted ||
            event == UploadEvent.payloadStarterRecovered ||
            event == UploadEvent.snapshotRestored ||
            event == UploadEvent.snapshotRejected ||
            event == UploadEvent.frontierReset ||
            event == UploadEvent.sourceVerifiedFromStaging)) {
      debugPrint('OrganessoniumUpload ${event.name}');
    }
    developer.Timeline.instantSync(
      'organessonium.upload.${event.name}',
      arguments: {'count': ?count, 'elapsedUs': ?elapsedUs},
    );
  }
}
