import 'package:flutter/services.dart';

class AutoStartPermissionService {
  static const _channel = MethodChannel('organessonium/background');

  Future<void> openAppSettings() {
    return _channel.invokeMethod<void>('openAppSettings');
  }
}
