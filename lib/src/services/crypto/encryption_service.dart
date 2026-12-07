import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/services.dart';

import '../../config/discord_limits.dart';
import '../../models/encryption_metadata.dart';
import '../../models/content_checksums.dart';
import 'encryption_exceptions.dart';
import 'encryption_key_resolver.dart';

export 'encryption_exceptions.dart';
export 'encryption_key_resolver.dart';

class EncryptionEnvelopeHeader {
  const EncryptionEnvelopeHeader({
    required this.version,
    required this.role,
    required this.chunkIndex,
    required this.chunkCount,
    required this.plaintextLength,
    required this.salt,
    required this.nonce,
  });

  final int version;
  final EncryptionPayloadRole role;
  final int chunkIndex;
  final int chunkCount;
  final int plaintextLength;
  final Uint8List salt;
  final Uint8List nonce;
}

class EncryptionService {
  EncryptionService({EncryptionKeyResolver? keyResolver, AesGcm? cipher})
    : _keyResolver = keyResolver ?? HkdfEncryptionKeyResolver(),
      _cipher = cipher ?? _defaultCipher(),
      _secureRandom = Random.secure();

  static const envelopeVersion = 1;
  static const nonceLength = 12;
  static const saltLength = 16;
  static const authenticationTagLength = 16;
  static const envelopeHeaderLength = 54;
  static const minimumEnvelopeLength =
      envelopeHeaderLength + authenticationTagLength;

  /// Keeps the complete encrypted envelope within Discord's attachment limit.
  static const maximumPlaintextLength =
      discordMaxChunkSizeBytes - minimumEnvelopeLength;

  static const _magic = <int>[0x4f, 0x52, 0x47, 0x41, 0x45, 0x53, 0x47, 0x43];

  static const _versionOffset = 8;
  static const _roleOffset = 9;
  static const _chunkIndexOffset = 10;
  static const _chunkCountOffset = 14;
  static const _plaintextLengthOffset = 18;
  static const _saltOffset = 26;
  static const _nonceOffset = _saltOffset + saltLength;

  final EncryptionKeyResolver _keyResolver;
  final AesGcm _cipher;
  final Random _secureRandom;

  static AesGcm _defaultCipher() {
    if (Platform.isAndroid) {
      return FlutterAesGcm.with256bits();
    }
    return AesGcm.with256bits(nonceLength: nonceLength);
  }

  String generateFileSalt() {
    return base64Url.encode(_randomBytes(saltLength)).replaceAll('=', '');
  }

  Future<Uint8List> encryptBytes(
    List<int> plaintext, {
    required String fileId,
    required EncryptionMetadata metadata,
    required EncryptionPayloadRole role,
    int chunkIndex = 1,
    int chunkCount = 1,
  }) async {
    _validatePlaintextLength(plaintext.length);
    _validateChunkPosition(chunkIndex, chunkCount);
    final fileSalt = _decodeFileSalt(metadata);
    final nonce = Uint8List.fromList(_cipher.newNonce());
    if (nonce.length != nonceLength) {
      throw const EncryptionSizeException(
        'AES-GCM generated an unexpected nonce length.',
      );
    }
    final header = _encodeHeader(
      role: role,
      chunkIndex: chunkIndex,
      chunkCount: chunkCount,
      plaintextLength: plaintext.length,
      salt: fileSalt,
      nonce: nonce,
    );
    final key = await _resolveKey(
      metadata: metadata,
      fileId: fileId,
      salt: fileSalt,
    );

    try {
      final secretBox = await _cipher.encrypt(
        plaintext,
        secretKey: key,
        nonce: nonce,
        aad: header,
      );
      _validateCipherOutput(
        plaintextLength: plaintext.length,
        ciphertextLength: secretBox.cipherText.length,
        tagLength: secretBox.mac.bytes.length,
      );
      final output = Uint8List(
        header.length +
            secretBox.cipherText.length +
            secretBox.mac.bytes.length,
      );
      var offset = 0;
      output.setRange(offset, offset += header.length, header);
      output.setRange(
        offset,
        offset += secretBox.cipherText.length,
        secretBox.cipherText,
      );
      output.setRange(offset, output.length, secretBox.mac.bytes);
      return output;
    } on ArgumentError {
      throw const EncryptionKeyException(
        'The resolved key is not valid for AES-256-GCM encryption.',
      );
    }
  }

  Future<Uint8List> decryptBytes(
    List<int> envelope, {
    required String fileId,
    required EncryptionMetadata metadata,
    EncryptionPayloadRole? expectedRole,
    int? expectedChunkIndex,
    int? expectedChunkCount,
    Future<void> Function(SecretKey)? onAuthenticatedKey,
  }) async {
    final bytes = envelope is Uint8List
        ? envelope
        : Uint8List.fromList(envelope);
    final header = inspectEnvelope(bytes);
    _validateExpectedHeader(
      header,
      expectedRole: expectedRole,
      expectedChunkIndex: expectedChunkIndex,
      expectedChunkCount: expectedChunkCount,
    );
    final fileSalt = _decodeFileSalt(metadata);
    if (!_constantTimeEquals(header.salt, fileSalt)) {
      throw const EncryptionFormatException(
        'Envelope salt does not match the file metadata.',
      );
    }

    final headerBytes = Uint8List.sublistView(bytes, 0, envelopeHeaderLength);
    final ciphertextEnd = bytes.length - authenticationTagLength;
    final ciphertext = Uint8List.sublistView(
      bytes,
      envelopeHeaderLength,
      ciphertextEnd,
    );
    final tag = Uint8List.sublistView(bytes, ciphertextEnd);
    return _withDecryptionKey(metadata, fileId, fileSalt, (key) async {
      try {
        final plaintext = await _cipher.decrypt(
          SecretBox(ciphertext, nonce: header.nonce, mac: Mac(tag)),
          secretKey: key,
          aad: headerBytes,
        );
        if (plaintext.length != header.plaintextLength) {
          throw EncryptionSizeException(
            'Decrypted size ${plaintext.length} does not match the envelope.',
          );
        }
        await onAuthenticatedKey?.call(key);
        return Uint8List.fromList(plaintext);
      } on SecretBoxAuthenticationError {
        throw const EncryptionAuthenticationException(
          'AES-GCM authentication failed.',
        );
      } on ArgumentError {
        throw const EncryptionKeyException(
          'The resolved key is not valid for AES-256-GCM decryption.',
        );
      }
    });
  }

  Future<List<String>> historicalReadKeyIds(EncryptionMetadata metadata) async {
    final resolver = _keyResolver;
    if (metadata.mode != EncryptionMode.custom ||
        (metadata.keyId?.trim().isNotEmpty ?? false) ||
        resolver is! HkdfEncryptionKeyResolver) {
      return const [];
    }
    return resolver.historicalCustomKeyIds();
  }

  Future<T> _withDecryptionKey<T>(
    EncryptionMetadata metadata,
    String fileId,
    List<int> salt,
    Future<T> Function(SecretKey) decrypt,
  ) async {
    Future<T> attempt(EncryptionMetadata candidate) async {
      final key = await _resolveKey(
        metadata: candidate,
        fileId: fileId,
        salt: salt,
      );
      try {
        return await decrypt(key);
      } finally {
        if (_keyResolver is HkdfEncryptionKeyResolver) key.destroy();
      }
    }

    try {
      return await attempt(metadata);
    } on EncryptionAuthenticationException {
      for (final id in await historicalReadKeyIds(metadata)) {
        try {
          return await attempt(
            EncryptionMetadata(
              version: metadata.version,
              mode: metadata.mode,
              salt: metadata.salt,
              keyId: id,
            ),
          );
        } on EncryptionAuthenticationException {
          continue;
        } on EncryptionKeyException {
          continue;
        }
      }
      rethrow;
    }
  }

  Future<File> encryptFile({
    required File source,
    required File destination,
    required String fileId,
    required EncryptionMetadata metadata,
    required EncryptionPayloadRole role,
    int chunkIndex = 1,
    int chunkCount = 1,
  }) async {
    _ensureDifferentFiles(source, destination);
    _validatePlaintextLength(await source.length());

    final encrypted = await encryptBytes(
      await source.readAsBytes(),
      fileId: fileId,
      metadata: metadata,
      role: role,
      chunkIndex: chunkIndex,
      chunkCount: chunkCount,
    );
    await _writeAtomically(destination, encrypted);
    return destination;
  }

  /// Reads and encrypts only one logical range on a worker isolate. The
  /// existing ORGAESGC encoder and one-based header indices are unchanged.
  Future<File> encryptFileRange({
    required File source,
    required File destination,
    required int offset,
    required int length,
    required String fileId,
    required EncryptionMetadata metadata,
    required EncryptionPayloadRole role,
    required int chunkIndex,
    required int chunkCount,
    String? expectedPlaintextSha256,
  }) async {
    _ensureDifferentFiles(source, destination);
    _validatePlaintextLength(length);
    _validateChunkPosition(chunkIndex, chunkCount);
    if (offset < 0 || offset + length > await source.length()) {
      throw const EncryptionSizeException('Upload source range is invalid.');
    }
    final resolved = await _resolveKey(
      metadata: metadata,
      fileId: fileId,
      salt: _decodeFileSalt(metadata),
    );
    final key = Uint8List.fromList(await resolved.extractBytes());
    final request = _RangeEncryptionRequest(
      source.path,
      destination.path,
      offset,
      length,
      fileId,
      metadata,
      role,
      chunkIndex,
      chunkCount,
      key,
      RootIsolateToken.instance,
      expectedPlaintextSha256,
    );
    try {
      await Isolate.run(
        () => _encryptRange(request),
        debugName: 'organessonium-upload-crypto',
      );
      return destination;
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  Future<File> decryptFile({
    required File source,
    required File destination,
    required String fileId,
    required EncryptionMetadata metadata,
    EncryptionPayloadRole? expectedRole,
    int? expectedChunkIndex,
    int? expectedChunkCount,
    String? expectedPlaintextSha256,
  }) async {
    _ensureDifferentFiles(source, destination);
    final envelopeLength = await source.length();
    if (envelopeLength < minimumEnvelopeLength ||
        envelopeLength > _expectedEnvelopeLength(maximumPlaintextLength)) {
      throw const EncryptionSizeException(
        'Encrypted file is outside the supported payload size.',
      );
    }

    if (expectedPlaintextSha256 != null) {
      return _withDecryptionKey(metadata, fileId, _decodeFileSalt(metadata), (
        resolved,
      ) async {
        final key = Uint8List.fromList(await resolved.extractBytes());
        final request = _CheckedDecryptionRequest(
          source.path,
          destination.path,
          fileId,
          metadata,
          expectedRole,
          expectedChunkIndex,
          expectedChunkCount,
          expectedPlaintextSha256,
          key,
          RootIsolateToken.instance,
        );
        try {
          await Isolate.run(
            () => _decryptChecked(request),
            debugName: 'organessonium-download-checksum',
          );
          return destination;
        } finally {
          key.fillRange(0, key.length, 0);
        }
      });
    }

    final plaintext = await decryptBytes(
      await source.readAsBytes(),
      fileId: fileId,
      metadata: metadata,
      expectedRole: expectedRole,
      expectedChunkIndex: expectedChunkIndex,
      expectedChunkCount: expectedChunkCount,
    );
    await _writeAtomically(destination, plaintext);
    return destination;
  }

  EncryptionEnvelopeHeader inspectEnvelope(List<int> envelope) {
    if (envelope.length < minimumEnvelopeLength) {
      throw const EncryptionSizeException(
        'Encrypted payload is shorter than the minimum envelope size.',
      );
    }
    final headerBytes = envelope is Uint8List
        ? Uint8List.sublistView(envelope, 0, envelopeHeaderLength)
        : Uint8List.fromList(envelope.sublist(0, envelopeHeaderLength));
    final header = _decodeHeader(headerBytes);
    _validateEnvelopeLength(envelope.length, header.plaintextLength);
    return header;
  }

  Future<SecretKey> _resolveKey({
    required EncryptionMetadata metadata,
    required String fileId,
    required List<int> salt,
  }) async {
    try {
      return await _keyResolver.resolveKey(
        mode: metadata.mode,
        keyId: metadata.keyId,
        fileId: fileId,
        salt: salt,
      );
    } on EncryptionKeyException {
      rethrow;
    } catch (_) {
      throw const EncryptionKeyException(
        'The encryption key could not be resolved.',
      );
    }
  }

  /// Exposes only the derived file key to the private Android playback bridge.
  /// The master key and bot token never leave the existing key resolver.
  Future<Uint8List> resolveVideoStreamingKey({
    required String fileId,
    required EncryptionMetadata metadata,
    Uint8List? firstChunk,
    EncryptionPayloadRole? role,
    int? chunkCount,
  }) async {
    if (firstChunk != null) {
      late Uint8List authenticated;
      final plaintext = await decryptBytes(
        firstChunk,
        fileId: fileId,
        metadata: metadata,
        expectedRole: role,
        expectedChunkIndex: 1,
        expectedChunkCount: chunkCount,
        onAuthenticatedKey: (key) async {
          authenticated = Uint8List.fromList(await key.extractBytes());
        },
      );
      plaintext.fillRange(0, plaintext.length, 0);
      return authenticated;
    }
    final key = await _resolveKey(
      metadata: metadata,
      fileId: fileId,
      salt: _decodeFileSalt(metadata),
    );
    try {
      return Uint8List.fromList(await key.extractBytes());
    } finally {
      if (_keyResolver is HkdfEncryptionKeyResolver) key.destroy();
    }
  }

  Uint8List videoStreamingSalt(EncryptionMetadata metadata) =>
      _decodeFileSalt(metadata);

  Uint8List _decodeFileSalt(EncryptionMetadata metadata) {
    if (metadata.version != envelopeVersion) {
      throw EncryptionFormatException(
        'Unsupported encryption metadata version ${metadata.version}.',
      );
    }
    if (!metadata.hasValidSalt) {
      throw const EncryptionFormatException(
        'Encryption metadata contains an invalid salt.',
      );
    }

    late final Uint8List salt;
    try {
      final value = metadata.salt.trim();
      final padding = (4 - value.length % 4) % 4;
      salt = Uint8List.fromList(base64Url.decode('$value${'=' * padding}'));
    } on FormatException {
      throw const EncryptionFormatException(
        'Encryption metadata contains an invalid salt.',
      );
    }
    if (salt.length != saltLength) {
      throw const EncryptionSizeException(
        'Encryption metadata salt must contain 16 bytes.',
      );
    }
    return salt;
  }

  Uint8List _encodeHeader({
    required EncryptionPayloadRole role,
    required int chunkIndex,
    required int chunkCount,
    required int plaintextLength,
    required Uint8List salt,
    required Uint8List nonce,
  }) {
    if (salt.length != saltLength || nonce.length != nonceLength) {
      throw const EncryptionSizeException(
        'Envelope salt or nonce has an invalid length.',
      );
    }
    final bytes = Uint8List(envelopeHeaderLength);
    bytes.setRange(0, _magic.length, _magic);
    final data = ByteData.sublistView(bytes);
    data.setUint8(_versionOffset, envelopeVersion);
    data.setUint8(_roleOffset, role.code);
    data.setUint32(_chunkIndexOffset, chunkIndex, Endian.big);
    data.setUint32(_chunkCountOffset, chunkCount, Endian.big);
    data.setUint64(_plaintextLengthOffset, plaintextLength, Endian.big);
    bytes.setRange(_saltOffset, _nonceOffset, salt);
    bytes.setRange(_nonceOffset, envelopeHeaderLength, nonce);
    return bytes;
  }

  EncryptionEnvelopeHeader _decodeHeader(Uint8List bytes) {
    if (bytes.length != envelopeHeaderLength) {
      throw const EncryptionSizeException('Encrypted payload header is short.');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) {
        throw const EncryptionFormatException(
          'Encrypted payload magic is invalid.',
        );
      }
    }

    final data = ByteData.sublistView(bytes);
    final version = data.getUint8(_versionOffset);
    if (version != envelopeVersion) {
      throw EncryptionFormatException(
        'Unsupported encrypted payload version $version.',
      );
    }
    final roleCode = data.getUint8(_roleOffset);
    final role = EncryptionPayloadRole.fromCode(roleCode);
    if (role == null) {
      throw EncryptionFormatException(
        'Encrypted payload role $roleCode is invalid.',
      );
    }
    final chunkIndex = data.getUint32(_chunkIndexOffset, Endian.big);
    final chunkCount = data.getUint32(_chunkCountOffset, Endian.big);
    _validateChunkPosition(chunkIndex, chunkCount);
    final plaintextLength = data.getUint64(_plaintextLengthOffset, Endian.big);
    _validatePlaintextLength(plaintextLength);

    return EncryptionEnvelopeHeader(
      version: version,
      role: role,
      chunkIndex: chunkIndex,
      chunkCount: chunkCount,
      plaintextLength: plaintextLength,
      salt: Uint8List.fromList(
        Uint8List.sublistView(bytes, _saltOffset, _nonceOffset),
      ),
      nonce: Uint8List.fromList(
        Uint8List.sublistView(bytes, _nonceOffset, envelopeHeaderLength),
      ),
    );
  }

  void _validateExpectedHeader(
    EncryptionEnvelopeHeader header, {
    EncryptionPayloadRole? expectedRole,
    int? expectedChunkIndex,
    int? expectedChunkCount,
  }) {
    if (expectedRole != null && header.role != expectedRole) {
      throw const EncryptionFormatException(
        'Encrypted payload role does not match the expected role.',
      );
    }
    if (expectedChunkIndex != null && header.chunkIndex != expectedChunkIndex) {
      throw const EncryptionFormatException(
        'Encrypted payload chunk index does not match the expected index.',
      );
    }
    if (expectedChunkCount != null && header.chunkCount != expectedChunkCount) {
      throw const EncryptionFormatException(
        'Encrypted payload chunk count does not match the expected count.',
      );
    }
  }

  void _validatePlaintextLength(int length) {
    if (length < 0 || length > maximumPlaintextLength) {
      throw EncryptionSizeException(
        'Plaintext length $length is outside the AES-GCM v1 payload limit.',
      );
    }
  }

  void _validateChunkPosition(int chunkIndex, int chunkCount) {
    if (chunkCount < 1 || chunkCount > 0xffffffff) {
      throw const EncryptionFormatException(
        'Encrypted payload chunk count is invalid.',
      );
    }
    if (chunkIndex < 1 || chunkIndex > chunkCount || chunkIndex > 0xffffffff) {
      throw const EncryptionFormatException(
        'Encrypted payload chunk index is invalid.',
      );
    }
  }

  void _validateCipherOutput({
    required int plaintextLength,
    required int ciphertextLength,
    required int tagLength,
  }) {
    if (ciphertextLength != plaintextLength) {
      throw const EncryptionSizeException(
        'AES-GCM ciphertext length does not match the plaintext.',
      );
    }
    if (tagLength != authenticationTagLength) {
      throw const EncryptionSizeException(
        'AES-GCM authentication tag length is invalid.',
      );
    }
  }

  void _validateEnvelopeLength(int envelopeLength, int plaintextLength) {
    final expected = _expectedEnvelopeLength(plaintextLength);
    if (envelopeLength != expected) {
      throw EncryptionSizeException(
        'Encrypted payload length $envelopeLength does not match $expected.',
      );
    }
  }

  int _expectedEnvelopeLength(int plaintextLength) {
    return envelopeHeaderLength + plaintextLength + authenticationTagLength;
  }

  bool _constantTimeEquals(List<int> first, List<int> second) {
    if (first.length != second.length) {
      return false;
    }
    var difference = 0;
    for (var index = 0; index < first.length; index++) {
      difference |= first[index] ^ second[index];
    }
    return difference == 0;
  }

  Uint8List _randomBytes(int length) {
    return Uint8List.fromList(
      List<int>.generate(length, (_) => _secureRandom.nextInt(256)),
    );
  }

  void _ensureDifferentFiles(File source, File destination) {
    if (source.absolute.path == destination.absolute.path) {
      throw const EncryptionFormatException(
        'Source and destination files must be different.',
      );
    }
  }

  Future<void> _writeAtomically(File destination, List<int> bytes) async {
    final temporary = _temporarySibling(destination);
    try {
      await temporary.parent.create(recursive: true);
      await temporary.writeAsBytes(bytes, flush: true);
      await _replaceWithTemporary(temporary, destination);
    } finally {
      await _deleteIfExists(temporary);
    }
  }

  File _temporarySibling(File destination) {
    final token = _randomBytes(
      8,
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return File('${destination.path}.$token.tmp');
  }

  Future<void> _replaceWithTemporary(File temporary, File destination) async {
    if (await destination.exists()) {
      await destination.delete();
    }
    await temporary.rename(destination.path);
  }

  Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }
}

class _CheckedDecryptionRequest {
  const _CheckedDecryptionRequest(
    this.source,
    this.destination,
    this.fileId,
    this.metadata,
    this.role,
    this.index,
    this.count,
    this.hash,
    this.key,
    this.rootToken,
  );
  final String source, destination, fileId, hash;
  final EncryptionMetadata metadata;
  final EncryptionPayloadRole? role;
  final int? index, count;
  final Uint8List key;
  final RootIsolateToken? rootToken;
}

Future<void> _decryptChecked(_CheckedDecryptionRequest request) async {
  if (Platform.isAndroid && request.rootToken != null) {
    BackgroundIsolateBinaryMessenger.ensureInitialized(request.rootToken!);
  }
  final service = EncryptionService(
    keyResolver: _PreparedFileKeyResolver(request.key),
  );
  Uint8List? plaintext;
  Uint8List? ciphertext;
  try {
    ciphertext = await File(request.source).readAsBytes();
    plaintext = await service.decryptBytes(
      ciphertext,
      fileId: request.fileId,
      metadata: request.metadata,
      expectedRole: request.role,
      expectedChunkIndex: request.index,
      expectedChunkCount: request.count,
    );
    ContentChecksums.verifyBytes(plaintext, request.hash);
    await service._writeAtomically(File(request.destination), plaintext);
  } finally {
    ciphertext?.fillRange(0, ciphertext.length, 0);
    plaintext?.fillRange(0, plaintext.length, 0);
    request.key.fillRange(0, request.key.length, 0);
  }
}

class _RangeEncryptionRequest {
  const _RangeEncryptionRequest(
    this.source,
    this.destination,
    this.offset,
    this.length,
    this.fileId,
    this.metadata,
    this.role,
    this.index,
    this.count,
    this.key,
    this.rootToken,
    this.expectedPlaintextSha256,
  );
  final String source, destination, fileId;
  final int offset, length, index, count;
  final EncryptionMetadata metadata;
  final EncryptionPayloadRole role;
  final Uint8List key;
  final RootIsolateToken? rootToken;
  final String? expectedPlaintextSha256;
}

class _PreparedFileKeyResolver implements EncryptionKeyResolver {
  const _PreparedFileKeyResolver(this.key);
  final Uint8List key;
  @override
  Future<SecretKey> resolveKey({
    required EncryptionMode mode,
    required String? keyId,
    required String fileId,
    required List<int> salt,
  }) async => SecretKey(key);
}

Future<void> _encryptRange(_RangeEncryptionRequest request) async {
  if (Platform.isAndroid && request.rootToken != null) {
    BackgroundIsolateBinaryMessenger.ensureInitialized(request.rootToken!);
  }
  final service = EncryptionService(
    keyResolver: _PreparedFileKeyResolver(request.key),
  );
  final input = await File(request.source).open();
  Uint8List? plaintext;
  Uint8List? ciphertext;
  try {
    await input.setPosition(request.offset);
    plaintext = await input.read(request.length);
    if (plaintext.length != request.length) {
      throw const EncryptionSizeException(
        'Upload source ended before the chunk was complete.',
      );
    }
    if (request.expectedPlaintextSha256 != null) {
      ContentChecksums.verifyBytes(plaintext, request.expectedPlaintextSha256!);
    }
    ciphertext = await service.encryptBytes(
      plaintext,
      fileId: request.fileId,
      metadata: request.metadata,
      role: request.role,
      chunkIndex: request.index,
      chunkCount: request.count,
    );
    await service._writeAtomically(File(request.destination), ciphertext);
  } finally {
    await input.close();
    plaintext?.fillRange(0, plaintext.length, 0);
    ciphertext?.fillRange(0, ciphertext.length, 0);
    request.key.fillRange(0, request.key.length, 0);
  }
}
