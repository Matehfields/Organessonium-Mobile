import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativeToastService {
  static const MethodChannel _channel = MethodChannel('organessonium/toast');

  Future<void> show(String message) async {
    if (message.trim().isEmpty || kIsWeb || !Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('show', {'message': message});
    } on PlatformException {
      // Toasts are transient feedback and must never interrupt a transfer.
    } on MissingPluginException {
      // Non-Android embedders do not expose the native toast channel.
    }
  }
}
