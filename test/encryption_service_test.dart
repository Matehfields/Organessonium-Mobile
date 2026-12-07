import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';

void main() {
  late EncryptionService service;
  late EncryptionMetadata metadata;

  setUp(() {
    service = EncryptionService(
      cipher: AesGcm.with256bits(nonceLength: EncryptionService.nonceLength),
    );
    metadata = EncryptionMetadata(
      version: EncryptionService.envelopeVersion,
      mode: EncryptionMode.standard,
      salt: service.generateFileSalt(),
    );
  });

  test('roundtrips every role with one shared file salt', () async {
    final plaintext = Uint8List.fromList(
      List<int>.generate(4096, (index) => index % 251),
    );
    final expectedSalt = _decodeSalt(metadata.salt);

    for (final role in EncryptionPayloadRole.values) {
      final encrypted = await service.encryptBytes(
        plaintext,
        fileId: 'file-roundtrip',
        metadata: metadata,
        role: role,
        chunkIndex: 2,
        chunkCount: 3,
      );
      final header = service.inspectEnvelope(encrypted);
      final decrypted = await service.decryptBytes(
        encrypted,
        fileId: 'file-roundtrip',
        metadata: metadata,
        expectedRole: role,
        expectedChunkIndex: 2,
        expectedChunkCount: 3,
      );

      expect(header.version, EncryptionService.envelopeVersion);
      expect(header.role, role);
      expect(header.chunkIndex, 2);
      expect(header.salt, orderedEquals(expectedSalt));
      expect(header.plaintextLength, plaintext.length);
      expect(header.nonce, hasLength(EncryptionService.nonceLength));
      expect(decrypted, orderedEquals(plaintext));
    }
  });

  test(
    'roundtrips files through native-sized encrypt and decrypt calls',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'organessonium_encryption_test_',
      );
      final source = File(
        '${directory.path}${Platform.pathSeparator}source.bin',
      );
      final encrypted = File(
        '${directory.path}${Platform.pathSeparator}encrypted.bin',
      );
      final decrypted = File(
        '${directory.path}${Platform.pathSeparator}decrypted.bin',
      );
      final plaintext = Uint8List.fromList(
        List<int>.generate(16384, (index) => (index * 7) % 256),
      );

      try {
        await source.writeAsBytes(plaintext, flush: true);
        await service.encryptFile(
          source: source,
          destination: encrypted,
          fileId: 'file-roundtrip',
          metadata: metadata,
          role: EncryptionPayloadRole.original,
        );
        await service.decryptFile(
          source: encrypted,
          destination: decrypted,
          fileId: 'file-roundtrip',
          metadata: metadata,
          expectedRole: EncryptionPayloadRole.original,
        );

        expect(await decrypted.readAsBytes(), orderedEquals(plaintext));
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  test('uses different nonces while retaining the file salt', () async {
    final first = await service.encryptBytes(
      const [1, 2, 3, 4],
      fileId: 'file-nonce',
      metadata: metadata,
      role: EncryptionPayloadRole.preview,
    );
    final second = await service.encryptBytes(
      const [1, 2, 3, 4],
      fileId: 'file-nonce',
      metadata: metadata,
      role: EncryptionPayloadRole.preview,
    );

    final firstHeader = service.inspectEnvelope(first);
    final secondHeader = service.inspectEnvelope(second);
    expect(firstHeader.salt, orderedEquals(secondHeader.salt));
    expect(firstHeader.nonce, hasLength(12));
    expect(secondHeader.nonce, hasLength(12));
    expect(firstHeader.nonce, isNot(orderedEquals(secondHeader.nonce)));
  });

  test(
    'derives different file keys for different file ids and salts',
    () async {
      final resolver = HkdfEncryptionKeyResolver();
      final firstSalt = _decodeSalt(metadata.salt);
      final secondSalt = _decodeSalt(service.generateFileSalt());
      final firstKey = await resolver.resolveKey(
        mode: EncryptionMode.standard,
        keyId: null,
        fileId: 'file-a',
        salt: firstSalt,
      );
      final differentFileKey = await resolver.resolveKey(
        mode: EncryptionMode.standard,
        keyId: null,
        fileId: 'file-b',
        salt: firstSalt,
      );
      final differentSaltKey = await resolver.resolveKey(
        mode: EncryptionMode.standard,
        keyId: null,
        fileId: 'file-a',
        salt: secondSalt,
      );
      final repeatedKey = await HkdfEncryptionKeyResolver().resolveKey(
        mode: EncryptionMode.standard,
        keyId: null,
        fileId: 'file-a',
        salt: firstSalt,
      );

      final firstBytes = await firstKey.extractBytes();
      expect(await repeatedKey.extractBytes(), orderedEquals(firstBytes));
      expect(
        await differentFileKey.extractBytes(),
        isNot(orderedEquals(firstBytes)),
      );
      expect(
        await differentSaltKey.extractBytes(),
        isNot(orderedEquals(firstBytes)),
      );
    },
  );

  test('does not fall back to the standard key for custom metadata', () async {
    final customMetadata = EncryptionMetadata(
      version: EncryptionService.envelopeVersion,
      mode: EncryptionMode.custom,
      salt: service.generateFileSalt(),
      keyId: 'custom-key',
    );

    await expectLater(
      service.encryptBytes(
        const [1, 2, 3],
        fileId: 'custom-file',
        metadata: customMetadata,
        role: EncryptionPayloadRole.original,
      ),
      throwsA(isA<EncryptionKeyException>()),
    );
  });

  test('rejects zero-based chunk indexes', () async {
    await expectLater(
      service.encryptBytes(
        const [1],
        fileId: 'file-index',
        metadata: metadata,
        role: EncryptionPayloadRole.original,
        chunkIndex: 0,
      ),
      throwsA(isA<EncryptionFormatException>()),
    );
  });

  test('reports authentication failure when ciphertext is modified', () async {
    final encrypted = await service.encryptBytes(
      List<int>.generate(64, (index) => index),
      fileId: 'file-authentication',
      metadata: metadata,
      role: EncryptionPayloadRole.videoPreview,
    );
    final tampered = Uint8List.fromList(encrypted);
    tampered[EncryptionService.envelopeHeaderLength + 7] ^= 0x01;

    await expectLater(
      service.decryptBytes(
        tampered,
        fileId: 'file-authentication',
        metadata: metadata,
      ),
      throwsA(isA<EncryptionAuthenticationException>()),
    );
  });

  test('reports a size failure when the envelope is truncated', () async {
    final encrypted = await service.encryptBytes(
      const [10, 20, 30, 40, 50],
      fileId: 'file-truncated',
      metadata: metadata,
      role: EncryptionPayloadRole.original,
    );
    final truncated = encrypted.sublist(0, encrypted.length - 1);

    await expectLater(
      service.decryptBytes(
        truncated,
        fileId: 'file-truncated',
        metadata: metadata,
      ),
      throwsA(isA<EncryptionSizeException>()),
    );
  });
  test('reconstructs multiple encrypted chunks byte for byte', () async {
    final original = Uint8List.fromList(
      List<int>.generate(24577, (index) => (index * 31) % 256),
    );
    final plaintextChunks = <Uint8List>[
      Uint8List.sublistView(original, 0, 8192),
      Uint8List.sublistView(original, 8192, 16384),
      Uint8List.sublistView(original, 16384),
    ];
    final encryptedChunks = <Uint8List>[];

    for (var index = 0; index < plaintextChunks.length; index++) {
      encryptedChunks.add(
        await service.encryptBytes(
          plaintextChunks[index],
          fileId: 'file-multipart',
          metadata: metadata,
          role: EncryptionPayloadRole.original,
          chunkIndex: index + 1,
          chunkCount: plaintextChunks.length,
        ),
      );
    }

    final nonces = encryptedChunks
        .map((chunk) => base64Url.encode(service.inspectEnvelope(chunk).nonce))
        .toSet();
    final reconstructed = BytesBuilder(copy: false);
    for (var index = 0; index < encryptedChunks.length; index++) {
      reconstructed.add(
        await service.decryptBytes(
          encryptedChunks[index],
          fileId: 'file-multipart',
          metadata: metadata,
          expectedRole: EncryptionPayloadRole.original,
          expectedChunkIndex: index + 1,
          expectedChunkCount: encryptedChunks.length,
        ),
      );
    }

    expect(nonces, hasLength(encryptedChunks.length));
    expect(reconstructed.takeBytes(), orderedEquals(original));
  });

  test(
    'custom key A opens while different key material cannot authenticate',
    () async {
      final keyA = SecretKey(List<int>.filled(32, 0x2a));
      final keyB = SecretKey(List<int>.filled(32, 0x7c));
      final serviceA = EncryptionService(
        cipher: AesGcm.with256bits(nonceLength: EncryptionService.nonceLength),
        keyResolver: HkdfEncryptionKeyResolver(
          customMasterKeyProvider: _TestCustomMasterKeyProvider(keyA),
        ),
      );
      final serviceB = EncryptionService(
        cipher: AesGcm.with256bits(nonceLength: EncryptionService.nonceLength),
        keyResolver: HkdfEncryptionKeyResolver(
          customMasterKeyProvider: _TestCustomMasterKeyProvider(keyB),
        ),
      );
      final customMetadata = EncryptionMetadata(
        version: EncryptionService.envelopeVersion,
        mode: EncryptionMode.custom,
        salt: serviceA.generateFileSalt(),
        keyId: 'same-key-id',
      );
      final encrypted = await serviceA.encryptBytes(
        const [4, 8, 15, 16, 23, 42],
        fileId: 'custom-file',
        metadata: customMetadata,
        role: EncryptionPayloadRole.original,
      );

      expect(
        await serviceA.decryptBytes(
          encrypted,
          fileId: 'custom-file',
          metadata: customMetadata,
        ),
        orderedEquals(const [4, 8, 15, 16, 23, 42]),
      );
      await expectLater(
        serviceB.decryptBytes(
          encrypted,
          fileId: 'custom-file',
          metadata: customMetadata,
        ),
        throwsA(isA<EncryptionAuthenticationException>()),
      );

      keyA.destroy();
      keyB.destroy();
    },
  );
}

class _TestCustomMasterKeyProvider
    implements CustomEncryptionMasterKeyProvider {
  const _TestCustomMasterKeyProvider(this.key);

  final SecretKey key;

  @override
  Future<SecretKey> loadMasterKey({required String keyId}) async => key;
}

Uint8List _decodeSalt(String encoded) {
  final value = encoded.trim();
  final padding = (4 - value.length % 4) % 4;
  return Uint8List.fromList(base64Url.decode('$value${'=' * padding}'));
}
