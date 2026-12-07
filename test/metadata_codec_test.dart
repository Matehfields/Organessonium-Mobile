import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/metadata_service.dart';

void main() {
  final vector =
      jsonDecode(
            File('test/fixtures/metadata-v1-vector.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final master = _hex(vector['masterHex'] as String);
  final envelope = Map<String, dynamic>.from(vector['envelope'] as Map);
  MetadataCodec codec({
    bool fixed = false,
    List<int>? key,
    String mode = 'standard',
  }) => MetadataCodec(
    masterKeyResolver: (_) async => SecretKey(key ?? master),
    writeKeyMode: () => mode,
    randomBytes: fixed
        ? (length) =>
              _hex(vector[length == 16 ? 'saltHex' : 'nonceHex'] as String)
        : null,
  );
  final plaintext = vector['plaintext'] as String;

  test(
    'authenticated metadata reads read-only plaintext returned by Android',
    () async {
      final previous = Cryptography.instance;
      Cryptography.instance = _ReadOnlyCryptography();
      addTearDown(() => Cryptography.instance = previous);
      expect(await codec().decode(jsonEncode(envelope)), plaintext);
      await expectLater(
        codec().decode(
          jsonEncode({...envelope, 'tag': base64.encode(List.filled(16, 0))}),
        ),
        _error(MetadataError.authenticationFailed),
      );
    },
  );

  test('C# deterministic vector decrypts to identical UTF8 bytes', () async {
    expect(
      utf8.encode(await codec().decode(jsonEncode(envelope))),
      utf8.encode(plaintext),
    );
  });

  test(
    'Dart deterministic envelope, ciphertext, tag and keyCheck match C# byte for byte',
    () async {
      final generated =
          jsonDecode(await codec(fixed: true).encode(plaintext)) as Map;
      expect(generated, envelope);
      for (final field in ['salt', 'nonce', 'ciphertext', 'tag', 'keyCheck']) {
        expect(
          base64.decode(generated[field] as String),
          base64.decode(envelope[field] as String),
        );
      }
      expect(
        MetadataEncryptedEnvelope.parse(jsonEncode(generated)).aad,
        utf8.encode(vector['aad'] as String),
      );
      final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(master),
        nonce: _hex(vector['saltHex'] as String),
        info: utf8.encode(MetadataCryptoParameters.keyInfo),
      );
      expect(await key.extractBytes(), _hex(vector['keyHex'] as String));
    },
  );

  test('production randomness changes salt, nonce and ciphertext', () async {
    final first = jsonDecode(await codec().encode(plaintext)) as Map;
    final second = jsonDecode(await codec().encode(plaintext)) as Map;
    for (final field in ['salt', 'nonce', 'ciphertext']) {
      expect(first[field], isNot(second[field]));
    }
    expect(await codec().decode(jsonEncode(first)), plaintext);
    expect(await codec().decode(jsonEncode(second)), plaintext);
  });

  test(
    'legacy plaintext bytes and whitespace are preserved without encryption',
    () async {
      const legacy = ' { "name": "café 📷", "value": null } \n';
      expect(await codec().decode(legacy), legacy);
      expect(codec().isEncrypted(legacy), isFalse);
    },
  );

  for (final data in <String, Object?>{
    'accent and combining marks': 'ação e\u0301',
    'emoji': '📷👩🏽‍💻',
    'Asian characters': '日本語 中文 한국어',
    'long filename': '${List.filled(500, 'á').join()}.jpg',
    'nulls': null,
    'array': [null, 0, 'foo', true],
    'nested object': {
      'nested': {
        'items': [
          1,
          null,
          {'id': '123'},
        ],
      },
    },
    'IDs': '999999999999999999',
    'int64': 9223372036854775807,
    'timestamps': '2026-10-06T12:00:00.1234567Z',
  }.entries) {
    test('roundtrip preserves ${data.key}', () async {
      final json = jsonEncode({'value': data.value});
      expect(await codec().decode(await codec().encode(json)), json);
    });
  }

  test(
    'custom mode uses the supplied master without deriving a password again',
    () async {
      final custom = codec(mode: 'custom');
      final stored = await custom.encode(plaintext);
      expect(jsonDecode(stored)['keyMode'], 'custom');
      expect(await custom.decode(stored), plaintext);
    },
  );

  test('wrong master fails keyCheck explicitly', () async {
    await expectLater(
      codec(key: List.filled(32, 0)).decode(jsonEncode(envelope)),
      _error(MetadataError.keyMismatch),
    );
  });
  test('missing custom key is explicit', () async {
    final custom = await codec(mode: 'custom').encode(plaintext);
    await expectLater(
      MetadataCodec().decode(custom),
      _error(MetadataError.keyUnavailable),
    );
  });

  for (final field in ['salt', 'nonce', 'keyCheck', 'ciphertext', 'tag']) {
    test('tampered $field cannot fall back to plaintext', () async {
      final changed = Map<String, dynamic>.of(envelope);
      final bytes = base64.decode(changed[field] as String)..[0] ^= 1;
      changed[field] = base64.encode(bytes);
      await expectLater(
        codec().decode(jsonEncode(changed)),
        _error(
          {'salt', 'keyCheck'}.contains(field)
              ? MetadataError.keyMismatch
              : MetadataError.authenticationFailed,
        ),
      );
    });
  }
  for (final invalid in ['-', 'AA', 'AA==\n', 'AB==', 'AA====', '_A==']) {
    test('noncanonical Base64 is rejected: ${jsonEncode(invalid)}', () async {
      await expectLater(
        codec().decode(jsonEncode({...envelope, 'tag': invalid})),
        _error(MetadataError.invalidBase64),
      );
    });
  }
  for (final field in MetadataEncryptedEnvelope.fields) {
    test('incomplete envelope rejects missing $field', () async {
      final missing = Map<String, dynamic>.of(envelope)..remove(field);
      await expectLater(
        codec().decode(jsonEncode(missing)),
        throwsA(isA<MetadataCodecException>()),
      );
    });
  }
  for (final changed in [
    {'version': 2},
    {'version': 1.0},
    {'algorithm': 'AES-128-GCM'},
    {'kdf': 'PBKDF2'},
    {'encrypted': 'true'},
    {'extra': null},
    {'keyMode': 'unsupported'},
    {'nonce': base64.encode(List.filled(11, 0))},
  ]) {
    test(
      'unsupported or invalid envelope header ${changed.keys.first}',
      () async {
        await expectLater(
          codec().decode(jsonEncode({...envelope, ...changed})),
          _error(
            changed['version'] == 2
                ? MetadataError.unsupportedVersion
                : MetadataError.invalidFormat,
          ),
        );
      },
    );
  }
  test('duplicate and escaped duplicate envelope fields fail closed', () async {
    final stored = jsonEncode(envelope);
    for (final duplicate in ['"version":1', '"vers\\u0069on":1']) {
      await expectLater(
        codec().decode('${stored.substring(0, stored.length - 1)},$duplicate}'),
        _error(MetadataError.invalidFormat),
      );
    }
  });
  for (final invalid in ['{', '[]', 'null', '\ufeff{}', '{"name":"\ud800"}']) {
    test('invalid plaintext is rejected ${jsonEncode(invalid)}', () async {
      await expectLater(
        codec().encode(invalid),
        _error(MetadataError.invalidPlaintextJson),
      );
    });
  }
  test(
    'declared malformed encryption never reaches metadata attachment fallback',
    () async {
      var loaded = false;
      final service = MetadataService(codec: codec());
      await expectLater(
        service.readJsonMessage(
          content: jsonEncode({...envelope, 'tag': 'broken'}),
          attachments: const [
            MetadataAttachmentReference(
              fileName: 'metadata.json',
              url: 'fixture',
            ),
          ],
          loadAttachment: (_) async {
            loaded = true;
            return plaintext;
          },
        ),
        _error(MetadataError.invalidBase64),
      );
      expect(loaded, isFalse);
    },
  );
  test('large metadata uses encrypted technical attachment', () async {
    final payload = await MetadataService(
      codec: codec(),
      inlineLimit: 600,
    ).serializeJsonForDiscord({'name': List.filled(2000, 'café').join()});
    expect(payload.usesAttachment, isTrue);
    expect(payload.attachmentFileName, 'metadata.json');
    expect(codec().isEncrypted(payload.attachmentBody), isTrue);
    expect(payload.content, 'metadata');
  });
}

List<int> _hex(String text) => [
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
];
Matcher _error(MetadataError error) => throwsA(
  isA<MetadataCodecException>().having((e) => e.error, 'error', error),
);

class _ReadOnlyCryptography extends DartCryptography {
  @override
  AesGcm aesGcm({int secretKeyLength = 32, int nonceLength = 12}) =>
      _ReadOnlyAesGcm(
        DartAesGcm(secretKeyLength: secretKeyLength, nonceLength: nonceLength),
      );
}

class _ReadOnlyAesGcm extends AesGcm {
  _ReadOnlyAesGcm(this.fallback) : super.constructor();

  final DartAesGcm fallback;

  @override
  int get secretKeyLength => fallback.secretKeyLength;

  @override
  int get nonceLength => fallback.nonceLength;

  @override
  Future<SecretBox> encrypt(
    List<int> plaintext, {
    required SecretKey secretKey,
    List<int>? nonce,
    List<int> aad = const [],
    Uint8List? possibleBuffer,
  }) =>
      fallback.encrypt(plaintext, secretKey: secretKey, nonce: nonce, aad: aad);

  @override
  Future<List<int>> decrypt(
    SecretBox box, {
    required SecretKey secretKey,
    List<int> aad = const [],
    Uint8List? possibleBuffer,
  }) async => Uint8List.fromList(
    await fallback.decrypt(box, secretKey: secretKey, aad: aad),
  ).asUnmodifiableView();
}
