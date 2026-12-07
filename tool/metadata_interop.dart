import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:organessonium/src/services/crypto/encryption_key_resolver.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';

Future<void> main(List<String> args) async {
  final vector =
      jsonDecode(
            File('test/fixtures/metadata-v1-vector.json').readAsStringSync(),
          )
          as Map;
  final hex = vector['masterHex'] as String;
  final master = [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  MetadataCodec codec(String mode) => MetadataCodec(
    masterKeyResolver: (_) async => SecretKey(master),
    writeKeyMode: () => mode,
  );
  if (args[0] == 'encode') {
    final cases = [
      vector['plaintext'] as String,
      jsonEncode({
        'schemaVersion': 2,
        'entryType': 'file',
        'fileId': 'test-file',
        'name': 'á 文 📷.jpg',
        'sizeBytes': 9223372036854775807,
        'chunks': ['123', '456'],
        'preview': {'thumbnail': null},
        'uploadedAt': '2026-10-06T12:00:00.1234567Z',
      }),
      jsonEncode({
        'schemaVersion': 1,
        'entryType': 'payloadReference',
        'content': 'file:test:original:1/2',
      }),
      jsonEncode({
        'schemaVersion': 1,
        'entryType': 'folderSerialData',
        'data': 'T1NFUg==',
      }),
      jsonEncode({
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': 'test-folder',
        'serialSha256': List.filled(64, '0').join(),
        'threadId': '123456789012345678',
      }),
      jsonEncode({
        'schemaVersion': 1,
        'entryType': 'syncApplied',
        'value': null,
        'array': [true, 42, '中文'],
      }),
    ];
    final rows = <Map<String, Object>>[];
    for (final mode in ['standard', 'custom']) {
      for (final plaintext in cases) {
        rows.add({
          'mode': mode,
          'plaintext': plaintext,
          'stored': await codec(mode).encode(plaintext),
        });
      }
    }
    if (StandardMasterKeyProvider.instance.available) {
      rows.add({
        'mode': 'standard',
        'bootstrap': true,
        'plaintext': cases.first,
        'stored': await MetadataCodec().encode(cases.first),
      });
    }
    File(args[1]).writeAsStringSync(jsonEncode(rows));
    stdout.writeln('Dart: ${rows.length} random envelopes written.');
  } else {
    final rows = jsonDecode(File(args[1]).readAsStringSync()) as List;
    for (final row in rows) {
      final expected = utf8.encode(row['plaintext'] as String);
      final reader = row['bootstrap'] == true
          ? MetadataCodec()
          : codec(row['mode'] as String);
      final actual = utf8.encode(await reader.decode(row['stored'] as String));
      if (expected.length != actual.length ||
          List.generate(
            expected.length,
            (i) => expected[i] == actual[i],
          ).contains(false)) {
        throw StateError('C# -> Dart UTF8 byte comparison failed.');
      }
    }
    stdout.writeln(
      'C# -> Dart: ${rows.length} authenticated plaintext byte comparisons passed.',
    );
  }
}
