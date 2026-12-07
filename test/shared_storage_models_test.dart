import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/discord_dtos.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/shared_storage_record.dart';
import 'package:organessonium/src/models/storage_layout.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/services/payload_message_cache.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'support/shared_storage_server.dart';

Map<String, dynamic> metadata() => {
  'schemaVersion': 2,
  'entryType': 'file',
  'fileId': 'opaque-legacy-id',
  'versionId': 'v1',
  'threadId': '100',
  'name': 'photo.jpg',
  'mimeType': 'image/jpeg',
  'sizeBytes': 123,
  'uploadedAt': '2026-10-15T10:00:00Z',
  'parentFolderId': 'root',
  'batchId': 'legacy-batch',
  'storage': {'version': 2, 'mode': 'shared', 'storageId': 'a' * 32},
  'encryption': {
    'version': 1,
    'mode': 'standard',
    'salt': 'EBESExQVFhcYGRobHB0eHw',
  },
  'chunkRefs': [
    {'index': 0, 'messageId': '200', 'attachmentId': '300'},
  ],
  'preview': {
    'thumbnailRef': {'messageId': '200', 'attachmentId': '301'},
  },
};
DiscordMessageDto message(String id) => DiscordMessageDto(
  id: id,
  content: '',
  authorIsBot: true,
  attachments: const [],
);

class _SizedFile extends Fake implements File {
  _SizedFile(this.size);
  final int size;
  @override
  String get path => 'virtual-file.bin';
  @override
  Future<int> length() async => size;
  @override
  Future<bool> exists() async => true;
}

class _MemoryTransfers extends TransferStateRepository {
  @override
  Future<PersistentTransferState> save(PersistentTransferState state) async =>
      state;
}

void main() {
  test(
    'an enlarged source cannot send more than 1 GiB into a shared checkpoint',
    () async {
      final manager = TransferManager(_MemoryTransfers());
      await manager.createUpload(
        transferId: 'changed-source',
        file: _SizedFile(1),
        targetFolderId: 'root',
      );
      final server = SharedStorageServer();
      await expectLater(
        server
            .storage(MemorySharedStore())
            .uploadFile(
              file: _SizedFile(1024 * 1024 * 1024 + 1),
              logicalPath: '/',
              parentFolderId: 'root',
              transferRecorder: manager.uploadRecorder('changed-source'),
            ),
        throwsFormatException,
      );
      expect(server.calls, isEmpty);
    },
  );
  test(
    'allocation checkpoints route exactly 1 GiB to shared and the next byte to dedicated',
    () async {
      final manager = TransferManager(_MemoryTransfers());
      for (final size in [0, 1, 1024 * 1024 * 1024, 1024 * 1024 * 1024 + 1]) {
        final state = await manager.createUpload(
          transferId: 'size-$size',
          file: _SizedFile(size),
          targetFolderId: 'root',
        );
        expect(state.payloadLayoutVersion, size <= 1024 * 1024 * 1024 ? 3 : 2);
        expect(state.sharedAllocationPending, size <= 1024 * 1024 * 1024);
        expect(
          state.storage?.mode,
          size <= 1024 * 1024 * 1024 ? null : 'dedicated',
        );
        expect(state.versionId, matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(
          PersistentTransferState.fromJson(state.toJson()).versionId,
          state.versionId,
        );
      }
    },
  );
  test(
    'storage, thumbnail refs, extension fields and history survive remote/local mutation round trips',
    () async {
      final data = metadata()
        ..['sync'] = {'deviceId': 'opaque-device', 'extension': 123};
      final file = const MetadataService()
          .parseMap(data)
          .toOrganessoniumFile(metadataMessageId: '400');
      final local = OrganessoniumFile.fromMap(
        file
            .copyWith(
              previousVersions: [file.archivedSnapshot(DateTime.utc(2026))],
            )
            .toMap(),
      );
      final changed = local.copyWith(
        versionId: 'v2',
        name: 'renamed.jpg',
        favorite: true,
        parentFolderId: 'photos',
      );
      final json = const MetadataService()
          .fileMetadataFromFile(changed)
          .toJson();
      final restored = FileMetadata.fromJson(Map<String, dynamic>.from(json));
      expect(restored.storage, file.storage);
      expect(restored.preview!.thumbnailRef, file.thumbnailRef);
      expect(restored.extensionFields['sync'], data['sync']);
      expect(restored.previousVersions.single.storage, file.storage);
      expect(
        restored.previousVersions.single.preview!.thumbnailRef,
        file.thumbnailRef,
      );
      expect(
        restored.previousVersions.single.extensionFields.containsKey('sync'),
        isFalse,
      );
      expect(restored.fileId, 'opaque-legacy-id');
      expect(
        (json['preview'] as Map).containsKey('thumbnailMessageId'),
        isFalse,
      );
    },
  );
  final invalidStorage = <Object?>[
    null,
    {},
    {'version': 1, 'mode': 'shared', 'storageId': 'a' * 32},
    {'version': 2, 'mode': 'shared'},
    {'version': 2, 'mode': 'shared', 'storageId': 'not-a-uuid'},
    {'version': 2, 'mode': 'other'},
    {'version': '2', 'mode': 'dedicated'},
  ];
  for (var i = 0; i < invalidStorage.length; i++) {
    test(
      'declared invalid storage $i is an error, never a legacy fallback',
      () {
        expect(
          () => FileMetadata.fromJson(
            metadata()..['storage'] = invalidStorage[i],
          ),
          throwsFormatException,
        );
      },
    );
  }
  final invalidThumbnail = <Object?>[
    null,
    {},
    {'messageId': '1'},
    {'attachmentId': '2'},
    {'messageId': '', 'attachmentId': '2'},
    {'messageId': 1, 'attachmentId': '2'},
  ];
  for (var i = 0; i < invalidThumbnail.length; i++) {
    test(
      'declared invalid thumbnail $i does not select a legacy attachment',
      () {
        expect(
          () => FileMetadata.fromJson(
            metadata()
              ..['preview'] = {
                'thumbnailMessageId': 'old',
                'thumbnailRef': invalidThumbnail[i],
              },
          ),
          throwsFormatException,
        );
      },
    );
  }
  test(
    'payload identities separate files, versions, attachments and salt in one pool',
    () {
      final a = FileMetadata.fromJson(
        metadata(),
      ).toOrganessoniumFile(metadataMessageId: '400');
      final b = FileMetadata.fromJson(
        metadata()..['fileId'] = 'other',
      ).toOrganessoniumFile(metadataMessageId: '401');
      expect(a.payloadCacheKey, isNot(b.payloadCacheKey));
      expect(a.canReusePayloadDetails(b), isFalse);
      expect(
        a.copyWith(versionId: 'v2').payloadCacheKey,
        isNot(a.payloadCacheKey),
      );
      expect(
        a
            .copyWith(
              thumbnailRef: const AttachmentReference(
                messageId: '200',
                attachmentId: 'new',
              ),
            )
            .payloadCacheKey,
        isNot(a.payloadCacheKey),
      );
    },
  );
  test(
    'late migrated journal records replay by logical BigInt order and reject unknown schemas',
    () {
      SharedStorageRecord record(
        String physical,
        String logical,
        String state,
      ) => SharedStorageRecord(
        {
          'schemaVersion': 1,
          'entryType': 'storageReference',
          'scope': 'file:f',
          'fileId': 'f',
          'ownerId': 'o',
          'state': state,
          'legacyNamesMessageId': logical,
          'payloads': [],
        },
        messageId: physical,
        channelId: 'journal',
      );
      final view = SharedStorageJournal()
        ..apply([
          record('99999999999999999999', '101', 'live'),
          record('9007199254740993', '102', 'released'),
        ]);
      expect(view.references['file:f']!.json['state'], 'released');
      expect(
        () => SharedStorageRecord(
          {'schemaVersion': 2, 'entryType': 'storageThread'},
          messageId: '1',
          channelId: 'x',
        ),
        throwsFormatException,
      );
      expect(
        () => SharedStorageRecord(
          {'schemaVersion': 1, 'entryType': 'storageFuture'},
          messageId: '1',
          channelId: 'x',
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'message cache deduplicates pending GETs, TTL starts at completion and waiter cancellation is isolated',
    () async {
      var now = DateTime.utc(2026), calls = 0;
      final cache = PayloadMessageCache(clock: () => now, capacity: 2);
      final pending = Completer<DiscordMessageDto>(), cancel = CancelToken();
      Future<DiscordMessageDto> load() {
        calls++;
        return pending.future;
      }

      final first = cache.get('t', 'm', load, cancelToken: cancel);
      final second = cache.get('t', 'm', load);
      final cancelled = expectLater(first, throwsA(isA<DioException>()));
      cancel.cancel();
      await cancelled;
      now = now.add(const Duration(minutes: 1));
      final third = cache.get('t', 'm', load);
      expect(calls, 1);
      pending.complete(message('m'));
      await Future.wait([second, third]);
      await cache.get(
        't',
        'm',
        () => throw StateError('TTL must start at completion'),
      );
      now = now.add(const Duration(seconds: 31));
      await cache.get('t', 'm', () async {
        calls++;
        return message('m');
      });
      expect(calls, 2);
      await cache.get('other', 'm', () async {
        calls++;
        return message('m');
      });
      expect(calls, 3);
      cache.invalidate('t', 'm');
      await cache.get('t', 'm', () async {
        calls++;
        return message('m');
      });
      expect(calls, 4);
    },
  );
  test(
    'a full pending cache waits for a slot instead of dropping or growing requests',
    () async {
      final cache = PayloadMessageCache(capacity: 1);
      final pending = Completer<DiscordMessageDto>();
      var calls = 0;
      final first = cache.get('t', 'a', () => pending.future);
      final second = cache.get('t', 'b', () async {
        calls++;
        return message('b');
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      pending.complete(message('a'));
      await Future.wait([first, second]);
      expect(calls, 1);
    },
  );
}
