import 'dart:io';

import 'package:flutter/services.dart';

import '../models/device_identity.dart';
import '../models/organessonium_file.dart';
import '../storage/local_database.dart';

class DeviceIdentityService {
  DeviceIdentityService(this._database);

  static const _channel = MethodChannel('organessonium/device');
  static const _nameKey = 'synchronized_device_name';
  static const _typeKey = 'synchronized_device_type';

  final LocalDatabase _database;

  Future<DeviceIdentity> resolveAndPersist() async {
    final identity = await _resolvePlatform();
    await _database.savePreferences({
      _nameKey: identity.name,
      _typeKey: identity.type.name,
    });
    return identity;
  }

  Future<DeviceIdentity> loadPersistedOrFallback() async {
    try {
      final preferences = await _database.loadPreferences();
      final name = preferences[_nameKey]?.trim() ?? '';
      final type = parseOrganessoniumDeviceType(preferences[_typeKey]);
      if (name.isNotEmpty && type != null) {
        return DeviceIdentity(name: name, type: type);
      }
    } catch (_) {
      // Background workers can continue with a platform identity.
    }
    return DeviceIdentity.platformFallback();
  }

  Future<DeviceIdentity> _resolvePlatform() async {
    if (Platform.isAndroid) {
      try {
        final value = await _channel.invokeMapMethod<String, dynamic>(
          'identity',
        );
        final name = value?['name']?.toString().trim() ?? '';
        final type = parseOrganessoniumDeviceType(value?['type']);
        if (name.isNotEmpty && type != null) {
          return DeviceIdentity(name: name, type: type);
        }
      } on PlatformException {
        // Fall through to a deterministic platform identity.
      } on MissingPluginException {
        // Background engines do not host MainActivity's custom channel.
      }
    }
    return DeviceIdentity.platformFallback();
  }
}
