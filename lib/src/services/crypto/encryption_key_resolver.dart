import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../models/encryption_metadata.dart';
import 'encryption_exceptions.dart';

enum EncryptionPayloadRole {
  original(1),
  preview(2),
  videoPreview(3);

  const EncryptionPayloadRole(this.code);

  final int code;

  static EncryptionPayloadRole? fromCode(int code) {
    for (final role in values) {
      if (role.code == code) {
        return role;
      }
    }
    return null;
  }
}

abstract interface class EncryptionMasterKeyProvider {
  Future<SecretKey> loadMasterKey();
}

/// Supplies the legacy standard key when configured in a private build.
class StandardMasterKeyProvider implements EncryptionMasterKeyProvider {
  StandardMasterKeyProvider._();

  static final StandardMasterKeyProvider instance =
      StandardMasterKeyProvider._();

  static const _encodedMasterKey = String.fromEnvironment(
    'ORGANESSONIUM_LEGACY_MASTER_KEY',
  );

  final SecretKey? _masterKey = _loadConfiguredKey();

  bool get available => _masterKey != null;

  static SecretKey? _loadConfiguredKey() {
    if (_encodedMasterKey.isEmpty) return null;
    try {
      final bytes = base64.decode(_encodedMasterKey);
      return bytes.length == 32 ? SecretKey(bytes) : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<SecretKey> loadMasterKey() async {
    final key = _masterKey;
    if (key == null) {
      throw const EncryptionKeyException(
        'The legacy standard key must be supplied by a private build.',
      );
    }
    return key;
  }
}

abstract interface class CustomEncryptionMasterKeyProvider {
  Future<SecretKey> loadMasterKey({required String keyId});
}

abstract interface class HistoricalCustomEncryptionMasterKeyProvider
    implements CustomEncryptionMasterKeyProvider {
  Future<List<String>> historicalKeyIds();
}

abstract interface class EncryptionKeyResolver {
  Future<SecretKey> resolveKey({
    required EncryptionMode mode,
    required String? keyId,
    required String fileId,
    required List<int> salt,
  });
}

class HkdfEncryptionKeyResolver implements EncryptionKeyResolver {
  HkdfEncryptionKeyResolver({
    EncryptionMasterKeyProvider? standardMasterKeyProvider,
    CustomEncryptionMasterKeyProvider? customMasterKeyProvider,
  }) : _standardMasterKeyProvider =
           standardMasterKeyProvider ?? StandardMasterKeyProvider.instance,
       // ignore: prefer_initializing_formals
       _customMasterKeyProvider = customMasterKeyProvider;

  final EncryptionMasterKeyProvider _standardMasterKeyProvider;
  final CustomEncryptionMasterKeyProvider? _customMasterKeyProvider;
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  Future<List<String>> historicalCustomKeyIds() async {
    final provider = _customMasterKeyProvider;
    return provider is HistoricalCustomEncryptionMasterKeyProvider
        ? (await provider.historicalKeyIds()).take(32).toList(growable: false)
        : const [];
  }

  @override
  Future<SecretKey> resolveKey({
    required EncryptionMode mode,
    required String? keyId,
    required String fileId,
    required List<int> salt,
  }) async {
    final normalizedFileId = fileId.trim();
    if (normalizedFileId.isEmpty) {
      throw const EncryptionKeyException(
        'A non-empty fileId is required to derive an encryption key.',
      );
    }
    if (salt.isEmpty) {
      throw const EncryptionKeyException(
        'A non-empty salt is required to derive an encryption key.',
      );
    }

    try {
      final masterKey = await _resolveMasterKey(mode: mode, keyId: keyId);
      try {
        return await _hkdf.deriveKey(
          secretKey: masterKey,
          nonce: salt,
          info: _fileKeyInfo(normalizedFileId),
        );
      } finally {
        if (mode == EncryptionMode.custom &&
            _customMasterKeyProvider
                is HistoricalCustomEncryptionMasterKeyProvider) {
          masterKey.destroy();
        }
      }
    } on EncryptionKeyException {
      rethrow;
    } catch (_) {
      throw const EncryptionKeyException(
        'Unable to derive the encryption key for this file.',
      );
    }
  }

  Future<SecretKey> _resolveMasterKey({
    required EncryptionMode mode,
    required String? keyId,
  }) {
    switch (mode) {
      case EncryptionMode.standard:
        return _standardMasterKeyProvider.loadMasterKey();
      case EncryptionMode.custom:
        final normalizedKeyId = keyId?.trim() ?? '';
        final provider = _customMasterKeyProvider;
        if (provider == null) {
          throw const EncryptionKeyException(
            'No custom encryption master key provider is configured.',
          );
        }
        return provider.loadMasterKey(keyId: normalizedKeyId);
    }
  }

  Uint8List _fileKeyInfo(String fileId) {
    final domain = utf8.encode('organessonium/file-key/v1');
    final encodedFileId = utf8.encode(fileId);
    final fileIdLength = ByteData(4)
      ..setUint32(0, encodedFileId.length, Endian.big);
    return Uint8List.fromList([
      ...domain,
      0,
      ...fileIdLength.buffer.asUint8List(),
      ...encodedFileId,
    ]);
  }
}
