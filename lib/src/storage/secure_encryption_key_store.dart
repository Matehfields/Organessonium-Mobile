import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class EncryptionKeyStore {
  Future<void> writeKey({required String keyId, required Uint8List keyBytes});

  Future<Uint8List?> readKey(String keyId);

  Future<List<String>> listKeyIds();

  Future<String?> readActiveKeyId();

  Future<void> setActiveKeyId(String? keyId);

  Future<void> deleteKey(String keyId);
}

class SecureEncryptionKeyStore implements EncryptionKeyStore {
  SecureEncryptionKeyStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(
              storageNamespace: _androidStorageNamespace,
              migrateWithBackup: true,
              resetOnError: false,
            ),
          );

  static const int masterKeyLength = 32;
  static const String _androidStorageNamespace =
      'organessonium_encryption_keys';
  static const String _keyPrefix = 'master.v1.';
  static const String _activeKeyIdStorageKey = 'active-key-id.v1';
  static final RegExp _keyIdPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

  final FlutterSecureStorage _storage;

  @override
  Future<void> writeKey({
    required String keyId,
    required Uint8List keyBytes,
  }) async {
    _validateKeyId(keyId);
    if (keyBytes.length != masterKeyLength) {
      throw ArgumentError.value(
        keyBytes.length,
        'keyBytes.length',
        'Encryption master keys must contain exactly $masterKeyLength bytes.',
      );
    }

    await _storage.write(
      key: _storageKey(keyId),
      value: base64Url.encode(keyBytes),
    );
  }

  @override
  Future<Uint8List?> readKey(String keyId) async {
    _validateKeyId(keyId);
    final encoded = await _storage.read(key: _storageKey(keyId));
    if (encoded == null) {
      return null;
    }

    try {
      final decoded = base64Url.decode(encoded);
      if (decoded.length != masterKeyLength) {
        throw const FormatException('Unexpected encryption key length.');
      }
      return Uint8List.fromList(decoded);
    } on FormatException {
      throw StateError('Secure encryption key $keyId is corrupted.');
    }
  }

  @override
  Future<List<String>> listKeyIds() async {
    final stored = await _storage.readAll();
    final keyIds =
        stored.keys
            .where((key) => key.startsWith(_keyPrefix))
            .map((key) => key.substring(_keyPrefix.length))
            .where(_isValidKeyId)
            .toList(growable: false)
          ..sort();
    return keyIds;
  }

  @override
  Future<String?> readActiveKeyId() async {
    final keyId = await _storage.read(key: _activeKeyIdStorageKey);
    if (keyId == null || keyId.isEmpty) {
      return null;
    }
    if (!_isValidKeyId(keyId)) {
      throw StateError('The active encryption key identifier is corrupted.');
    }
    return keyId;
  }

  @override
  Future<void> setActiveKeyId(String? keyId) async {
    if (keyId == null) {
      await _storage.delete(key: _activeKeyIdStorageKey);
      return;
    }

    _validateKeyId(keyId);
    final exists = await _storage.containsKey(key: _storageKey(keyId));
    if (!exists) {
      throw StateError('Cannot activate an encryption key that is not stored.');
    }
    await _storage.write(key: _activeKeyIdStorageKey, value: keyId);
  }

  @override
  Future<void> deleteKey(String keyId) async {
    _validateKeyId(keyId);
    if (await readActiveKeyId() == keyId) {
      await _storage.delete(key: _activeKeyIdStorageKey);
    }
    await _storage.delete(key: _storageKey(keyId));
  }

  static String _storageKey(String keyId) => '$_keyPrefix$keyId';

  static bool _isValidKeyId(String keyId) => _keyIdPattern.hasMatch(keyId);

  static void _validateKeyId(String keyId) {
    if (!_isValidKeyId(keyId)) {
      throw ArgumentError.value(keyId, 'keyId', 'Invalid encryption key ID.');
    }
  }
}
