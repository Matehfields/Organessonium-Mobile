import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../l10n/app_locale.dart';
import '../l10n/app_strings.dart';

class NotificationProgressService {
  NotificationProgressService({this.messages});

  final AppLocalizations Function()? messages;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _available = true;
  final Map<int, Timer> _timers = {};
  final Map<int, Future<void> Function()> _pending = {};
  Future<void> _queue = Future<void>.value();

  Future<void> initialize() async {
    if (_initialized || !_available || kIsWeb || !Platform.isAndroid) {
      return;
    }
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_transfer'),
        ),
      );
      _initialized = true;
    } catch (_) {
      _available = false;
    }
  }

  Future<bool> requestPermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return false;
    }
    await initialize();
    if (!_available || !_initialized) {
      return false;
    }
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.requestNotificationsPermission() ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> showProgress({
    required int id,
    required String title,
    required String body,
    double? progress,
    bool ongoing = true,
  }) async {
    if (!ongoing) {
      await cancel(id);
      return;
    }
    if (kIsWeb || !Platform.isAndroid) return;
    _pending[id] = () =>
        _showNow(id: id, title: title, body: body, progress: progress);
    _timers.putIfAbsent(
      id,
      () => Timer(const Duration(milliseconds: 500), () {
        _timers.remove(id);
        final update = _pending.remove(id);
        if (update != null) {
          _queue = _queue.then((_) => update()).catchError((_) {});
        }
      }),
    );
  }

  Future<void> _showNow({
    required int id,
    required String title,
    required String body,
    double? progress,
  }) async {
    await initialize();
    if (!_available || !_initialized) return;
    final value = ((progress ?? 0) * 100).round().clamp(0, 100);
    final strings = messages?.call() ?? appMessages('en');
    await _plugin.show(
      id: id,
      title: title,
      body: progress == null ? body : strings.notificationProgress(value, body),
      payload: 'transfers',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'organessonium_transfers',
          strings.notificationChannelName,
          channelDescription: strings.notificationChannelDescription,
          importance: Importance.low,
          priority: Priority.low,
          onlyAlertOnce: true,
          ongoing: true,
          autoCancel: false,
          timeoutAfter: 300000,
          showProgress: true,
          maxProgress: 100,
          progress: value,
          indeterminate: progress == null,
          playSound: false,
          enableVibration: false,
        ),
      ),
    );
  }

  Future<void> cancel(int id) async {
    _timers.remove(id)?.cancel();
    _pending.remove(id);
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    _queue = _queue
        .then((_) async {
          await initialize();
          if (!_available || !_initialized) return;
          await _plugin.cancel(id: id);
        })
        .catchError((_) {});
    await _queue;
  }

  int idFor(String value) => value.hashCode & 0x7fffffff;
}
