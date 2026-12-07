import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'src/app.dart';
import 'src/config/phone_verification.dart';
import 'src/services/app_error_capture.dart';
import 'src/services/background_sync_service.dart';
import 'src/services/debug_log_service.dart';
import 'src/state/app_state.dart';

void main() {
  runWithAppErrorCapture(() {
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final state = AppState();
    runApp(AppScope(notifier: state, child: const OrganessoniumApp()));
    if (Platform.isAndroid && !readOnlyPhoneVerification) {
      unawaited(BackgroundSyncService().initialize());
    }
    unawaited(
      state.initialize().catchError((Object error, StackTrace stack) {
        return DebugLogService.instance.log(
          'startup.initialize',
          error: error,
          stackTrace: stack,
        );
      }),
    );
  });
}
