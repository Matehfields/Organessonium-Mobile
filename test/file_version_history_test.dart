import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/folder_index.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/pending_deletion.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'support/shared_storage_server.dart';

OrganessoniumFile _file(String id) => OrganessoniumFile(
  id: id,
  name: 'photo.jpg',
  threadId: 'thread-$id',
  namesMessageId: 'registry',
  path: '/Photos',
  parentFolderId: 'photos',
  type: OrganessoniumEntryType.file,
  sizeBytes: 123,
  uploadedAt: DateTime.utc(2026, 9, 4),
  mimeType: 'image/jpeg',
  batchId: 'batch-$id',
  chunkMessageIds: ['chunk-$id'],
  previewMessageId: 'preview-$id',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testDirectory;
  setUp(() async {
    testDirectory = await Directory.systemTemp.createTemp(
      'file-version-regression-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => testDirectory.path,
        );
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await testDirectory.delete(recursive: true);
  });
  _archivedDeletionTests();

  for (final replaceAfterJournal in [false, true]) {
    test(
      replaceAfterJournal
          ? 'deletion rechecks the version after writing the cleanup intent'
          : 'a reopened deletion for v1 preserves a replacement at the same locator',
      () async {
        final server = SharedStorageServer();
        final service = server.storage(MemorySharedStore());
        server.channel('103');
        server.add('30', {
          'schemaVersion': 2,
          'entryType': 'folderIndex',
          'folderId': 'photos',
          'threadId': '103',
        });
        final approved = _file(
          'same',
        ).copyWith(namesMessageId: '9000', versionId: 'v1');
        final replacement = approved.copyWith(
          versionId: 'v2',
          threadId: 'new-payload',
          sizeBytes: 246,
        );
        server.channel(replacement.threadId);
        void publish(OrganessoniumFile file) {
          server.add(
            '103',
            const MetadataService().fileMetadataFromFile(file).toJson(),
            id: approved.namesMessageId,
          );
        }

        publish(replaceAfterJournal ? approved : replacement);
        if (replaceAfterJournal) {
          server.beforeMetadata = (record) {
            if (record['entryType'] == 'storageCleanup') publish(replacement);
          };
        }
        final persisted = PendingDeletionEntry.fromJson(
          Map<String, dynamic>.from(
            PendingDeletionEntry.fromFile(approved).toJson(),
          ),
        );

        await expectLater(
          service.deleteEntry(persisted.toFile()),
          throwsStateError,
        );
        expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
        expect(
          server.documents.where((r) => r['entryType'] == 'storageCleanup'),
          hasLength(replaceAfterJournal ? 1 : 0),
        );
        final stillPublished = await service.loadEntryDetails(
          namesMessageId: approved.namesMessageId,
          parentFolderId: approved.parentFolderId,
        );
        expect(stillPublished.versionId, 'v2');
        expect(stillPublished.threadId, replacement.threadId);
        expect(server.channels.containsKey(replacement.threadId), isTrue);
      },
    );
  }

  test(
    'history preserves payload identities through remote, local and delete checkpoints',
    () async {
      const encryption = EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.custom,
        salt: 'EBESExQVFhcYGRobHB0eHw',
        keyId: 'key-1',
      );
      final previous = _file('old').copyWith(
        encryption: encryption,
        videoPreviewChunkMessageIds: ['video-old'],
      );
      final current = _file('current').copyWith(previousVersions: [previous]);
      const metadata = MetadataService();
      final payload = await metadata.serializeForDiscord(
        metadata.metadataFromFile(current),
      );
      final remote = metadata
          .tryParseInline(
            await metadata.codec.decode(
              payload.usesAttachment ? payload.attachmentBody : payload.content,
            ),
          )!
          .toOrganessoniumFile(metadataMessageId: 'registry');
      final local = OrganessoniumFile.fromMap(remote.toMap());

      expect(local.id, 'current');
      expect(local.namesMessageId, 'registry');
      expect(local.isHistoricalVersion, isFalse);
      final version = local.previousVersions.single;
      expect(version.id, 'old');
      expect(version.threadId, 'thread-old');
      expect(version.chunkMessageIds, ['chunk-old']);
      expect(version.previewMessageId, 'preview-old');
      expect(version.videoPreviewChunkMessageIds, ['video-old']);
      expect(version.encryption, encryption);
      expect(version.previousVersions, isEmpty);
      expect(version.namesMessageId, isEmpty);
      expect(version.isHistoricalVersion, isTrue);

      final pending = PendingDeletionEntry.fromJson(
        Map<String, dynamic>.from(
          PendingDeletionEntry.fromFile(local).toJson(),
        ),
      ).toFile();
      expect(pending.previousVersions.single.threadId, 'thread-old');

      final legacyMap = _file('legacy').toMap()..remove('previous_versions');
      expect(OrganessoniumFile.fromMap(legacyMap).previousVersions, isEmpty);
      final legacyJson = metadata
          .fileMetadataFromFile(_file('legacy'))
          .toJson();
      expect(legacyJson.containsKey('previousVersions'), isFalse);
      expect(FileMetadata.fromJson(legacyJson).previousVersions, isEmpty);
      expect(
        () => metadata.serializeForDiscord(
          metadata.metadataFromFile(
            current.copyWith(previousVersions: [current]),
          ),
        ),
        throwsA(isA<MetadataValidationException>()),
      );
    },
  );

  test(
    'registry replacement PATCHes one message and replaces attachments on retries',
    () async {
      var rateLimited = true;
      var reject = false;
      var remoteContent = await const MetadataService().toInlineJson(
        const MetadataService().metadataFromFile(_file('old')),
      );
      final adapter = _RecordingAdapter((request) {
        if (reject) {
          return _jsonResponse(403, {'message': 'Missing Permissions'});
        }
        if (request.method == 'GET' &&
            request.path.startsWith('channels/names/messages?')) {
          return _jsonResponse(200, _folderMappings());
        }
        if (request.method == 'GET') {
          return _jsonResponse(200, {
            'id': 'registry',
            'author': {'bot': true},
            'content': remoteContent,
          });
        }
        if (request.body is FormData && rateLimited) {
          rateLimited = false;
          return _jsonResponse(429, {'retry_after': 0});
        }
        remoteContent = request.body is FormData
            ? _attachmentEnvelope(request.wireBody)
            : (request.body as Map)['content'] as String;
        return _jsonResponse(200, {'id': 'registry'});
      });
      final service = _service(adapter);
      final old = _file('old');
      final next = _file('next').copyWith(previousVersions: [old]);
      final saved = await service.replaceRegistryEntry(old, next);
      expect(saved.namesMessageId, 'registry');
      final firstWrite = adapter.requests.singleWhere(
        (r) => r.method == 'PATCH',
      );
      expect(firstWrite.path, 'channels/folder-post/messages/registry');
      expect((firstWrite.body as Map)['attachments'], isEmpty);
      final inline =
          jsonDecode(
                await MetadataCodec().decode(
                  (firstWrite.body as Map)['content'] as String,
                ),
              )
              as Map;
      expect((inline['previousVersions'] as List).single['fileId'], 'old');

      final large = next.copyWith(
        chunkMessageIds: List.generate(
          180,
          (index) => 'chunk-$index-with-long-id',
        ),
      );
      final largeSaved = await service.replaceRegistryEntry(saved, large);
      final multipartRequests = adapter.requests
          .where((r) => r.body is FormData)
          .toList();
      expect(multipartRequests, hasLength(2));
      for (final request in multipartRequests) {
        final form = request.body as FormData;
        final payload =
            jsonDecode(
                  form.fields
                      .singleWhere((field) => field.key == 'payload_json')
                      .value,
                )
                as Map;
        expect(payload['attachments'], [
          {'id': '0', 'filename': 'metadata.json'},
        ]);
        expect(request.wireBody, isNot(contains('"fileId":"old"')));
        final plaintext = await MetadataCodec().decode(
          _attachmentEnvelope(request.wireBody),
        );
        expect(plaintext, contains('"fileId":"old"'));
        expect(plaintext, contains('chunk-179-with-long-id'));
      }
      expect(
        identical(multipartRequests.first.body, multipartRequests.last.body),
        isFalse,
      );

      // Returning to inline metadata must remove the previous metadata attachment.
      await service.replaceRegistryEntry(largeSaved, next);
      final nextInline = adapter.requests.lastWhere((r) => r.method == 'PATCH');
      expect((nextInline.body as Map)['attachments'], isEmpty);
      reject = true;
      await expectLater(
        service.replaceRegistryEntry(saved, next),
        throwsException,
      );
      expect(
        adapter.requests
            .where((r) => r.method != 'GET')
            .every((request) => request.method == 'PATCH'),
        isTrue,
      );
    },
  );

  for (final accepted in [false, true]) {
    test(
      accepted
          ? 'registry verifies an accepted PATCH after the ACK is lost'
          : 'registry preserves the peer edit when a rate-limited PATCH retries',
      () async {
        const metadata = MetadataService();
        final old = _file('old');
        final peer = old.copyWith(
          versionId: 'peer',
          previousVersions: [_file('archive')],
        );
        var remoteContent = await metadata.toInlineJson(
          metadata.metadataFromFile(old),
        );
        final competing = await metadata.toInlineJson(
          metadata.metadataFromFile(peer),
        );
        final adapter = _RecordingAdapter((request) {
          if (request.path.startsWith('channels/names/messages?')) {
            return _jsonResponse(200, _folderMappings());
          }
          if (request.method == 'PATCH') {
            remoteContent = accepted
                ? (request.body as Map)['content'] as String
                : competing;
            return _jsonResponse(
              accepted ? 503 : 429,
              accepted
                  ? {'message': 'Accepted with lost ACK'}
                  : {'retry_after': 0},
            );
          }
          return _jsonResponse(200, {
            'id': 'registry',
            'author': {'bot': true},
            'content': remoteContent,
          });
        });
        final service = _service(adapter);
        final operation = service.replaceRegistryEntry(
          old,
          old.copyWith(favorite: true),
        );
        if (accepted) {
          expect((await operation).favorite, isTrue);
        } else {
          await expectLater(operation, throwsStateError);
          final current = await service.loadEntryDetails(
            namesMessageId: old.namesMessageId,
            parentFolderId: old.parentFolderId,
          );
          expect(current.versionId, 'peer');
          expect(current.previousVersions.single.id, 'archive');
          expect(current.favorite, isFalse);
        }
        expect(
          adapter.requests.where((r) => r.method == 'PATCH'),
          hasLength(1),
        );
      },
    );
  }

  test(
    'upload reports a Discord rate-limit wait on its own progress',
    () async {
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProvider,
            (_) async => testDirectory.path,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProvider, null),
      );
      var metadataAttempts = 0;
      final adapter = _RecordingAdapter((request) {
        if (request.method == 'GET' &&
            request.path.startsWith('channels/names/messages?')) {
          return _jsonResponse(200, [
            for (final folder in const [
              FolderIndexEntry(folderId: 'root', threadId: 'root-post'),
              FolderIndexEntry(folderId: 'synchronized', threadId: 'sync-post'),
            ])
              {
                'id': 'mapping-${folder.folderId}',
                'author': {'bot': true},
                'content': jsonEncode(folder.toMappingJson()),
              },
          ]);
        }
        if (request.path == 'channels/forum/threads') {
          return _jsonResponse(200, {
            'id': 'file-thread',
            'message': {
              'id': 'first-part',
              'attachments': [
                {
                  'id': 'first-attachment',
                  'filename': 'chunk-1.bin',
                  'size': 74,
                },
              ],
            },
          });
        }
        if (request.path == 'channels/file-thread' &&
            request.method == 'PATCH') {
          expect(request.body, {'archived': true});
          expect(metadataAttempts, 4);
          return _jsonResponse(200, {'id': 'file-thread'});
        }
        if (request.path == 'channels/root-post' && request.method == 'PATCH') {
          expect(request.body, {'archived': false});
          return _jsonResponse(200, {'id': 'root-post'});
        }
        if (request.path == 'channels/root-post/messages') {
          metadataAttempts++;
          if (metadataAttempts == 1) {
            return _jsonResponse(400, {
              'message': 'Thread is archived',
              'code': 50083,
            });
          }
          if (metadataAttempts == 2) {
            return _jsonResponse(429, {'retry_after': 0});
          }
          if (metadataAttempts == 3) {
            return _jsonResponse(504, {'message': 'Gateway timeout'});
          }
          return _jsonResponse(200, {'id': 'registry'});
        }
        return _jsonResponse(404, {'message': 'Unexpected test request'});
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://discord.test/'))
        ..httpClientAdapter = adapter;
      final service = DiscordRestStorageService(
        const AppSettings(
          namesChannelId: 'names',
          appsForumId: 'forum',
          language: 'en',
        ),
        dio: dio,
      );
      final directory = await Directory.systemTemp.createTemp(
        'organessonium-rate-limit-',
      );
      addTearDown(() async {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });
      final source = File(
        '${directory.path}${Platform.pathSeparator}photo.jpg',
      );
      await source.writeAsBytes(const [1, 2, 3, 4], flush: true);
      final messages = <String>[];
      final retryTimes = <DateTime?>[];
      final manager = TransferManager(TransferStateRepository());
      await manager.save(
        PersistentTransferState.upload(
          transferId: 'legacy-rate-limit',
          sourcePath: source.path,
          fileName: 'photo.jpg',
          mimeType: 'image/jpeg',
          sizeBytes: 4,
          targetFolderId: 'root',
        ),
      );

      final uploaded = await service.uploadFile(
        file: source,
        logicalPath: '/',
        parentFolderId: 'root',
        onProgress: (_, message) => messages.add(message),
        onRetryWait: retryTimes.add,
        transferRecorder: manager.uploadRecorder('legacy-rate-limit'),
      );

      expect(uploaded.namesMessageId, 'registry');
      expect(metadataAttempts, 4);
      expect(retryTimes.whereType<DateTime>(), isNotEmpty);
      expect(retryTimes.last, isNull);
      expect(adapter.requests.last.body, {'archived': true});
      expect(
        messages.any((message) => message.startsWith('Discord timeout.')),
        isTrue,
      );
      expect(
        messages.any((message) => message.startsWith('Discord rate limit.')),
        isTrue,
      );
    },
  );

  test(
    'delete hydrates legacy history and persists cleanup before reclaiming versions',
    () async {
      final server = SharedStorageServer();
      final service = server.storage(MemorySharedStore());
      server.channel('103');
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': 'photos',
        'threadId': '103',
      });
      server.channel('thread-current');
      server.channel('thread-old');
      final current = _file(
        'current',
      ).copyWith(namesMessageId: '9000', previousVersions: [_file('old')]);
      server.add(
        '103',
        const MetadataService().fileMetadataFromFile(current).toJson(),
        id: '9000',
      );
      server.getFailure = 403;
      server.getFailureChannel = 'thread-old';
      await service.deleteEntry(current.copyWith(previousVersions: const []));
      expect(server.messages['103']!.containsKey('9000'), isFalse);
      expect(server.channels.containsKey('thread-old'), isTrue);
      expect(service.pendingStorageCleanupFileIds, contains(current.id));
      expect(
        server.documents.where((d) => d['entryType'] == 'storageCleanup'),
        hasLength(1),
      );
      server.getFailure = null;
      await service.recoverSharedStorage(const []);
      expect(server.channels.containsKey('thread-old'), isFalse);
      expect(
        server.documents.where(
          (d) => d['entryType'] == 'storageCleanupApplied',
        ),
        hasLength(1),
      );
      await service.deleteEntry(current);
      expect(
        server.documents.where((d) => d['entryType'] == 'storageCleanup'),
        hasLength(1),
      );
      server.add(
        '103',
        const MetadataService()
            .fileMetadataFromFile(_file('replacement'))
            .toJson(),
        id: '9000',
      );
      await expectLater(service.deleteEntry(current), throwsStateError);
    },
  );
}

void _archivedDeletionTests() {
  test(
    'permanent deletion wakes an archived metadata post and refuses inaccessible metadata',
    () async {
      final server = SharedStorageServer();
      final service = server.storage(MemorySharedStore());
      server.channel('103', archived: true);
      server.add('30', {
        'schemaVersion': 2,
        'entryType': 'folderIndex',
        'folderId': 'photos',
        'threadId': '103',
      });
      server.channel('thread-current');
      final current = _file('current').copyWith(namesMessageId: '9000');
      server.add(
        '103',
        const MetadataService().fileMetadataFromFile(current).toJson(),
        id: '9000',
      );
      server.getFailure = 403;
      server.getFailureChannel = '103';
      final before = server.calls.length;
      await expectLater(
        service.deleteEntry(current),
        throwsA(isA<DiscordRestException>()),
      );
      expect(server.calls.skip(before).every((r) => r.$1 == 'GET'), isTrue);
      expect(server.channels.containsKey(current.threadId), isTrue);
      server.getFailure = null;
      await service.deleteEntry(current);
      expect(server.messages['103']!.containsKey('9000'), isFalse);
      expect(server.calls.any((r) => r == ('PATCH', '/channels/103')), isTrue);
    },
  );
}

DiscordRestStorageService _service(_RecordingAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://discord.test/'))
    ..httpClientAdapter = adapter;
  return DiscordRestStorageService(
    const AppSettings(
      namesChannelId: 'names',
      foldersForumId: 'folders',
      serialChannelId: 'serial',
    ),
    dio: dio,
  );
}

List<Map<String, Object>> _folderMappings() => [
  for (final entry in const [
    FolderIndexEntry(folderId: 'root', threadId: 'root-post'),
    FolderIndexEntry(folderId: 'synchronized', threadId: 'sync-post'),
    FolderIndexEntry(folderId: 'photos', threadId: 'folder-post'),
  ])
    {
      'id': 'map-${entry.folderId}',
      'author': {'bot': true},
      'content': jsonEncode(entry.toMappingJson()),
    },
];

String _attachmentEnvelope(String body) {
  final start = body.indexOf('{"format":');
  return body.substring(start, body.indexOf('}', start) + 1);
}

ResponseBody _jsonResponse(int status, Object? body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

class _Request {
  _Request(this.method, this.path, this.body, this.wireBody);
  final String method;
  final String path;
  final Object? body;
  final String wireBody;
}

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.respond);
  final ResponseBody Function(_Request) respond;
  final List<_Request> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = await requestStream?.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
    final request = _Request(
      options.method,
      options.path,
      options.data,
      utf8.decode(bytes ?? [], allowMalformed: true),
    );
    requests.add(request);
    return respond(request);
  }

  @override
  void close({bool force = false}) {}
}
