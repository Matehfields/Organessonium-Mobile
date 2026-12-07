import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class TransferForegroundNotificationService {
  TransferForegroundNotificationService(this._onTimeout) {
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  static const MethodChannel _channel = MethodChannel(
    'organessonium/transfer_notification',
  );

  final Future<void> Function()? _onTimeout;

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (call.method != 'timeout' || _onTimeout == null) {
      return null;
    }
    await _onTimeout();
    await _acknowledgeTimeout();
    return null;
  }

  Future<bool> processPendingTimeout() async {
    if (kIsWeb || !Platform.isAndroid || _onTimeout == null) {
      return false;
    }
    try {
      final pending =
          await _channel.invokeMethod<bool>('hasPendingTimeout') ?? false;
      if (!pending) {
        return false;
      }
      await _onTimeout();
      await _acknowledgeTimeout();
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _acknowledgeTimeout() async {
    await _channel.invokeMethod<void>('acknowledgeTimeout');
  }

  Future<bool> show({
    required String title,
    required String body,
    required double progress,
    required bool indeterminate,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      return false;
    }
    try {
      await _channel.invokeMethod<void>('show', {
        'title': title,
        'body': body,
        'progress': (progress.clamp(0, 1) * 100).round(),
        'indeterminate': indeterminate,
      });
      return true;
    } on MissingPluginException {
      // Native persistent notifications are available only on Android.
      return false;
    } on PlatformException {
      // A denied permission or an Android background restriction must not
      // interrupt the transfer itself.
      return false;
    }
  }

  Future<void> stop() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Native persistent notifications are available only on Android.
    } on PlatformException {
      // The service may already have been stopped by Android.
    }
  }

  void dispose() {
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
  }
}
