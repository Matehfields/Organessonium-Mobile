import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/metadata_service.dart';

Map<String, dynamic> _metadata() => {
  'schemaVersion': 2,
  'entryType': 'file',
  'fileId': 'file',
  'threadId': 'thread',
  'name': 'photo.jpg',
  'mimeType': 'image/jpeg',
  'sizeBytes': 5,
  'uploadedAt': '2026-10-10T12:00:00Z',
  'batchId': 'batch',
  'parentFolderId': 'root',
  'chunkRefs': [
    {'index': 1, 'messageId': '100', 'attachmentId': '201'},
    {'index': 0, 'messageId': '100', 'attachmentId': '200'},
  ],
  'preview': {
    'video480p': {
      'sizeBytes': 9,
      'chunkRefs': [
        {'index': 0, 'messageId': '101', 'attachmentId': '202'},
      ],
    },
  },
};

void main() {
  test(
    'sorts references and preserves them through cache, history and metadata mutations',
    () async {
      final metadata = FileMetadata.fromJson(_metadata());
      expect(metadata.chunkRefs!.map((r) => r.attachmentId), ['200', '201']);
      expect(metadata.toJson(), isNot(contains('chunks')));
      final file = metadata.toOrganessoniumFile(metadataMessageId: 'names');
      final cached = OrganessoniumFile.fromMap(file.toMap());
      final withHistory = cached.copyWith(
        previousVersions: [cached.copyWith(id: 'previous')],
      );
      final restored = OrganessoniumFile.fromMap(withHistory.toMap());
      expect(restored.previousVersions.single.chunkRefs, cached.chunkRefs);
      expect(
        restored.previousVersions.single.videoPreviewChunkRefs,
        cached.videoPreviewChunkRefs,
      );
      final service = MetadataService();
      final input = _metadata()..['extension'] = {'keep': true};
      final changed = cached.copyWith(
        name: 'renamed.jpg',
        parentFolderId: 'target',
        favorite: true,
      );
      final output = service.mergeEntryJson(
        input,
        service.metadataFromFile(changed),
      );
      final roundtrip = service
          .parseMap(output)
          .toOrganessoniumFile(metadataMessageId: 'names');
      expect(roundtrip.chunkRefs, file.chunkRefs);
      expect(roundtrip.videoPreviewChunkRefs, file.videoPreviewChunkRefs);
      expect(roundtrip.videoPreviewSizeBytes, 9);
      expect(roundtrip.favorite, isTrue);
      expect(roundtrip.name, 'renamed.jpg');
      expect(output['extension'], {'keep': true});
      final encrypted = await service.serializeJsonForDiscord(output);
      expect(jsonDecode(encrypted.content)['format'], 'organessonium-metadata');
      expect(await service.codec.decode(encrypted.content), jsonEncode(output));
    },
  );

  test('invalid new references never fall back to legacy chunks', () {
    final invalid = <Object?>[
      null,
      [],
      {},
      [null],
      [
        {'index': -1, 'messageId': '100', 'attachmentId': '200'},
      ],
      [
        {'index': 1, 'messageId': '100', 'attachmentId': '200'},
      ],
      [
        {'index': 0, 'messageId': '', 'attachmentId': '200'},
      ],
      [
        {'index': 0, 'messageId': '100', 'attachmentId': ''},
      ],
      [
        {'index': 0, 'messageId': 100, 'attachmentId': '200'},
      ],
      [
        {'index': 0, 'messageId': '100', 'attachmentId': '200'},
        {'index': 1, 'messageId': '100', 'attachmentId': '200'},
      ],
      [
        {'index': 0, 'messageId': '100', 'attachmentId': '200'},
        {'index': 0, 'messageId': '100', 'attachmentId': '201'},
      ],
    ];
    for (final refs in invalid) {
      expect(
        () => FileMetadata.fromJson(
          _metadata()
            ..['chunkRefs'] = refs
            ..['chunks'] = ['legacy'],
        ),
        throwsFormatException,
      );
    }
    expect(
      () => FileMetadata.fromJson(_metadata()..['chunks'] = ['100', '100']),
      throwsFormatException,
    );
    final both = _metadata()
      ..['chunkRefs'] = [
        {'index': 0, 'messageId': '100', 'attachmentId': '200'},
        {'index': 1, 'messageId': '101', 'attachmentId': '201'},
      ]
      ..['chunks'] = ['100', '101'];
    expect(FileMetadata.fromJson(both).chunkRefs, hasLength(2));
    both['chunks'] = ['101', '100'];
    expect(() => FileMetadata.fromJson(both), throwsFormatException);
  });

  test(
    'legacy JSON keeps its layout and old checkpoints default to version 1',
    () {
      final input = _metadata()..remove('chunkRefs');
      input['chunks'] = ['old-a', 'old-b'];
      input['preview'] = {
        'video480p': {
          'sizeBytes': 9,
          'chunks': ['old-preview'],
        },
      };
      final metadata = FileMetadata.fromJson(input);
      expect(metadata.chunkRefs, isNull);
      final file = metadata.toOrganessoniumFile(metadataMessageId: 'names');
      final output = MetadataService()
          .metadataFromFile(file.copyWith(name: 'moved.jpg'))
          .toJson();
      expect(output['chunks'], ['old-a', 'old-b']);
      expect(output, isNot(contains('chunkRefs')));
      final checkpoint = PersistentTransferState.fromJson({
        'transferId': 'legacy',
        'transferType': 'upload',
        'fileName': 'old.bin',
        'uploadedChunks': [
          {'index': 0, 'messageId': 'old-a', 'sizeBytes': 123},
        ],
      });
      expect(checkpoint.payloadLayoutVersion, 1);
      expect(checkpoint.uploadedChunks.single.attachmentId, '');
      expect(
        () => PersistentTransferState.fromJson({'payloadLayoutVersion': 3}),
        throwsA(isA<PayloadLayoutException>()),
      );
      expect(
        () => PersistentTransferState.fromJson({
          'payloadLayoutVersion': 2,
          'totalChunks': 2,
          'uploadedChunks': [
            {'index': 0, 'messageId': 'a'},
          ],
        }),
        throwsA(isA<PayloadLayoutException>()),
      );
    },
  );

  test(
    'range encryption retains the desktop envelope and uses a fresh nonce on regeneration',
    () async {
      final directory = await Directory.systemTemp.createTemp('multi-range-');
      addTearDown(() => directory.delete(recursive: true));
      final source = await File(
        '${directory.path}/source.bin',
      ).writeAsBytes(List.generate(1000, (i) => i % 251));
      final service = EncryptionService();
      final metadata = EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.standard,
        salt: service.generateFileSalt(),
      );
      final nonce = <List<int>>[];
      for (var n = 0; n < 2; n++) {
        final output = File('${directory.path}/encrypted-$n.bin');
        await service.encryptFileRange(
          source: source,
          destination: output,
          offset: 200,
          length: 300,
          fileId: 'file',
          metadata: metadata,
          role: EncryptionPayloadRole.videoPreview,
          chunkIndex: 2,
          chunkCount: 4,
        );
        final bytes = await output.readAsBytes();
        final header = service.inspectEnvelope(bytes);
        expect(header.chunkIndex, 2);
        expect(header.chunkCount, 4);
        expect(header.role, EncryptionPayloadRole.videoPreview);
        nonce.add(header.nonce);
        expect(
          await service.decryptBytes(
            bytes,
            fileId: 'file',
            metadata: metadata,
            expectedRole: EncryptionPayloadRole.videoPreview,
            expectedChunkIndex: 2,
            expectedChunkCount: 4,
          ),
          (await source.readAsBytes()).sublist(200, 500),
        );
      }
      expect(nonce[0], isNot(nonce[1]));
    },
  );

  test(
    'decrypts C# standard/custom vectors and produces interoperable original/480p payloads',
    () async {
      final fixture =
          jsonDecode(
                await File(
                  'test/fixtures/multi-attachment-desktop-v1.json',
                ).readAsString(),
              )
              as Map;
      final service = EncryptionService(
        keyResolver: HkdfEncryptionKeyResolver(
          customMasterKeyProvider: _FixtureKey(
            base64Decode(fixture['customMasterKey'] as String),
          ),
        ),
      );
      final directory = await Directory.systemTemp.createTemp(
        'desktop-interop-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final cases = <Map<String, dynamic>>[];
      for (final value in fixture['cases'] as List) {
        final item = Map<String, dynamic>.from(value as Map);
        final encryption = EncryptionMetadata.fromJson(item['encryption']);
        final index = item['index'] as int;
        final count = item['chunkCount'] as int;
        final role = switch (item['role']) {
          'original' => EncryptionPayloadRole.original,
          'preview' => EncryptionPayloadRole.preview,
          _ => EncryptionPayloadRole.videoPreview,
        };
        final plain = base64Decode(item['plaintext'] as String);
        expect(
          await service.decryptBytes(
            base64Decode(item['payload'] as String),
            fileId: item['fileId'] as String,
            metadata: encryption,
            expectedRole: role,
            expectedChunkIndex: index + 1,
            expectedChunkCount: count,
          ),
          plain,
        );
        final source = await File(
          '${directory.path}/source',
        ).writeAsBytes([1, 2, 3, ...plain, 4, 5]);
        final output = File('${directory.path}/payload');
        await service.encryptFileRange(
          source: source,
          destination: output,
          offset: 3,
          length: plain.length,
          fileId: item['fileId'] as String,
          metadata: encryption,
          role: role,
          chunkIndex: index + 1,
          chunkCount: count,
        );
        item['payload'] = base64Encode(await output.readAsBytes());
        cases.add(item);
      }
      final metadata = <Map<String, Object?>>[];
      for (final mode in ['standard', 'custom']) {
        final selected = cases
            .where((c) => (c['encryption'] as Map)['mode'] == mode)
            .toList();
        final original = selected
            .where((c) => c['role'] == 'original')
            .toList();
        final video = selected.where((c) => c['role'] == 'video480p').toList();
        List<Map<String, Object>> refs(
          List<Map<String, dynamic>> items,
          String role,
        ) => [
          for (final c in items)
            {
              'index': c['index'] as int,
              'messageId': '$role-${(c['index'] as int) ~/ 10}',
              'attachmentId': '$mode-$role-${c['index']}',
            },
        ];
        final json = _metadata()
          ..['fileId'] = selected.first['fileId']
          ..['encryption'] = selected.first['encryption']
          ..['chunkRefs'] = refs(original, 'original')
          ..['sizeBytes'] = original.fold(
            0,
            (n, c) => n + base64Decode(c['plaintext'] as String).length,
          )
          ..['preview'] = {
            'video480p': {
              'chunkRefs': refs(video, 'video480p'),
              'sizeBytes': video.fold(
                0,
                (n, c) => n + base64Decode(c['plaintext'] as String).length,
              ),
            },
          };
        metadata.add(FileMetadata.fromJson(json).toJson());
      }
      final artifact = File(
        'build/multi-attachment-interop/dart-produced.json',
      );
      await artifact.parent.create(recursive: true);
      await artifact.writeAsString(
        jsonEncode({'cases': cases, 'metadata': metadata}),
      );
    },
  );
}

class _FixtureKey implements CustomEncryptionMasterKeyProvider {
  const _FixtureKey(this.bytes);
  final List<int> bytes;
  @override
  Future<SecretKey> loadMasterKey({required String keyId}) async =>
      SecretKey(bytes);
}
