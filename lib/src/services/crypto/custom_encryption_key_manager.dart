// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/helpers.dart';
import 'package:flutter/foundation.dart' show compute;

import '../../storage/secure_encryption_key_store.dart';
import 'encryption_key_resolver.dart';

abstract interface class CustomEncryptionKeyDeriver {
  Future<Uint8List> derive({
    required String passphrase,
    required Uint8List salt,
  });
}

class Pbkdf2CustomEncryptionKeyDeriver implements CustomEncryptionKeyDeriver {
  static const iterations = 600000;
  final _algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );

  @override
  Future<Uint8List> derive({
    required String passphrase,
    required Uint8List salt,
  }) async {
    if (passphrase.trim().isEmpty || salt.length != 16) {
      throw ArgumentError('A password and a 16-byte salt are required.');
    }
    final key = await _algorithm.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    try {
      return Uint8List.fromList(await key.extractBytes());
    } finally {
      key.destroy();
    }
  }
}

class Argon2idCustomEncryptionKeyDeriver implements CustomEncryptionKeyDeriver {
  Argon2idCustomEncryptionKeyDeriver()
    : _algorithm = Argon2id(
        parallelism: parallelism,
        memory: memoryKiB,
        iterations: iterations,
        hashLength: outputLength,
      );

  static const int parallelism = 1;
  static const int memoryKiB = 19456;
  static const int iterations = 2;
  static const int outputLength = 32;
  static const int saltLength = 16;

  final Argon2id _algorithm;

  @override
  Future<Uint8List> derive({
    required String passphrase,
    required Uint8List salt,
  }) async {
    if (passphrase.trim().isEmpty) {
      throw ArgumentError(
        'The custom encryption passphrase cannot be empty.',
        'passphrase',
      );
    }
    if (salt.length != saltLength) {
      throw ArgumentError.value(
        salt.length,
        'salt.length',
        'Argon2id salt must contain exactly $saltLength bytes.',
      );
    }

    final derivedKey = await _algorithm.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    try {
      final bytes = Uint8List.fromList(await derivedKey.extractBytes());
      if (bytes.length != outputLength) {
        _zeroize(bytes);
        throw StateError('Argon2id returned an unexpected key length.');
      }
      return bytes;
    } finally {
      derivedKey.destroy();
    }
  }
}

abstract interface class SecureRandomByteSource {
  Uint8List nextBytes(int length);
}

class DartSecureRandomByteSource implements SecureRandomByteSource {
  DartSecureRandomByteSource() : _random = Random.secure();

  final Random _random;

  @override
  Uint8List nextBytes(int length) {
    if (length <= 0) {
      throw ArgumentError.value(length, 'length', 'Length must be positive.');
    }
    return Uint8List.fromList(
      List<int>.generate(length, (_) => _random.nextInt(256)),
    );
  }
}

class EncryptionKeyNotFoundException implements Exception {
  const EncryptionKeyNotFoundException(this.keyId);

  final String keyId;

  @override
  String toString() => 'Encryption key not found: $keyId';
}

class NoActiveEncryptionKeyException implements Exception {
  const NoActiveEncryptionKeyException();

  @override
  String toString() => 'No active encryption key is configured.';
}

class InvalidEncryptionRecoveryFileException implements Exception {
  const InvalidEncryptionRecoveryFileException(this.reason);

  final String reason;

  @override
  String toString() => 'Invalid encryption recovery file: $reason';
}

class CustomEncryptionKeyManager {
  CustomEncryptionKeyManager({
    required EncryptionKeyStore keyStore,
    CustomEncryptionKeyDeriver? keyDeriver,
    SecureRandomByteSource? randomSource,
  }) : _keyStore = keyStore,
       _keyDeriver = keyDeriver ?? Pbkdf2CustomEncryptionKeyDeriver(),
       _randomSource = randomSource ?? DartSecureRandomByteSource();

  static const int masterKeyLength = 32;
  static const int saltLength = 16;
  static const String recoveryFileExtension = '.organessonium-key';
  static const int recoveryFormatVersion = 1;
  static const List<int> _recoveryMagic = <int>[
    0x4f,
    0x52,
    0x47,
    0x4b,
    0x45,
    0x59,
  ]; // ORGKEY
  static const int _recoveryMagicLength = 6;
  static const int _recoveryHeaderLength =
      _recoveryMagicLength + 1 + masterKeyLength;
  static const int legacyRecoveryFileLength = _recoveryHeaderLength + 32;
  static const int recoveryFileLength = 85;
  static const int oek1RecoveryFileLength = 70;
  static const int _protectedHeaderLength = 25;
  static const int _recoveryIterations = 600000;
  static const int maximumRecoveryPasswordLength = 1024;
  static const _protectedRecoveryMagic = [0x4f, 0x45, 0x4b, 0x32]; // OEK2
  static const _desktopRecoveryMagic = [0x4f, 0x45, 0x4b, 0x31]; // OEK1

  final EncryptionKeyStore _keyStore;
  final CustomEncryptionKeyDeriver _keyDeriver;
  final SecureRandomByteSource _randomSource;

  Future<String> deriveAndStore({
    required String passphrase,
    bool makeActive = true,
  }) async {
    if (passphrase.trim().isEmpty) {
      throw ArgumentError(
        'The custom encryption passphrase cannot be empty.',
        'passphrase',
      );
    }

    final salt = _randomSource.nextBytes(saltLength);
    if (salt.length != saltLength) {
      throw StateError('The secure random source returned an invalid salt.');
    }

    Uint8List? masterKey;
    try {
      masterKey = await _keyDeriver.derive(passphrase: passphrase, salt: salt);
      _validateMasterKey(masterKey);
      final keyId = calculateKeyId(masterKey);
      await _keyStore.writeKey(keyId: keyId, keyBytes: masterKey);
      if (makeActive) {
        await _keyStore.setActiveKeyId(keyId);
      }
      return keyId;
    } finally {
      _zeroize(salt);
      if (masterKey != null) {
        _zeroize(masterKey);
      }
    }
  }

  Future<List<String>> listKeyIds() => _keyStore.listKeyIds();

  Future<String?> activeKeyId() => _keyStore.readActiveKeyId();

  Future<void> activateKey(String keyId) async {
    final key = await _keyStore.readKey(keyId);
    if (key == null) {
      throw EncryptionKeyNotFoundException(keyId);
    }
    _zeroize(key);
    await _keyStore.setActiveKeyId(keyId);
  }

  Future<Uint8List> resolveKey(String keyId) async {
    final key = await _keyStore.readKey(keyId);
    if (key == null) {
      throw EncryptionKeyNotFoundException(keyId);
    }
    try {
      _validateMasterKey(key);
      if (calculateKeyId(key) != keyId) {
        throw StateError('Stored encryption key does not match its key ID.');
      }
      return Uint8List.fromList(key);
    } finally {
      _zeroize(key);
    }
  }

  Future<Uint8List> resolveActiveKey() async {
    final keyId = await _keyStore.readActiveKeyId();
    if (keyId == null) {
      throw const NoActiveEncryptionKeyException();
    }
    return resolveKey(keyId);
  }

  Future<void> removeKey(String keyId) => _keyStore.deleteKey(keyId);

  Future<Uint8List> exportRecovery(
    String keyId, {
    required String password,
  }) async {
    final masterKey = await resolveKey(keyId);
    try {
      if (password.trim().isEmpty) {
        throw const InvalidEncryptionRecoveryFileException('password required');
      }
      if (password.length > maximumRecoveryPasswordLength) {
        throw const InvalidEncryptionRecoveryFileException('password too long');
      }
      final header = Uint8List(_protectedHeaderLength)
        ..setRange(0, 4, _protectedRecoveryMagic)
        ..[4] = 1
        ..setRange(9, 25, _randomSource.nextBytes(saltLength));
      ByteData.sublistView(header).setUint32(5, _recoveryIterations);
      final nonce = _randomSource.nextBytes(12);
      final key = await _recoveryKey(password, header, _recoveryIterations);
      try {
        final box = await AesGcm.with256bits().encrypt(
          masterKey,
          secretKey: key,
          nonce: nonce,
          aad: header,
        );
        return Uint8List.fromList([
          ...header,
          ...nonce,
          ...box.cipherText,
          ...box.mac.bytes,
        ]);
      } finally {
        key.destroy();
      }
    } finally {
      _zeroize(masterKey);
    }
  }

  Future<String> importRecovery(
    Uint8List recoveryBytes, {
    bool makeActive = true,
    String? password,
  }) async {
    final masterKey = await _decodeRecovery(recoveryBytes, password);
    try {
      final keyId = calculateKeyId(masterKey);
      await _keyStore.writeKey(keyId: keyId, keyBytes: masterKey);
      if (makeActive) {
        await _keyStore.setActiveKeyId(keyId);
      }
      return keyId;
    } finally {
      _zeroize(masterKey);
    }
  }

  static String calculateKeyId(List<int> masterKey) {
    _validateMasterKey(masterKey);
    return base64Url
        .encode(sha256.convert(masterKey).bytes)
        .replaceAll('=', '');
  }

  static Future<SecretKeyData> _recoveryKey(
    String password,
    Uint8List header,
    int iterations,
  ) async {
    final bytes = await compute(_deriveRecoveryKey, (
      password,
      Uint8List.sublistView(header, 9, 25),
      iterations,
    ), debugLabel: 'derive-recovery-key');
    return SecretKeyData(bytes, overwriteWhenDestroyed: true);
  }

  static Future<Uint8List> _deriveRecoveryKey(
    (String, Uint8List, int) input,
  ) async {
    final (password, salt, iterations) = input;
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    try {
      return Uint8List.fromList(await key.extractBytes());
    } finally {
      key.destroy();
    }
  }

  static Future<Uint8List> _decodeRecovery(
    Uint8List recoveryBytes,
    String? password,
  ) async {
    if (recoveryBytes.length == recoveryFileLength) {
      final header = Uint8List.sublistView(
        recoveryBytes,
        0,
        _protectedHeaderLength,
      );
      final iterations = ByteData.sublistView(header).getUint32(5);
      if (!_constantTimeEquals(header.sublist(0, 4), _protectedRecoveryMagic) ||
          header[4] != 1 ||
          iterations < 100000 ||
          iterations > 2000000) {
        throw const InvalidEncryptionRecoveryFileException(
          'invalid OEK2 header',
        );
      }
      if (password == null || password.isEmpty) {
        throw const InvalidEncryptionRecoveryFileException('password required');
      }
      if (password.length > maximumRecoveryPasswordLength) {
        throw const InvalidEncryptionRecoveryFileException('password too long');
      }
      final key = await _recoveryKey(password, header, iterations);
      try {
        final unwrapped = await AesGcm.with256bits().decrypt(
          SecretBox(
            Uint8List.sublistView(recoveryBytes, 37, 69),
            nonce: Uint8List.sublistView(recoveryBytes, 25, 37),
            mac: Mac(Uint8List.sublistView(recoveryBytes, 69)),
          ),
          secretKey: key,
          aad: header,
        );
        try {
          return Uint8List.fromList(unwrapped);
        } finally {
          if (unwrapped is Uint8List) {
            try {
              _zeroize(unwrapped);
            } on UnsupportedError {
              // Some native providers expose a read-only result.
            }
          }
        }
      } on SecretBoxAuthenticationError {
        throw const InvalidEncryptionRecoveryFileException(
          'OEK2 authentication failed',
        );
      } finally {
        key.destroy();
      }
    }
    if (recoveryBytes.length == oek1RecoveryFileLength) {
      if (!_constantTimeEquals(
            recoveryBytes.sublist(0, 4),
            _desktopRecoveryMagic,
          ) ||
          recoveryBytes[4] != recoveryFormatVersion ||
          recoveryBytes[5] != masterKeyLength) {
        throw const InvalidEncryptionRecoveryFileException(
          'invalid OEK1 header',
        );
      }
      final key = Uint8List.fromList(recoveryBytes.sublist(6, 38));
      final expected = (await Hmac.sha256().calculateMac(
        recoveryBytes.sublist(0, 38),
        secretKey: SecretKey(key),
      )).bytes;
      if (!_constantTimeEquals(expected, recoveryBytes.sublist(38))) {
        _zeroize(key);
        throw const InvalidEncryptionRecoveryFileException(
          'OEK1 authentication failed',
        );
      }
      return key;
    }
    if (recoveryBytes.length != legacyRecoveryFileLength) {
      throw const InvalidEncryptionRecoveryFileException(
        'unexpected file length',
      );
    }

    final magic = recoveryBytes.sublist(0, _recoveryMagic.length);
    if (!_constantTimeEquals(magic, _recoveryMagic)) {
      throw const InvalidEncryptionRecoveryFileException('invalid magic');
    }

    final version = recoveryBytes[_recoveryMagic.length];
    if (version != recoveryFormatVersion) {
      throw InvalidEncryptionRecoveryFileException(
        'unsupported version $version',
      );
    }

    final header = recoveryBytes.sublist(0, _recoveryHeaderLength);
    final expectedChecksum = sha256.convert(header).bytes;
    final storedChecksum = recoveryBytes.sublist(_recoveryHeaderLength);
    if (!_constantTimeEquals(storedChecksum, expectedChecksum)) {
      throw const InvalidEncryptionRecoveryFileException(
        'structural checksum mismatch',
      );
    }

    return Uint8List.fromList(
      recoveryBytes.sublist(_recoveryMagic.length + 1, _recoveryHeaderLength),
    );
  }

  static void _validateMasterKey(List<int> masterKey) {
    if (masterKey.length != masterKeyLength) {
      throw ArgumentError.value(
        masterKey.length,
        'masterKey.length',
        'Encryption master keys must contain exactly $masterKeyLength bytes.',
      );
    }
  }

  static bool _constantTimeEquals(List<int> left, List<int> right) {
    return constantTimeBytesEquality.equals(left, right);
  }
}

class CustomEncryptionKeyManagerMasterKeyProvider
    implements HistoricalCustomEncryptionMasterKeyProvider {
  const CustomEncryptionKeyManagerMasterKeyProvider(this._manager);

  final CustomEncryptionKeyManager _manager;

  @override
  Future<List<String>> historicalKeyIds() async {
    final active = await _manager.activeKeyId();
    return (await _manager.listKeyIds()).where((id) => id != active).toList();
  }

  @override
  Future<SecretKey> loadMasterKey({required String keyId}) async {
    final masterKey = keyId.isEmpty
        ? await _manager.resolveActiveKey()
        : await _manager.resolveKey(keyId);
    try {
      return SecretKeyData(
        Uint8List.fromList(masterKey),
        overwriteWhenDestroyed: true,
      );
    } finally {
      _zeroize(masterKey);
    }
  }
}

void _zeroize(Uint8List bytes) {
  bytes.fillRange(0, bytes.length, 0);
}
