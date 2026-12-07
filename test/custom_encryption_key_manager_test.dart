import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/crypto/custom_encryption_key_manager.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/crypto/metadata_key_provider.dart';
import 'package:organessonium/src/storage/secure_encryption_key_store.dart';

void main() {
  final vector =
      jsonDecode(
            File('test/fixtures/metadata-key-vector.json').readAsStringSync(),
          )
          as Map;
  test(
    'PBKDF2 master matches C# with UTF8 password and preserved spaces',
    () async {
      final bytes = await Pbkdf2CustomEncryptionKeyDeriver().derive(
        passphrase: vector['password'] as String,
        salt: base64.decode(vector['salt'] as String),
      );
      expect(bytes, base64.decode(vector['derivedKey'] as String));
    },
  );
  test('C# OEK1 imports the same raw master', () async {
    final manager = CustomEncryptionKeyManager(
      keyStore: _MemoryEncryptionKeyStore(),
    );
    final recovery = base64.decode(vector['recovery'] as String);
    await manager.importRecovery(recovery);
    expect(await manager.resolveActiveKey(), List.generate(32, (i) => i));
  });
  test('C# OEK2 and Android use the same authenticated bytes', () async {
    final password = vector['password'] as String;
    final expected = base64.decode(vector['protectedRecovery'] as String);
    final manager = CustomEncryptionKeyManager(
      keyStore: _MemoryEncryptionKeyStore(),
      randomSource: _QueuedSaltSource([
        Uint8List.fromList(List.generate(16, (i) => i)),
        Uint8List.fromList(List.generate(12, (i) => i + 16)),
      ]),
    );
    final id = await manager.importRecovery(expected, password: password);
    expect(await manager.resolveActiveKey(), List.generate(32, (i) => i));
    expect(await manager.exportRecovery(id, password: password), expected);
    await expectLater(
      manager.importRecovery(expected, password: 'wrong password'),
      throwsA(isA<InvalidEncryptionRecoveryFileException>()),
    );
    expect(await manager.activeKeyId(), id);
  });
  test(
    'legacy Custom metadata authenticates after the active key changes',
    () async {
      final manager = CustomEncryptionKeyManager(
        keyStore: _MemoryEncryptionKeyStore(),
        keyDeriver: const _HashingTestDeriver(),
        randomSource: _QueuedSaltSource([
          Uint8List.fromList(List.filled(16, 1)),
          Uint8List.fromList(List.filled(16, 2)),
        ]),
      );
      await manager.deriveAndStore(passphrase: 'first fixture passphrase');
      final codec = createMetadataCodec(
        writeKeyMode: () => 'custom',
        customKeyManager: manager,
      );
      const plaintext = '{"name":"folder fixture"}';
      final older = await codec.encode(plaintext);
      await manager.deriveAndStore(passphrase: 'second fixture passphrase');
      expect(await codec.decode(older), plaintext);
      final altered = jsonDecode(older) as Map;
      altered['tag'] = base64Encode(List.filled(16, 0));
      await expectLater(
        codec.decode(jsonEncode(altered)),
        throwsA(
          isA<MetadataCodecException>().having(
            (error) => error.error,
            'error',
            MetadataError.authenticationFailed,
          ),
        ),
      );
    },
  );

  test('adapts a stored custom master to SecretKey by keyId', () async {
    final manager = CustomEncryptionKeyManager(
      keyStore: _MemoryEncryptionKeyStore(),
      keyDeriver: const _HashingTestDeriver(),
      randomSource: _QueuedSaltSource(<Uint8List>[
        Uint8List.fromList(List<int>.filled(16, 0x2a)),
      ]),
    );
    final keyId = await manager.deriveAndStore(passphrase: 'adapter secret');
    final expected = await manager.resolveKey(keyId);
    final provider = CustomEncryptionKeyManagerMasterKeyProvider(manager);

    final secretKey = await provider.loadMasterKey(keyId: keyId);
    final resolved = Uint8List.fromList(await secretKey.extractBytes());

    expect(resolved, orderedEquals(expected));

    secretKey.destroy();
    expected.fillRange(0, expected.length, 0);
    resolved.fillRange(0, resolved.length, 0);
  });

  test('exports, removes, and imports the same custom master key', () async {
    final store = _MemoryEncryptionKeyStore();
    final manager = CustomEncryptionKeyManager(
      keyStore: store,
      keyDeriver: const _HashingTestDeriver(),
      randomSource: _QueuedSaltSource(<Uint8List>[
        Uint8List.fromList(List<int>.filled(16, 0x33)),
        Uint8List(16),
        Uint8List(12),
      ]),
    );

    final keyId = await manager.deriveAndStore(passphrase: 'recovery secret');
    final expectedKey = await manager.resolveKey(keyId);
    final recovery = await manager.exportRecovery(
      keyId,
      password: 'recovery secret',
    );

    expect(
      CustomEncryptionKeyManager.recoveryFileExtension,
      '.organessonium-key',
    );
    expect(recovery, hasLength(CustomEncryptionKeyManager.recoveryFileLength));
    expect(recovery.sublist(0, 4), orderedEquals(ascii.encode('OEK2')));
    expect(recovery[4], CustomEncryptionKeyManager.recoveryFormatVersion);
    expect(ByteData.sublistView(recovery).getUint32(5), 600000);

    await manager.removeKey(keyId);
    expect(await manager.activeKeyId(), isNull);
    await expectLater(
      manager.resolveKey(keyId),
      throwsA(isA<EncryptionKeyNotFoundException>()),
    );

    await expectLater(
      manager.importRecovery(recovery, password: "wrong password"),
      throwsA(isA<InvalidEncryptionRecoveryFileException>()),
    );
    final importedKeyId = await manager.importRecovery(
      recovery,
      password: 'recovery secret',
    );
    final importedKey = await manager.resolveActiveKey();

    expect(importedKeyId, keyId);
    expect(await manager.activeKeyId(), keyId);
    expect(importedKey, orderedEquals(expectedKey));

    expectedKey.fillRange(0, expectedKey.length, 0);
    importedKey.fillRange(0, importedKey.length, 0);
    recovery.fillRange(0, recovery.length, 0);
  });

  test(
    'rejects corrupted, truncated, extended, and unsupported recoveries',
    () async {
      final sourceManager = CustomEncryptionKeyManager(
        keyStore: _MemoryEncryptionKeyStore(),
        keyDeriver: const _HashingTestDeriver(),
        randomSource: _QueuedSaltSource(<Uint8List>[
          Uint8List.fromList(List<int>.filled(16, 0x44)),
          Uint8List(16),
          Uint8List(12),
        ]),
      );
      final keyId = await sourceManager.deriveAndStore(
        passphrase: 'source secret',
      );
      final recovery = await sourceManager.exportRecovery(
        keyId,
        password: 'recovery secret',
      );

      final corruptMagic = Uint8List.fromList(recovery);
      corruptMagic[0] ^= 0x01;
      final unsupportedVersion = Uint8List.fromList(recovery);
      unsupportedVersion[4] = 0xff;
      final corruptMaster = Uint8List.fromList(recovery);
      corruptMaster[7] ^= 0x01;
      final corruptChecksum = Uint8List.fromList(recovery);
      corruptChecksum[corruptChecksum.length - 1] ^= 0x01;
      final truncated = Uint8List.fromList(
        recovery.sublist(0, recovery.length - 1),
      );
      final extended = Uint8List.fromList(<int>[...recovery, 0]);

      final targetStore = _MemoryEncryptionKeyStore();
      final targetManager = CustomEncryptionKeyManager(
        keyStore: targetStore,
        keyDeriver: const _HashingTestDeriver(),
        randomSource: _QueuedSaltSource(<Uint8List>[]),
      );

      for (final invalidRecovery in <Uint8List>[
        corruptMagic,
        unsupportedVersion,
        corruptMaster,
        corruptChecksum,
        truncated,
        extended,
      ]) {
        await expectLater(
          targetManager.importRecovery(
            invalidRecovery,
            password: 'recovery secret',
          ),
          throwsA(isA<InvalidEncryptionRecoveryFileException>()),
        );
      }

      expect(await targetManager.listKeyIds(), isEmpty);
      recovery.fillRange(0, recovery.length, 0);
    },
  );
}

class _MemoryEncryptionKeyStore implements EncryptionKeyStore {
  final Map<String, Uint8List> _keys = <String, Uint8List>{};
  String? _activeKeyId;

  @override
  Future<void> writeKey({
    required String keyId,
    required Uint8List keyBytes,
  }) async {
    _keys[keyId] = Uint8List.fromList(keyBytes);
  }

  @override
  Future<Uint8List?> readKey(String keyId) async {
    final key = _keys[keyId];
    return key == null ? null : Uint8List.fromList(key);
  }

  @override
  Future<List<String>> listKeyIds() async {
    return _keys.keys.toList(growable: false)..sort();
  }

  @override
  Future<String?> readActiveKeyId() async => _activeKeyId;

  @override
  Future<void> setActiveKeyId(String? keyId) async {
    if (keyId != null && !_keys.containsKey(keyId)) {
      throw StateError('Cannot activate a missing key.');
    }
    _activeKeyId = keyId;
  }

  @override
  Future<void> deleteKey(String keyId) async {
    final removed = _keys.remove(keyId);
    if (removed != null) {
      removed.fillRange(0, removed.length, 0);
    }
    if (_activeKeyId == keyId) {
      _activeKeyId = null;
    }
  }
}

class _HashingTestDeriver implements CustomEncryptionKeyDeriver {
  const _HashingTestDeriver();

  @override
  Future<Uint8List> derive({
    required String passphrase,
    required Uint8List salt,
  }) async {
    final input = <int>[...utf8.encode(passphrase), 0, ...salt];
    return Uint8List.fromList(sha256.convert(input).bytes);
  }
}

class _QueuedSaltSource implements SecureRandomByteSource {
  _QueuedSaltSource(List<Uint8List> salts)
    : _salts = salts.map(Uint8List.fromList).toList();

  final List<Uint8List> _salts;

  @override
  Uint8List nextBytes(int length) {
    if (_salts.isEmpty) {
      throw StateError('No test salt remains.');
    }
    final salt = _salts.removeAt(0);
    if (salt.length != length) {
      throw StateError('Unexpected test salt length.');
    }
    return Uint8List.fromList(salt);
  }
}
