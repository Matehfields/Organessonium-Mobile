import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/helpers.dart';
import 'package:flutter/foundation.dart' show compute;

import '../../config/discord_limits.dart';
import 'encryption_key_resolver.dart';

enum MetadataError {
  invalidFormat,
  unsupportedVersion,
  invalidBase64,
  keyUnavailable,
  keyMismatch,
  authenticationFailed,
  invalidPlaintextJson,
  missingField,
  tooLarge,
}

class MetadataCodecException implements Exception {
  const MetadataCodecException(this.error);

  final MetadataError error;

  @override
  String toString() => switch (error) {
    MetadataError.keyUnavailable => 'Metadata encryption key is unavailable.',
    MetadataError.keyMismatch => 'Metadata encryption key does not match.',
    MetadataError.authenticationFailed => 'Metadata authentication failed.',
    MetadataError.unsupportedVersion =>
      'Unsupported encrypted metadata version.',
    MetadataError.invalidBase64 => 'Invalid metadata Base64.',
    MetadataError.invalidPlaintextJson => 'Invalid decrypted metadata JSON.',
    MetadataError.missingField =>
      'Encrypted metadata is missing a required field.',
    MetadataError.tooLarge => 'Metadata exceeds the supported size limit.',
    MetadataError.invalidFormat => 'Invalid encrypted metadata format.',
  };
}

abstract final class MetadataCryptoParameters {
  static const format = 'organessonium-metadata';
  static const version = 1;
  static const algorithm = 'AES-256-GCM';
  static const kdf = 'HKDF-SHA256';
  static const keyBytes = 32;
  static const saltBytes = 16;
  static const nonceBytes = 12;
  static const tagBytes = 16;
  static const keyCheckBytes = 16;
  static const maxEnvelopeBytes = DiscordLimits.attachmentBytes;
  static const maxPlaintextBytes = (maxEnvelopeBytes - 1024) * 3 ~/ 4;
  static const keyInfo = 'organessonium/metadata-key/v1';
  static const keyCheckInfo = 'organessonium/metadata-key-check/v1';
}

/// Wire envelope shared with the desktop MetadataEncryptedEnvelope.
class MetadataEncryptedEnvelope {
  const MetadataEncryptedEnvelope({
    required this.keyMode,
    required this.salt,
    required this.nonce,
    required this.keyCheck,
    required this.ciphertext,
    required this.tag,
  });

  final String keyMode;
  final String salt;
  final String nonce;
  final String keyCheck;
  final String ciphertext;
  final String tag;

  static const fields = {
    'format',
    'version',
    'encrypted',
    'algorithm',
    'kdf',
    'keyMode',
    'salt',
    'nonce',
    'keyCheck',
    'ciphertext',
    'tag',
  };

  factory MetadataEncryptedEnvelope.parse(String text) =>
      MetadataEncryptedEnvelope._parse(text, MetadataCodec.parseObject(text));

  factory MetadataEncryptedEnvelope._parse(
    String text,
    Map<String, dynamic> json,
  ) {
    if (json['format'] != MetadataCryptoParameters.format) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    final version = json['version'];
    if (version is! int) {
      throw MetadataCodecException(
        version == null
            ? MetadataError.missingField
            : MetadataError.invalidFormat,
      );
    }
    if (version != MetadataCryptoParameters.version) {
      throw const MetadataCodecException(MetadataError.unsupportedVersion);
    }
    if (!json.keys.toSet().containsAll(fields)) {
      throw const MetadataCodecException(MetadataError.missingField);
    }
    if (json.length != fields.length ||
        _rootPropertyNames(text).length != fields.length ||
        json['encrypted'] != true ||
        json['algorithm'] != MetadataCryptoParameters.algorithm ||
        json['kdf'] != MetadataCryptoParameters.kdf ||
        !{'standard', 'custom'}.contains(json['keyMode']) ||
        fields
            .where((field) => field != 'version' && field != 'encrypted')
            .any((field) => json[field] is! String)) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    final envelope = MetadataEncryptedEnvelope(
      keyMode: json['keyMode'] as String,
      salt: json['salt'] as String,
      nonce: json['nonce'] as String,
      keyCheck: json['keyCheck'] as String,
      ciphertext: json['ciphertext'] as String,
      tag: json['tag'] as String,
    );
    decodeCanonicalBase64(envelope.salt, length: 16);
    decodeCanonicalBase64(envelope.nonce, length: 12);
    decodeCanonicalBase64(envelope.keyCheck, length: 16);
    decodeCanonicalBase64(envelope.tag, length: 16);
    decodeCanonicalBase64(envelope.ciphertext);
    return envelope;
  }

  Map<String, Object> toJson() => {
    'format': MetadataCryptoParameters.format,
    'version': MetadataCryptoParameters.version,
    'encrypted': true,
    'algorithm': MetadataCryptoParameters.algorithm,
    'kdf': MetadataCryptoParameters.kdf,
    'keyMode': keyMode,
    'salt': salt,
    'nonce': nonce,
    'keyCheck': keyCheck,
    'ciphertext': ciphertext,
    'tag': tag,
  };

  List<int> get aad => utf8.encode(
    [
      MetadataCryptoParameters.format,
      '1',
      'true',
      MetadataCryptoParameters.algorithm,
      MetadataCryptoParameters.kdf,
      keyMode,
      salt,
      nonce,
      keyCheck,
    ].join('\n'),
  );
}

typedef MetadataMasterKeyResolver = Future<SecretKey> Function(String keyMode);
typedef MetadataHistoricalKeys = Stream<SecretKey> Function();
typedef MetadataRandomBytes = List<int> Function(int length);

/// Routes legacy JSON and encrypted V1. Declared encryption never falls back.
class MetadataCodec {
  MetadataCodec({
    MetadataMasterKeyResolver? masterKeyResolver,
    MetadataHistoricalKeys? historicalKeys,
    String Function()? writeKeyMode,
    MetadataRandomBytes? randomBytes,
  }) : _v1 = EncryptedMetadataCodecV1(
         masterKeyResolver: masterKeyResolver,
         historicalKeys: historicalKeys,
         writeKeyMode: writeKeyMode,
         randomBytes: randomBytes,
       );

  final EncryptedMetadataCodecV1 _v1;

  static bool declaresEncryption(Map<String, dynamic> json) =>
      json['format'] == MetadataCryptoParameters.format ||
      json.containsKey('encrypted') ||
      json.containsKey('ciphertext');

  bool isEncrypted(String text) => declaresEncryption(parseObject(text));

  Future<String> encode(String plaintext) => _v1.encode(plaintext);

  Future<String> decode(String stored, {bool requireEncrypted = false}) async {
    if (requireEncrypted) return _v1.decode(stored);
    final json = parseObject(stored);
    if (!declaresEncryption(json)) {
      return stored;
    }
    return _v1._decodeEnvelope(MetadataEncryptedEnvelope._parse(stored, json));
  }

  static Map<String, dynamic> parseObject(
    String text, {
    MetadataError error = MetadataError.invalidFormat,
  }) => EncryptedMetadataCodecV1.parseObject(text, error: error);
}

/// The V1 implementation is isolated from legacy and future version routing.
class EncryptedMetadataCodecV1 {
  EncryptedMetadataCodecV1({
    MetadataMasterKeyResolver? masterKeyResolver,
    this._historicalKeys,
    String Function()? writeKeyMode,
    MetadataRandomBytes? randomBytes,
  }) : _resolveMasterKey = masterKeyResolver ?? _standardOnly,
       _writeKeyMode = writeKeyMode ?? _standardMode,
       _randomBytes = randomBytes ?? _secureRandomBytes;

  final MetadataMasterKeyResolver _resolveMasterKey;
  final MetadataHistoricalKeys? _historicalKeys;
  final String Function() _writeKeyMode;
  final MetadataRandomBytes _randomBytes;
  final _aes = AesGcm.with256bits(nonceLength: 12);
  final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final _hmac = Hmac.sha256();

  static Future<SecretKey> _standardOnly(String mode) {
    if (mode != 'standard') {
      throw const MetadataCodecException(MetadataError.keyUnavailable);
    }
    return StandardMasterKeyProvider.instance.loadMasterKey();
  }

  static String _standardMode() => 'standard';

  static List<int> _secureRandomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List.generate(length, (_) => random.nextInt(256)),
    );
  }

  Future<String> encode(String plaintext) async {
    parseObject(plaintext, error: MetadataError.invalidPlaintextJson);
    final bytes = utf8.encode(plaintext);
    if (bytes.length > MetadataCryptoParameters.maxPlaintextBytes) {
      throw const MetadataCodecException(MetadataError.tooLarge);
    }
    final mode = _writeKeyMode();
    if (!{'standard', 'custom'}.contains(mode)) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    final salt = _randomBytes(MetadataCryptoParameters.saltBytes);
    final nonce = _randomBytes(MetadataCryptoParameters.nonceBytes);
    if (salt.length != 16 || nonce.length != 12) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    final key = await _operationKey(mode, salt);
    try {
      final keyCheck = await _keyCheck(key, _hmac);
      final header = MetadataEncryptedEnvelope(
        keyMode: mode,
        salt: base64.encode(salt),
        nonce: base64.encode(nonce),
        keyCheck: base64.encode(keyCheck),
        ciphertext: '',
        tag: '',
      );
      final box = await _aes.encrypt(
        bytes,
        secretKey: key,
        nonce: nonce,
        aad: header.aad,
      );
      final encoded = jsonEncode(
        MetadataEncryptedEnvelope(
          keyMode: mode,
          salt: header.salt,
          nonce: header.nonce,
          keyCheck: header.keyCheck,
          ciphertext: base64.encode(box.cipherText),
          tag: base64.encode(box.mac.bytes),
        ).toJson(),
      );
      if (utf8.encode(encoded).length >
          MetadataCryptoParameters.maxEnvelopeBytes) {
        throw const MetadataCodecException(MetadataError.tooLarge);
      }
      return encoded;
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      key.destroy();
    }
  }

  Future<String> decode(String stored) async {
    final large = stored.length >= 64 * 1024;
    final envelope = large
        ? await compute(
            MetadataEncryptedEnvelope.parse,
            stored,
            debugLabel: 'parse-encrypted-metadata',
          )
        : MetadataEncryptedEnvelope.parse(stored);
    return _decodeEnvelope(envelope, background: large);
  }

  Future<String> _decodeEnvelope(
    MetadataEncryptedEnvelope envelope, {
    bool background = false,
  }) async {
    final salt = decodeCanonicalBase64(envelope.salt);
    Future<String> authenticate({SecretKey? historical}) async {
      final key = await _operationKey(
        envelope.keyMode,
        salt,
        historical: historical,
      );
      try {
        if (background) {
          return await compute(_decryptInWorker, (
            envelope,
            key,
          ), debugLabel: 'decrypt-large-metadata');
        }
        return await _decryptEnvelope(envelope, key, _aes, _hmac);
      } finally {
        key.destroy();
      }
    }

    bool canTryAnother(MetadataCodecException error) =>
        error.error == MetadataError.keyMismatch ||
        error.error == MetadataError.keyUnavailable;
    try {
      return await authenticate();
    } on MetadataCodecException catch (error) {
      final historicalKeys = _historicalKeys;
      if (envelope.keyMode == 'custom' &&
          historicalKeys != null &&
          canTryAnother(error)) {
        await for (final master in historicalKeys()) {
          try {
            return await authenticate(historical: master);
          } on MetadataCodecException catch (candidateError) {
            if (!canTryAnother(candidateError)) rethrow;
          }
        }
      }
      rethrow;
    }
  }

  static Future<String> _decryptInWorker(
    (MetadataEncryptedEnvelope, SecretKeyData) input,
  ) async {
    final (envelope, key) = input;
    try {
      return await _decryptEnvelope(
        envelope,
        key,
        AesGcm.with256bits(nonceLength: 12),
        Hmac.sha256(),
      );
    } finally {
      key.destroy();
    }
  }

  static Future<String> _decryptEnvelope(
    MetadataEncryptedEnvelope envelope,
    SecretKeyData key,
    AesGcm aes,
    Hmac hmac,
  ) async {
    Uint8List? plaintext;
    try {
      final expected = await _keyCheck(key, hmac);
      if (!constantTimeBytesEquality.equals(
        expected,
        decodeCanonicalBase64(envelope.keyCheck),
      )) {
        throw const MetadataCodecException(MetadataError.keyMismatch);
      }
      try {
        // Platform ciphers can return read-only bytes. Cleanup owns a writable
        // copy so successful authentication is not replaced by a buffer error.
        plaintext = Uint8List.fromList(
          await aes.decrypt(
            SecretBox(
              decodeCanonicalBase64(envelope.ciphertext),
              nonce: decodeCanonicalBase64(envelope.nonce),
              mac: Mac(decodeCanonicalBase64(envelope.tag)),
            ),
            secretKey: key,
            aad: envelope.aad,
          ),
        );
      } on SecretBoxAuthenticationError {
        throw const MetadataCodecException(MetadataError.authenticationFailed);
      }
      if (plaintext.length > MetadataCryptoParameters.maxPlaintextBytes) {
        throw const MetadataCodecException(MetadataError.tooLarge);
      }
      String text;
      try {
        text = utf8.decode(plaintext, allowMalformed: false);
      } on FormatException {
        throw const MetadataCodecException(MetadataError.invalidPlaintextJson);
      }
      parseObject(text, error: MetadataError.invalidPlaintextJson);
      return text;
    } finally {
      if (plaintext != null) plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  Future<SecretKeyData> _operationKey(
    String mode,
    List<int> salt, {
    SecretKey? historical,
  }) async {
    Uint8List? master;
    SecretKey? source;
    try {
      source = historical ?? await _resolveMasterKey(mode);
      master = Uint8List.fromList(await source.extractBytes());
      if (master.length != MetadataCryptoParameters.keyBytes) {
        throw const MetadataCodecException(MetadataError.keyUnavailable);
      }
      return await _hkdf.deriveKey(
        secretKey: SecretKey(master),
        nonce: salt,
        info: utf8.encode(MetadataCryptoParameters.keyInfo),
      );
    } on MetadataCodecException {
      rethrow;
    } catch (_) {
      throw const MetadataCodecException(MetadataError.keyUnavailable);
    } finally {
      if (master != null) master.fillRange(0, master.length, 0);
      if (mode == 'custom') source?.destroy();
    }
  }

  static Future<List<int>> _keyCheck(SecretKey key, Hmac hmac) async =>
      (await hmac.calculateMac(
        utf8.encode(MetadataCryptoParameters.keyCheckInfo),
        secretKey: key,
      )).bytes.sublist(0, MetadataCryptoParameters.keyCheckBytes);

  static Map<String, dynamic> parseObject(
    String text, {
    MetadataError error = MetadataError.invalidFormat,
  }) {
    if (utf8.encode(text).length > MetadataCryptoParameters.maxEnvelopeBytes) {
      throw const MetadataCodecException(MetadataError.tooLarge);
    }
    try {
      if (text.startsWith('\ufeff')) throw const FormatException();
      // Dart's UTF8 encoder replaces unpaired UTF16 surrogates. Reject them.
      for (var index = 0; index < text.length; index++) {
        final unit = text.codeUnitAt(index);
        if (unit >= 0xd800 && unit <= 0xdbff) {
          if (++index >= text.length ||
              text.codeUnitAt(index) < 0xdc00 ||
              text.codeUnitAt(index) > 0xdfff) {
            throw const FormatException();
          }
        } else if (unit >= 0xdc00 && unit <= 0xdfff) {
          throw const FormatException();
        }
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      _checkDepth(decoded, 1);
      return decoded;
    } on FormatException {
      throw MetadataCodecException(error);
    }
  }

  static void _checkDepth(Object? value, int depth) {
    if (depth > 64) throw const FormatException();
    if (value is Map) {
      for (final child in value.values) {
        if (child is Map || child is List) _checkDepth(child, depth + 1);
      }
    } else if (value is List) {
      for (final child in value) {
        if (child is Map || child is List) _checkDepth(child, depth + 1);
      }
    }
  }
}

Uint8List decodeCanonicalBase64(String value, {int? length}) {
  try {
    final bytes = base64.decode(value);
    if (base64.encode(bytes) != value) throw const FormatException();
    if (length != null && bytes.length != length) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    return bytes;
  } on FormatException {
    throw const MetadataCodecException(MetadataError.invalidBase64);
  }
}

// JSON is validated before scanning. Retain duplicate root names, which
// jsonDecode would otherwise silently collapse, including escaped names.
List<String> _rootPropertyNames(String text) {
  final names = <String>[];
  var depth = 0;
  var expectingKey = false;
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit == 0x22) {
      final start = index++;
      while (index < text.length) {
        if (text.codeUnitAt(index) == 0x5c) {
          index += 2;
        } else if (text.codeUnitAt(index) == 0x22) {
          break;
        } else {
          index++;
        }
      }
      if (depth == 1 && expectingKey) {
        names.add(jsonDecode(text.substring(start, index + 1)) as String);
        expectingKey = false;
      }
    } else if (unit == 0x7b || unit == 0x5b) {
      depth++;
      if (depth == 1) expectingKey = true;
    } else if (unit == 0x7d || unit == 0x5d) {
      depth--;
    } else if (unit == 0x2c && depth == 1) {
      expectingKey = true;
    }
  }
  return names;
}
