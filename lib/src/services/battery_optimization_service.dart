import 'package:flutter/services.dart';

class BatteryOptimizationService {
  static const _channel = MethodChannel('organessonium/background');

  Future<bool> isIgnoringOptimizations() async {
    return await _channel.invokeMethod<bool>(
          'isIgnoringBatteryOptimizations',
        ) ??
        false;
  }

  Future<void> openSettings() {
    return _channel.invokeMethod<void>('openBatteryOptimizationSettings');
  }
}
