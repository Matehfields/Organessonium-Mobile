import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureTokenStore {
  static const _tokenKey = 'organessonium_bot_token';

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false, migrateWithBackup: true),
  );
  bool _needsReentry = false;

  bool get needsReentry => _needsReentry;

  Future<String> readBotToken() async {
    try {
      final token = await _storage.read(key: _tokenKey);
      _needsReentry = false;
      return token ?? '';
    } on PlatformException catch (error) {
      final details = error.details;
      if (defaultTargetPlatform != TargetPlatform.android ||
          error.code != 'Exception encountered' ||
          details is! String ||
          !details.contains('javax.crypto.AEADBadTagException')) {
        rethrow;
      }
      // Keep the stored bytes until the user reconnects with a valid token.
      _needsReentry = true;
      return '';
    }
  }

  Future<void> writeBotToken(String token) async {
    await _storage.write(key: _tokenKey, value: token.trim());
    _needsReentry = false;
  }

  Future<void> deleteBotToken() {
    return _storage.delete(key: _tokenKey);
  }
}
