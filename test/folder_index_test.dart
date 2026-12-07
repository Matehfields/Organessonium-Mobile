import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/folder_index.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/serial_message_envelope.dart';
import 'package:organessonium/src/services/folder_serial_codec.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/crypto/serial_metadata_transport.dart';

import 'support/shared_storage_server.dart';

void main() {
  test(
    'a lost serial POST leaves the old mapping valid and recovers without a second POST',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final store = MemorySharedStore();
      final publisher = server.storage(store);
      final transport = SerialMetadataTransport(MetadataCodec());
      Future<Uint8List> generation(int day) => transport.encode(
        const FolderSerialCodec().encodeFolder(
          FolderSerial(
            folderId: 'root',
            parentFolderId: 'root',
            folderName: 'root',
            generatedAt: DateTime.utc(2026, 11, day),
            aggregate: FolderSerialAggregate.empty,
            children: const [],
          ),
        ),
      );
      final original = await generation(1);
      await publisher.synchronizeSerials({'root': original});
      final originalId =
          (await publisher.loadSerialCatalog())['root']!.messageId;
      final next = await generation(2);
      server.unknownSerialAck = true;
      await expectLater(
        publisher.synchronizeSerials({'root': next}),
        throwsA(isA<Exception>()),
      );

      final peer = server.storage(MemorySharedStore());
      expect(await peer.downloadSerial('root'), original);
      final restarted = server.storage(store);
      await restarted.recoverPendingSerialPublications(
        shouldYield: () => false,
      );

      expect(
        await server.storage(MemorySharedStore()).downloadSerial('root'),
        next,
      );
      expect(server.messages['50'], contains(originalId));
      expect(
        server.calls.where((call) => call == ('POST', '/channels/50/messages')),
        hasLength(2),
      );
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );
  test(
    'keeps every folder visible across interrupted index conversion',
    () async {
      final server = SharedStorageServer();
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      const entries = [
        FolderIndexEntry(folderId: 'root', threadId: '100'),
        FolderIndexEntry(folderId: 'one', threadId: '601'),
        FolderIndexEntry(folderId: 'two', threadId: '602'),
        FolderIndexEntry(folderId: 'three', threadId: '603'),
      ];
      final names = server.messages['30']!..clear();
      final legacy = server.add('30', FolderIndexManifest(entries).toJson());
      for (final entry in [...entries.skip(1), entries.first]) {
        server.add('30', entry.toMappingJson());
        final reopened = server.storage(MemorySharedStore());
        final index = await reopened.loadFolderIndex(force: true);
        expect(
          index.entries.keys,
          unorderedEquals(entries.map((e) => e.folderId)),
        );
        expect(index[entry.folderId]!.namesMessageId, isNotEmpty);
        expect(names.containsKey(legacy['id']), isTrue);
      }
      server.add('30', entries.last.copyWith(threadId: '604').toMappingJson());
      await expectLater(
        server.storage(MemorySharedStore()).loadFolderIndex(force: true),
        throwsStateError,
      );
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );

  test('keeps the legacy aggregate manifest readable', () {
    final manifest = FolderIndexManifest([
      const FolderIndexEntry(folderId: 'root', threadId: 'thread-root'),
      const FolderIndexEntry(
        folderId: 'photos',
        threadId: 'thread-photos',
        serialMessageId: 'serial-photos',
        serialSha256:
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      ),
      const FolderIndexEntry(folderId: favoritesSerialId, threadId: ''),
    ]);

    final decoded = FolderIndexManifest.fromJson(manifest.toJson());

    expect(decoded['root']?.threadId, 'thread-root');
    expect(decoded['photos']?.threadId, 'thread-photos');
    expect(decoded['photos']?.serialMessageId, 'serial-photos');
    expect(decoded[favoritesSerialId]?.threadId, isEmpty);
  });

  test(
    'a missing serial renews the cached mapping once and verifies the new bytes',
    () async {
      final server = SharedStorageServer()..channel('50', type: 0);
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final storage = server.storage(MemorySharedStore());
      const old = FolderIndexEntry(
        folderId: 'root',
        threadId: '100',
        serialMessageId: '9000',
        serialSha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      server.add('30', old.toMappingJson());
      await storage.loadFolderIndex();
      final bytes = const FolderSerialCodec().encodeFolder(
        FolderSerial(
          folderId: 'root',
          parentFolderId: 'root',
          folderName: 'root',
          generatedAt: DateTime.utc(2026),
          aggregate: FolderSerialAggregate.empty,
          children: const [],
        ),
      );
      final digest = sha256.convert(bytes).toString();
      const attachmentId = 'serial-v2';
      server.bytes[attachmentId] = bytes;
      final caption = SerialMessageEnvelope(folderId: 'root', sha256: digest);
      final serial = server.add(
        '50',
        jsonDecode(caption.encode()) as Map<String, dynamic>,
        id: '9001',
      );
      serial['attachments'] = [
        {
          'id': attachmentId,
          'filename': 'root.bin',
          'size': bytes.length,
          'url': 'https://cdn.discordapp.com/$attachmentId',
        },
      ];
      server.add(
        '30',
        old
            .copyWith(serialMessageId: '9001', serialSha256: digest)
            .toMappingJson(),
      );
      server.calls.clear();
      expect(
        await storage.downloadSerial('root', expectedSha256: old.serialSha256),
        bytes,
      );
      expect(
        server.calls.where((c) => c == ('GET', '/channels/30/messages')),
        hasLength(1),
      );
    },
  );

  test('rejects malformed and duplicate folder mappings', () {
    expect(
      () => FolderIndexManifest([
        const FolderIndexEntry(folderId: 'root', threadId: 'thread-root'),
        const FolderIndexEntry(folderId: 'root', threadId: 'other-thread'),
      ]),
      throwsA(isA<FolderIndexValidationException>()),
    );
    expect(
      () => FolderIndexManifest.fromJson({
        'schemaVersion': legacyFolderIndexManifestSchemaVersion,
        'entryType': folderIndexEntryType,
        'folders': [
          {
            'folderId': 'photos',
            'threadId': 'thread-photos',
            'serialSha256': 'bad',
          },
        ],
      }),
      throwsA(isA<FolderIndexValidationException>()),
    );
  });

  test('reads and writes the current per-folder mapping message', () {
    final entry = FolderIndexEntry.fromMappingJson({
      'schemaVersion': 2,
      'entryType': 'folderIndex',
      'folderId': 'photos',
      'threadId': 'thread-photos',
      'serialMessageId': 'serial-photos',
      'serialSha256':
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    }, namesMessageId: 'names-photos');

    expect(entry.namesMessageId, 'names-photos');
    expect(entry.toMappingJson(), {
      'schemaVersion': folderIndexSchemaVersion,
      'entryType': folderIndexEntryType,
      'folderId': 'photos',
      'threadId': 'thread-photos',
      'serialMessageId': 'serial-photos',
      'serialSha256':
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    });
  });
}
