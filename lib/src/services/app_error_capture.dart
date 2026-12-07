import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'debug_log_service.dart';

/// Installs handlers in the zone that also creates the Flutter binding.
void runWithAppErrorCapture(VoidCallback entrypoint, {bool worker = false}) {
  final log = DebugLogService.instance;
  if (worker) log.markWorker();
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      if (worker) DartPluginRegistrant.ensureInitialized();

      FlutterError.onError = (details) {
        unawaited(
          log.log(
            'flutter.framework',
            error: details.exception,
            stackTrace: details.stack,
          ),
        );
        if (kDebugMode) {
          final safeStack = DebugLogService.safeFrames(details.stack);
          FlutterError.presentError(
            FlutterErrorDetails(
              exception:
                  'Captured ${DebugLogService.safeErrorType(details.exception)}',
              stack: StackTrace.fromString(safeStack.join('\n')),
            ),
          );
        }
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        unawaited(log.log('dart.platform', error: error, stackTrace: stack));
        return true;
      };
      unawaited(log.loadVersion());
      entrypoint();
    },
    (error, stack) {
      unawaited(log.log('dart.zone', error: error, stackTrace: stack));
    },
  );
}

/// Tracks route depth without using route arguments or file and folder names.
class DiagnosticRouteObserver extends NavigatorObserver {
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    DebugLogService.instance.overlay = !topRoute.isFirst;
  }
}
