import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/storage_layout.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/runtime_memory_service.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';
import 'package:organessonium/src/services/transfer_concurrency_gate.dart';
import 'package:dio/dio.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late SharedStorageServer server;
  late MemorySharedStore local;
  late DiscordRestStorageService storage;
  late TransferManager manager;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('shared-storage-v2-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    server = SharedStorageServer();
    local = MemorySharedStore();
    storage = server.storage(local);
    manager = TransferManager(TransferStateRepository());
  });

  void seedReadIndexHeaders() {
    for (final (threadId, folderId) in [
      ('100', 'root'),
      ('101', 'storage-v2'),
    ]) {
      server.add(threadId, {
        'schemaVersion': 2,
        'entryType': 'folderIndexHeader',
        'folderId': folderId,
        'parentFolderId': 'root',
        'name': folderId,
      }, id: threadId);
    }
  }

  tearDown(() async {
    server.dio.close();
    server.cdn.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    await directory.delete(recursive: true);
  });
  Future<File> source(String name, int seed) => File(
    '${directory.path}/$name',
  ).writeAsBytes(List.generate(256, (i) => (i + seed) % 251));
  Future<OrganessoniumFile> upload(
    String id, {
    bool thumbnail = true,
    File? selectedFile,
  }) async {
    final file = selectedFile ?? await source('$id.jpg', id.length);
    final preview = thumbnail ? await source('$id-thumb.jpg', 42) : null;
    if (manager.stateFor(id) == null) {
      await manager.createUpload(
        transferId: id,
        file: file,
        targetFolderId: 'root',
      );
    }
    return storage.uploadFile(
      file: file,
      logicalPath: '/',
      parentFolderId: 'root',
      previewFile: preview,
      transferRecorder: manager.uploadRecorder(id),
    );
  }

  Future<(String, String)> snapshotEnvelope() async {
    final clock = Stopwatch()..start();
    while (!local.data.keys.any(
          (key) => key.endsWith('/journal_snapshot_v1'),
        ) &&
        clock.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final key = local.data.keys.singleWhere(
      (key) => key.endsWith('/journal_snapshot_v1'),
    );
    return (key, local.data[key]!['envelope'] as String);
  }

  test(
    'an upload reuses its journal thread until publication completes',
    () async {
      server.channel('101', archived: true);
      final file = await upload('archive-once');
      final journalToggles = server.calls.where(
        (call) => call == ('PATCH', '/channels/101'),
      );
      expect(journalToggles, hasLength(2));
      expect(
        server.calls.where((call) => call == ('GET', '/channels/101')),
        hasLength(1),
      );
      expect(server.channels['101']!['thread_metadata']['archived'], isTrue);
      expect(
        server.documents.map((record) => record['entryType']),
        containsAll([
          'storageBatchPlan',
          'storageBatchReceipt',
          'storageReference',
        ]),
      );
      final downloaded = await storage.downloadFile(
        file: file,
        targetDirectory: Directory('${directory.path}/journal-reuse'),
      );
      expect(
        await File(downloaded).readAsBytes(),
        await File('${directory.path}/archive-once.jpg').readAsBytes(),
      );
    },
  );

  test('a verified download survives a rejected read release', () async {
    seedReadIndexHeaders();
    final file = await upload('release-retry', thumbnail: false);
    var rejectRelease = true;
    String? blockedScope;
    server.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          final data = request.data;
          if (rejectRelease &&
              request.method == 'POST' &&
              request.uri.path == '/channels/101/messages' &&
              data is Map &&
              data['content'] is String) {
            final document =
                jsonDecode(await server.codec.decode(data['content'] as String))
                    as Map;
            if (document['entryType'] == 'storageReference' &&
                document['state'] == 'released' &&
                (document['scope'] as String).startsWith('preview:')) {
              blockedScope = document['scope'] as String;
              return handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.badResponse,
                  response: Response(
                    requestOptions: request,
                    statusCode: 403,
                    data: {'code': 50013},
                  ),
                ),
              );
            }
          }
          handler.next(request);
        },
      ),
    );

    final path = await storage.downloadFile(
      file: file,
      targetDirectory: Directory('${directory.path}/release-retry'),
    );
    expect(
      await File(path).readAsBytes(),
      await File('${directory.path}/release-retry.jpg').readAsBytes(),
    );
    expect(blockedScope, isNotNull);
    expect(
      local.data.values.where((marker) => marker['releasePending'] == true),
      hasLength(1),
    );

    rejectRelease = false;
    await server.storage(local).recoverSharedStorage(const []);
    expect(
      server.documents
          .where((document) => document['scope'] == blockedScope)
          .last['state'],
      'released',
    );
    expect(
      local.data.values.where((marker) => marker['releasePending'] == true),
      isEmpty,
    );
  });

  test(
    'uploads and downloads reuse the authenticated journal after restart',
    () async {
      for (var i = 0; i < 220; i++) {
        server.add('101', {
          'schemaVersion': 2,
          'entryType': 'folderIndexHeader',
        });
      }
      final original = await upload('before-restart', thumbnail: false);
      final clock = Stopwatch()..start();
      while (!local.data.keys.any(
            (key) => key.endsWith('/journal_snapshot_v1'),
          ) &&
          clock.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(local.data.keys, anyElement(endsWith('/journal_snapshot_v1')));

      storage = server.storage(local);
      final olderJournalPages = <String>[];
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final before = request.uri.queryParameters['before'];
            if (request.method == 'GET' &&
                request.uri.path == '/channels/101/messages' &&
                before != null) {
              olderJournalPages.add(before);
            }
            handler.next(request);
          },
        ),
      );
      server.calls.clear();
      final path = await storage.downloadFile(
        file: original,
        targetDirectory: Directory('${directory.path}/after-restart'),
      );
      expect(
        await File(path).readAsBytes(),
        await File('${directory.path}/before-restart.jpg').readAsBytes(),
      );
      expect(
        server.calls.where((call) => call == ('GET', '/channels/101/messages')),
        hasLength(1),
      );
      final uploaded = await upload('after-restart', thumbnail: false);
      expect(uploaded.threadId, original.threadId);
      expect(olderJournalPages, isEmpty);
    },
  );

  test('clearing manual history preserves a gallery upload retry', () async {
    final file = await source('gallery-history-retry.jpg', 7);
    for (final id in ['gallery-history-retry', 'manual-history']) {
      await manager.createUpload(
        transferId: id,
        file: file,
        targetFolderId: 'root',
      );
      await manager.fail(id, StateError('Interrupted before publication'));
    }
    await manager.clearHistory();
    expect(manager.stateFor('manual-history'), isNull);
    final uploaded = await storage.uploadFile(
      file: file,
      logicalPath: '/',
      parentFolderId: 'root',
      transferRecorder: manager.uploadRecorder('gallery-history-retry'),
    );
    final restored = await storage.loadFolderEntries(folderId: 'root');
    expect(restored.single.id, uploaded.id);
    expect(uploaded.chunkRefs, hasLength(1));
  });

  test('resumes a cancelled batch that never reached the server', () async {
    const id = 'cancelled-before-acceptance';
    final file = await source('$id.jpg', id.length);
    final thumbnail = await source('$id-thumb.jpg', 42);
    await manager.createUpload(
      transferId: id,
      file: file,
      targetFolderId: 'root',
    );
    final token = CancelToken(), started = Completer<void>();
    final blocker = InterceptorsWrapper(
      onRequest: (request, handler) async {
        final body = request.data;
        if (body is FormData &&
            body.files.any((f) => f.value.filename?.endsWith('.bin') == true)) {
          started.complete();
          handler.reject(await request.cancelToken!.whenCancel);
          return;
        }
        handler.next(request);
      },
    );
    server.dio.interceptors.insert(0, blocker);
    final attempt = storage.uploadFile(
      file: file,
      logicalPath: '/',
      parentFolderId: 'root',
      previewFile: thumbnail,
      transferRecorder: manager.uploadRecorder(id),
      cancelToken: token,
    );
    final cancelled = expectLater(attempt, throwsA(isA<DioException>()));
    await started.future.timeout(const Duration(seconds: 5));
    token.cancel('Pause gallery');
    await cancelled;
    expect(server.batches, isEmpty);
    final checkpoint = manager.stateFor(id)!;
    server.dio.interceptors.remove(blocker);
    storage = server.storage(local);
    final uploaded = await upload(id);
    expect(uploaded.id, checkpoint.fileId);
    expect(uploaded.versionId, checkpoint.versionId);
    expect(server.batches, hasLength(1));
    expect(
      (await storage.loadFolderEntries(folderId: 'root')).single.id,
      uploaded.id,
    );
  });

  test(
    'old pending batches resume without rereading the journal history',
    () async {
      const id = 'old-pending-batch';
      server.unknownAck = true;
      await expectLater(upload(id), throwsA(anything));
      final documents = await Future.wait(
        server.messages['101']!.values.map(server.decode),
      );
      final plan = documents.whereType<Map<String, dynamic>>().singleWhere(
        (d) => d['entryType'] == 'storageBatchPlan',
      );
      final oldIntent = local.data.entries.singleWhere(
        (entry) => (entry.value['plan'] as Map?)?['batchId'] == plan['batchId'],
      );
      final account = oldIntent.key.split('/').first;
      local.data.remove(oldIntent.key);
      final laterPlan = {
        ...plan,
        'batchId': 'ffffffffffffffffffffffffffffffff',
        'parts': [(plan['parts'] as List).first],
      };
      server.add('101', laterPlan);
      await local.write(account, 'batch_${laterPlan['batchId']}', {
        'plan': laterPlan,
        'posted': true,
        'paths': <String>[],
      });
      for (var i = 0; i < 260; i++) {
        server.add('101', {
          ...plan,
          'batchId': i.toRadixString(16).padLeft(32, '0'),
          'parts': [
            for (final part in plan['parts'] as List)
              {
                ...part as Map,
                'fileId': 'another-file',
                'versionId': 'another-version',
              },
          ],
        });
      }
      final readCursors = <String>{};
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final cursor = request.uri.queryParameters['before'];
            if (request.method == 'GET' &&
                request.uri.path == '/channels/101/messages' &&
                cursor != null &&
                !readCursors.add(cursor)) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  error: StateError('Journal history was requested again'),
                ),
              );
              return;
            }
            handler.next(request);
          },
        ),
      );
      storage = server.storage(local);
      final recovered = await upload(id);
      expect(server.batches, hasLength(1));
      expect(
        (await storage.loadFolderEntries(folderId: 'root')).single.id,
        recovered.id,
      );
    },
  );

  test('foreground upload preempts a stalled startup cleanup read', () async {
    final retained = await upload('retained');
    server.add('101', {
      'schemaVersion': 1,
      'entryType': 'storageCleanup',
      'operationId': 'blocked-cleanup',
      'fileId': 'retain',
      'scope': 'file:retain',
      'metadataThreadId': '100',
      'metadataMessageId': retained.namesMessageId,
      'payloads': <dynamic>[],
    });
    final started = Completer<void>(), release = Completer<void>();
    server.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (r, h) async {
          if (r.method == 'GET' &&
              r.uri.path ==
                  '/channels/100/messages/${retained.namesMessageId}' &&
              !started.isCompleted) {
            started.complete();
            await release.future;
          }
          h.next(r);
        },
      ),
    );
    final recovery = storage.recoverSharedStorage([]);
    try {
      await started.future.timeout(const Duration(seconds: 5));
      final sent = await upload('priority').timeout(const Duration(seconds: 5));
      expect(
        (await storage.loadFolderEntries(folderId: 'root')).map((f) => f.id),
        contains(sent.id),
      );
      expect(release.isCompleted, isFalse);
    } finally {
      release.complete();
      await recovery;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });

  test(
    'pausing a gallery reservation read releases the shared upload slot',
    () async {
      final gate = TransferConcurrencyGate(maxConcurrent: 1),
          token = CancelToken();
      final started = Completer<void>(), release = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' &&
                r.uri.path == '/channels/101/messages' &&
                !started.isCompleted) {
              started.complete();
              await release.future;
            }
            h.next(r);
          },
        ),
      );
      final file = await source('paused-gallery.jpg', 1);
      final gallery = gate.run(
        () => storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          cancelToken: token,
        ),
        cancelToken: token,
      );
      final canceled = expectLater(
        gallery,
        throwsA(
          isA<DioException>().having(CancelToken.isCancel, 'canceled', true),
        ),
      );
      try {
        await started.future.timeout(const Duration(seconds: 5));
        final manual = gate.run(() => upload('manual-after-pause'));
        token.cancel('Gallery paused');
        await canceled.timeout(const Duration(seconds: 2));
        final sent = await manual.timeout(const Duration(seconds: 5));
        expect(
          (await storage.loadFolderEntries(folderId: 'root')).single.id,
          sent.id,
        );
        expect(release.isCompleted, isFalse);
      } finally {
        release.complete();
      }
    },
  );

  test(
    'pausing history recovery releases its slot and preserves accepted bytes',
    () async {
      server.unknownAck = true;
      await expectLater(upload('paused-history'), throwsException);
      storage = server.storage(local);
      final started = Completer<void>(), release = Completer<void>();
      var reads = 0;
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' &&
                r.uri.path == '/channels/30/messages' &&
                ++reads == 2) {
              started.complete();
              await release.future;
            }
            h.next(r);
          },
        ),
      );
      final gate = TransferConcurrencyGate(maxConcurrent: 1),
          token = CancelToken();
      final file = await source('paused-history.jpg', 'paused-history'.length);
      final gallery = gate.run(
        () => storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          previewFile: null,
          transferRecorder: manager.uploadRecorder('paused-history'),
          cancelToken: token,
        ),
        cancelToken: token,
      );
      final canceled = expectLater(
        gallery,
        throwsA(
          isA<DioException>().having(CancelToken.isCancel, 'canceled', true),
        ),
      );
      try {
        await started.future.timeout(const Duration(seconds: 5));
        final manual = gate.run(() => upload('manual-during-recovery'));
        token.cancel('Gallery paused');
        await canceled.timeout(const Duration(seconds: 2));
        await manual.timeout(const Duration(seconds: 5));
        expect(release.isCompleted, isFalse);
        release.complete();
        final resumed = await upload('paused-history');
        expect(resumed.chunkRefs, isNotEmpty);
        expect(server.batches, hasLength(2));
      } finally {
        if (!release.isCompleted) release.complete();
      }
    },
  );

  test(
    'foreground upload completes while orphan references are being scanned',
    () async {
      final existing = await upload('existing');
      final catalog = Map<String, dynamic>.from(
        server.documents.lastWhere((d) => d['entryType'] == 'storageThread'),
      );
      catalog['members'] = [
        {
          'fileId': existing.id,
          'pendingVersions': ['abandoned-version'],
        },
      ];
      catalog['revision'] = (catalog['revision'] as int) + 1;
      server.add('101', catalog);
      final scanStarted = Completer<void>();
      final releaseScan = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' &&
                r.uri.path == '/channels/100/messages' &&
                !scanStarted.isCompleted) {
              scanStarted.complete();
              await releaseScan.future;
            }
            h.next(r);
          },
        ),
      );
      final recovery = storage.recoverSharedStorage([]);
      try {
        await scanStarted.future.timeout(const Duration(seconds: 5));
        final incoming = await upload(
          'foreground',
        ).timeout(const Duration(seconds: 3));
        final remote = await storage.loadEntryDetails(
          namesMessageId: incoming.namesMessageId,
          parentFolderId: 'root',
        );
        expect(remote.id, incoming.id);
        expect(remote.hasPayloadChunks, isTrue);
      } finally {
        releaseScan.complete();
        await recovery;
      }
    },
  );

  test(
    'a card thumbnail loads while startup cleanup holds the writer',
    () async {
      final file = await upload('cleanup-priority');
      server.add('101', {
        'schemaVersion': 1,
        'entryType': 'storageCleanup',
        'operationId': 'cleanup-priority',
        'fileId': 'retain-existing',
        'scope': 'file:retain-existing',
        'metadataThreadId': '100',
        'metadataMessageId': file.namesMessageId,
        'payloads': <dynamic>[],
      });
      final cleanupStarted = Completer<void>();
      final releaseCleanup = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.method == 'GET' &&
                r.path == 'channels/100/messages/${file.namesMessageId}' &&
                !cleanupStarted.isCompleted) {
              cleanupStarted.complete();
              await releaseCleanup.future;
            }
            h.next(r);
          },
        ),
      );
      final recovery = storage.recoverSharedStorage([]);
      try {
        await cleanupStarted.future.timeout(const Duration(seconds: 5));
        final path = await storage
            .downloadPreview(
              file: file,
              targetPath: '${directory.path}/priority-preview.jpg',
            )
            .timeout(const Duration(seconds: 2));
        expect(
          await File(path!).readAsBytes(),
          await source('expected.jpg', 42).then((f) => f.readAsBytes()),
        );
      } finally {
        releaseCleanup.complete();
        await recovery;
      }
    },
  );

  test(
    'five photos and thumbnails share one ten-attachment message with exact IDs',
    () async {
      var memoryReads = 0;
      storage = server.storage(
        local,
        uploadMemory: UploadMemorySampler(
          isAndroid: true,
          elapsed: () => Duration.zero,
          readMemory: () async {
            memoryReads++;
            return const RuntimeMemoryInfo(
              availableBytes: 2 * 1024 * 1024 * 1024,
              thresholdBytes: 256 * 1024 * 1024,
              lowMemory: false,
              lowRamDevice: false,
              totalBytes: 6 * 1024 * 1024 * 1024,
            );
          },
        ),
      );
      final files = await Future.wait([
        for (var i = 0; i < 5; i++) upload('photo-$i'),
      ]);
      expect(server.batches.map((b) => b.length), [10]);
      expect(memoryReads, 1);
      expect(files.map((f) => f.threadId).toSet(), hasLength(1));
      expect(
        files.map((f) => f.chunkRefs!.single.messageId).toSet(),
        hasLength(1),
      );
      expect(
        files
            .expand(
              (f) => [
                f.chunkRefs!.single.attachmentId,
                f.thumbnailRef!.attachmentId,
              ],
            )
            .toSet(),
        hasLength(10),
      );
      final catalog = server.documents
          .where((d) => d['entryType'] == 'storageThread')
          .last;
      expect(catalog['members'], hasLength(5));
      expect(
        (catalog['members'] as List).every(
          (m) => (m['pendingVersions'] as List).isEmpty,
        ),
        isTrue,
      );
      for (final file in files) {
        expect(file.storage!.isShared, isTrue);
        expect(file.versionId, matches(RegExp(r'^[0-9a-f]{32}$')));
        final downloaded = await storage.downloadFile(
          file: file,
          targetDirectory: Directory('${directory.path}/downloads'),
        );
        expect(
          await File(downloaded).readAsBytes(),
          await File('${directory.path}/${file.name}').readAsBytes(),
        );
        final preview = '${directory.path}/preview-${file.id}';
        await storage.downloadPreview(file: file, targetPath: preview);
        expect(
          await File(preview).readAsBytes(),
          await File('${directory.path}/photo-0-thumb.jpg').readAsBytes(),
        );
        final json = const MetadataService()
            .fileMetadataFromFile(file)
            .toJson();
        expect(
          (json['preview'] as Map).containsKey('thumbnailMessageId'),
          isFalse,
        );
      }
      expect(
        server.documents.where((d) => d['entryType'] == 'storageBatchPlan'),
        hasLength(1),
      );
      expect(
        server.documents.where((d) => d['entryType'] == 'storageBatchReceipt'),
        hasLength(1),
      );
      expect(
        server.messages['30']!.values.every(
          (m) =>
              (jsonDecode(m['content']) as Map)['entryType'] == 'folderIndex',
        ),
        isTrue,
      );
    },
  );

  test(
    'a dedicated checkpoint cannot append to a foreign shared pool',
    () async {
      final foreign = await upload('foreign-pool');
      final other = server.storage(
        MemorySharedStore('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
      );
      final file = await source('wrong-layout.jpg', 8);
      final state = await manager.createUpload(
        transferId: 'wrong-layout',
        file: file,
        targetFolderId: 'root',
      );
      await manager.save(
        state.copyWith(
          payloadLayoutVersion: 2,
          sharedAllocationPending: false,
          storage: const StorageLayout.dedicated(),
          threadId: foreign.threadId,
        ),
      );
      final batches = server.batches.length;
      await expectLater(
        other.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder('wrong-layout'),
        ),
        throwsStateError,
      );
      expect(server.batches, hasLength(batches));
    },
  );

  test(
    'favoriting a stale snapshot preserves the latest remote version and history',
    () async {
      final old = await upload('stale');
      final file = await source('stale.jpg', 99);
      await manager.createUpload(
        transferId: 'new-content',
        file: file,
        targetFolderId: 'root',
        replacing: old,
      );
      final next = await storage.uploadFile(
        file: file,
        logicalPath: '/',
        parentFolderId: 'root',
        transferRecorder: manager.uploadRecorder('new-content'),
        publishMetadata: false,
      );
      final current = await storage.replaceRegistryEntry(
        old,
        next.copyWith(
          uploadedAt: old.uploadedAt,
          previousVersions: [old.archivedSnapshot(DateTime.now())],
        ),
      );
      final favorite = await storage.replaceRegistryEntry(
        old,
        old.copyWith(favorite: true),
      );
      expect(favorite.favorite, isTrue);
      expect(favorite.versionId, current.versionId);
      expect(favorite.encryption, current.encryption);
      expect(favorite.chunkRefs, current.chunkRefs);
      expect(favorite.previousVersions.single.versionId, old.versionId);
      final path = await storage.downloadFile(
        file: favorite,
        targetDirectory: Directory('${directory.path}/latest'),
      );
      expect(await File(path).readAsBytes(), await file.readAsBytes());
    },
  );

  test(
    'selective delete preserves the other files and never deletes a pool',
    () async {
      final files = await Future.wait([upload('a'), upload('b')]);
      final thread = files.first.threadId,
          message = files.first.chunkRefs!.single.messageId;
      final survivor = files.last;
      await storage.deleteEntry(files.first);
      expect(server.channels.containsKey(thread), isTrue);
      final remaining =
          server.messages[thread]![message]!['attachments'] as List;
      expect(remaining.map((a) => a['id']).toSet(), {
        survivor.chunkRefs!.single.attachmentId,
        survivor.thumbnailRef!.attachmentId,
      });
      final path = await storage.downloadFile(
        file: survivor,
        targetDirectory: Directory('${directory.path}/out'),
      );
      expect(
        await File(path).readAsBytes(),
        await File('${directory.path}/b.jpg').readAsBytes(),
      );
      expect(
        server.documents.any((d) => d['entryType'] == 'storageCleanupApplied'),
        isTrue,
      );
    },
  );

  test(
    'lost HTTP response recovers the exact accepted batch without retransmission',
    () async {
      server.unknownAck = true;
      await expectLater(upload('lost'), throwsException);
      expect(server.batches, hasLength(1));
      local.data.removeWhere(
        (key, _) => key.contains('/batch_'),
      ); // Remote plans remain authoritative.
      storage = server.storage(local);
      final restored = await upload('lost');
      expect(server.batches, hasLength(1));
      expect(restored.chunkRefs, hasLength(1));
      expect(
        server.documents.where((d) => d['entryType'] == 'storageBatchReceipt'),
        hasLength(1),
      );
    },
  );

  for (final missingMember in [false, true]) {
    test(
      'resumes accepted bytes after the ${missingMember ? 'member' : 'version reservation'} disappears',
      () async {
        server.unknownAck = true;
        await expectLater(upload('restore-reservation'), throwsException);
        final before = manager.stateFor('restore-reservation')!;
        final catalog =
            jsonDecode(
                  jsonEncode(
                    server.documents.lastWhere(
                      (d) => d['entryType'] == 'storageThread',
                    ),
                  ),
                )
                as Map<String, dynamic>;
        if (missingMember) {
          catalog['members'] = <dynamic>[];
        } else {
          for (final member in catalog['members'] as List) {
            member['pendingVersions'] = <String>[];
          }
        }
        catalog['revision'] = (catalog['revision'] as int) + 1;
        server.add('101', catalog);
        storage = server.storage(local);
        final restored = await upload('restore-reservation');
        expect(restored.id, before.fileId);
        expect(restored.versionId, before.versionId);
        expect(restored.threadId, before.threadId);
        expect(server.batches, hasLength(1));
        expect(
          (await storage.loadFolderEntries(folderId: 'root')).single.id,
          restored.id,
        );
        final downloaded = await storage.downloadFile(
          file: restored,
          targetDirectory: Directory('${directory.path}/restored'),
        );
        expect(
          await File(downloaded).readAsBytes(),
          await File('${directory.path}/restore-reservation.jpg').readAsBytes(),
        );
      },
    );
  }

  test(
    'does not restore a reservation when a confirmed attachment is missing',
    () async {
      server.beforeMetadata = (data) {
        if (data['entryType'] == 'file') {
          final request = RequestOptions(path: 'fixture-metadata');
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: request, statusCode: 400),
          );
        }
      };
      await expectLater(upload('missing-confirmed'), throwsException);
      server.beforeMetadata = null;
      final state = manager.stateFor('missing-confirmed')!;
      expect(state.uploadedChunks, isNotEmpty);
      final catalog =
          jsonDecode(
                jsonEncode(
                  server.documents.lastWhere(
                    (d) => d['entryType'] == 'storageThread',
                  ),
                ),
              )
              as Map<String, dynamic>;
      for (final member in catalog['members'] as List) {
        member['pendingVersions'] = <String>[];
      }
      catalog['revision'] = (catalog['revision'] as int) + 1;
      server.add('101', catalog);
      final chunk = state.uploadedChunks.first;
      (server.messages[state.threadId]![chunk.messageId]!['attachments']
              as List)
          .removeWhere((a) => a['id'] == chunk.attachmentId);
      storage = server.storage(local);
      final batches = server.batches.length;
      await expectLater(upload('missing-confirmed'), throwsException);
      expect(server.batches.length, batches);
      expect(await storage.loadFolderEntries(folderId: 'root'), isEmpty);
    },
  );

  test(
    'foreign pools can be read and logical deletion defers physical cleanup',
    () async {
      final file = await upload('foreign');
      final other = server.storage(
        MemorySharedStore('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
      );
      final path = await other.downloadFile(
        file: file,
        targetDirectory: Directory('${directory.path}/other'),
      );
      expect(await File(path).length(), 256);
      await other.deleteEntry(file);
      expect(
        server.messages[file.threadId]![file
            .chunkRefs!
            .single
            .messageId]!['attachments'],
        hasLength(2),
      );
      expect(
        server.documents.where(
          (d) => d['entryType'] == 'storageCleanupApplied',
        ),
        isEmpty,
      );
      await storage.recoverSharedStorage(await manager.loadAll());
      expect(
        server.documents.where(
          (d) => d['entryType'] == 'storageCleanupApplied',
        ),
        hasLength(1),
      );
    },
  );

  test(
    'shared original and independent 480p refs stream and decrypt without downloading the original',
    () async {
      seedReadIndexHeaders();
      final file = await source('video.mp4', 1),
          preview = await source('480p.mp4', 2);
      await manager.createUpload(
        transferId: 'video',
        file: file,
        targetFolderId: 'root',
      );
      final uploaded = await storage.uploadFile(
        file: file,
        logicalPath: '/',
        parentFolderId: 'root',
        videoPreviewFile: preview,
        transferRecorder: manager.uploadRecorder('video'),
      );
      final coldReader = server.storage(MemorySharedStore());
      server.calls.clear();
      final stream = await coldReader.openVideoStream(
        file: uploaded,
        lowQuality: true,
      );
      expect(
        stream.chunks.single.attachmentId,
        uploaded.videoPreviewChunkRefs!.single.attachmentId,
      );
      expect(stream.length, 256);
      stream.clearKey();
      expect(server.documents.last['state'], 'live');
      await stream.close();
      expect(server.documents.last['state'], 'released');
      final target = '${directory.path}/480p-output';
      await coldReader.downloadVideoPreview(file: uploaded, targetPath: target);
      expect(await File(target).readAsBytes(), await preview.readAsBytes());
      final original = await coldReader.downloadFile(
        file: uploaded,
        targetDirectory: Directory('${directory.path}/cold-download'),
      );
      expect(await File(original).readAsBytes(), await file.readAsBytes());
      expect(
        server.calls.where((call) => call == ('GET', '/channels/101/messages')),
        isEmpty,
      );
      final cipher =
          server.bytes[uploaded.videoPreviewChunkRefs!.single.attachmentId]!;
      expect(EncryptionService().inspectEnvelope(cipher).chunkIndex, 1);
    },
  );
  test(
    'a full pool retains versions of an existing file but assigns file 257 elsewhere',
    () async {
      final first = await upload('first');
      final journal = server.messages['101']!;
      Map<String, dynamic>? catalog;
      Map<String, dynamic>? catalogEnvelope;
      for (final m in journal.values) {
        final d = await server.decode(m);
        if (d?['entryType'] == 'storageThread') {
          catalog = d;
          catalogEnvelope = m;
        }
      }
      final members = catalog!['members'] as List;
      for (var i = 1; i < 256; i++) {
        members.add({'fileId': 'existing-$i', 'pendingVersions': <String>[]});
      }
      catalogEnvelope!['content'] = await server.codec.encode(
        jsonEncode(catalog),
      );
      final replacement = await source('first.jpg', 99);
      await manager.createUpload(
        transferId: 'version',
        file: replacement,
        targetFolderId: 'root',
        replacing: first,
      );
      final next = await storage.uploadFile(
        file: replacement,
        logicalPath: '/',
        parentFolderId: 'root',
        transferRecorder: manager.uploadRecorder('version'),
        publishMetadata: false,
      );
      expect(next.threadId, first.threadId);
      final saved = await storage.replaceRegistryEntry(
        first,
        next.copyWith(
          uploadedAt: first.uploadedAt,
          previousVersions: [first.archivedSnapshot(DateTime.now())],
        ),
      );
      expect(saved.previousVersions.single.chunkRefs, first.chunkRefs);
      final another = await upload('new-member');
      expect(another.threadId, isNot(first.threadId));
      expect(
        server.channels.values.where(
          (c) => (c['name'] as String).startsWith('storage-'),
        ),
        hasLength(2),
      );
    },
  );

  test(
    'an unknown creation ACK is found by authenticated control instead of creating another pool',
    () async {
      server.unknownCreation = true;
      await expectLater(upload('create'), throwsException);
      expect(
        server.channels.values.where(
          (c) => (c['name'] as String).startsWith('storage-'),
        ),
        hasLength(1),
      );
      storage = server.storage(local);
      final file = await upload('create');
      expect(file.chunkRefs, hasLength(1));
      expect(
        server.channels.values.where(
          (c) => (c['name'] as String).startsWith('storage-'),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'incomplete ACK never publishes metadata or marks an entire batch confirmed',
    () async {
      server.badAck = true;
      await expectLater(upload('invalid'), throwsException);
      expect(manager.stateFor('invalid')!.uploadedChunks, isEmpty);
      expect(server.documents.where((d) => d['entryType'] == 'file'), isEmpty);
      expect(
        server.documents.where((d) => d['entryType'] == 'storageBatchReceipt'),
        isEmpty,
      );
    },
  );

  for (final mode in ['minimum', 'standard']) {
    test('$mode bounds mixed batches by the mobile memory profile', () async {
      storage = server.storage(local, mode: mode);
      await Future.wait([for (var i = 0; i < 3; i++) upload('profile-$i')]);
      expect(server.batches.expand((b) => b), hasLength(6));
      expect(
        server.batches.every((b) => b.length <= (mode == 'minimum' ? 2 : 4)),
        isTrue,
      );
    });
  }

  test(
    'specific multipart capacity errors reduce batches while generic malformed ACKs do not retry',
    () async {
      server.capacity = 2;
      final files = await Future.wait([
        for (var i = 0; i < 5; i++) upload('reduced-$i'),
      ]);
      expect(files, hasLength(5));
      expect(server.batches.every((b) => b.length <= 2), isTrue);
      expect(server.batches.expand((b) => b).toSet(), hasLength(10));
    },
  );

  test(
    'metadata mutations, move, trash and restore retain shared attachments and history',
    () async {
      final file = await upload('preserved');
      final count = server.batches.length;
      final renamed = await storage.replaceRegistryEntry(
        file,
        file.copyWith(name: 'renamed.jpg', favorite: true),
      );
      expect(renamed.chunkRefs, file.chunkRefs);
      expect(renamed.thumbnailRef, file.thumbnailRef);
      final trash = await storage.relocateTrashEntry(
        renamed,
        destinationFolderId: 'trash',
        destinationPath: '/Lixeira',
        restore: false,
      );
      expect(trash.storage, file.storage);
      expect(trash.chunkRefs, file.chunkRefs);
      final restored = await storage.relocateTrashEntry(
        trash,
        destinationFolderId: 'root',
        destinationPath: '/',
        restore: true,
      );
      expect(restored.favorite, isTrue);
      expect(restored.thumbnailRef, file.thumbnailRef);
      expect(server.batches, hasLength(count));
      expect(
        server.documents.where((d) => d['entryType'] == 'storageCleanup'),
        isEmpty,
      );
    },
  );

  test(
    'read lease survives key clearing and blocks GC until the stream closes',
    () async {
      final file = (await upload('playing')).copyWith(mimeType: 'video/mp4');
      final stream = await storage.openVideoStream(
        file: file,
        lowQuality: false,
      );
      stream.clearKey();
      await storage.deleteEntry(file);
      expect(storage.pendingStorageCleanupFileIds, contains(file.id));
      expect(
        server.messages[file.threadId]!.containsKey(
          file.chunkRefs!.single.messageId,
        ),
        isTrue,
      );
      await stream.close();
      await storage.recoverSharedStorage(await manager.loadAll());
      expect(
        server.messages[file.threadId]!.containsKey(
          file.chunkRefs!.single.messageId,
        ),
        isFalse,
      );
      expect(server.channels.containsKey(file.threadId), isTrue);
    },
  );

  test(
    'unreadable metadata or failed selective PATCH keeps cleanup pending and other bytes intact',
    () async {
      final files = await Future.wait([upload('keep-a'), upload('keep-b')]);
      final survivor = files.last, removing = files.first;
      server.preserveFailure = true;
      await storage.deleteEntry(removing);
      expect(storage.pendingStorageCleanupFileIds, contains(removing.id));
      expect(
        server.messages[removing.threadId]![removing
            .chunkRefs!
            .single
            .messageId]!['attachments'],
        hasLength(4),
      );
      server.preserveFailure = false;
      server.getFailure = 403;
      server.getFailureChannel = '100';
      await expectLater(
        storage.recoverSharedStorage(await manager.loadAll()),
        throwsException,
      );
      expect(
        server.messages[removing.threadId]![removing
            .chunkRefs!
            .single
            .messageId]!['attachments'],
        hasLength(4),
      );
      server.getFailure = null;
      await storage.recoverSharedStorage(await manager.loadAll());
      expect(
        server.messages[survivor.threadId]![survivor
            .chunkRefs!
            .single
            .messageId]!['attachments'],
        hasLength(2),
      );
    },
  );

  test(
    'cancelling every participant preserves each interruption reason and shared checkpoint',
    () async {
      storage = server.storage(local, mode: 'minimum');
      final started = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.data is FormData) {
              if (!started.isCompleted) started.complete();
              handler.reject(await request.cancelToken!.whenCancel);
              return;
            }
            handler.next(request);
          },
        ),
      );
      final tokens = [CancelToken(), CancelToken()];
      final reasons = [const _InterruptedUpload(), 'user cancellation'];
      final attempts = <Future<void>>[];
      for (var index = 0; index < tokens.length; index++) {
        final file = await source('interrupted-$index.jpg', index);
        final id = 'interrupted-$index';
        await manager.createUpload(
          transferId: id,
          file: file,
          targetFolderId: 'root',
        );
        final attempt = storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder(id),
          cancelToken: tokens[index],
        );
        attempts.add(
          expectLater(
            attempt,
            throwsA(
              isA<DioException>()
                  .having((e) => e.type, 'type', DioExceptionType.cancel)
                  .having((e) => e.error, 'reason', same(reasons[index])),
            ),
          ),
        );
      }
      await started.future.timeout(const Duration(seconds: 10));
      for (var index = 0; index < tokens.length; index++) {
        tokens[index].cancel(reasons[index]);
      }
      await Future.wait(attempts);
      for (var index = 0; index < tokens.length; index++) {
        final checkpoint = manager.stateFor('interrupted-$index')!;
        expect(checkpoint.payloadLayoutVersion, 3);
        expect(checkpoint.sharedAllocationPending, isFalse);
        expect(checkpoint.storage!.isShared, isTrue);
        expect(checkpoint.encryption!.isLegacy, isFalse);
        expect(checkpoint.isTerminal, isFalse);
        expect(checkpoint.metadataMessageId, isNull);
      }
      expect(server.batches, isEmpty);
    },
  );

  test(
    'an unavailable Android memory sample uses a two-attachment cap',
    () async {
      var memoryReads = 0;
      storage = server.storage(
        local,
        uploadMemory: UploadMemorySampler(
          isAndroid: true,
          elapsed: () => Duration.zero,
          readMemory: () async {
            memoryReads++;
            return null;
          },
        ),
      );
      await Future.wait([upload('fallback-a'), upload('fallback-b')]);
      expect(server.batches.expand((batch) => batch), hasLength(4));
      expect(
        server.batches.map((batch) => batch.length),
        everyElement(lessThanOrEqualTo(2)),
      );
      expect(memoryReads, 1);
    },
  );

  test(
    'independent transfers of the same source retain distinct authenticated references',
    () async {
      final file = await source('same.bin', 9);
      final files = await Future.wait([
        upload('copy-a', thumbnail: false, selectedFile: file),
        upload('copy-b', thumbnail: false, selectedFile: file),
      ]);
      expect(files.map((entry) => entry.id).toSet(), hasLength(2));
      expect(files.map((entry) => entry.versionId).toSet(), hasLength(2));
      expect(
        files.map((entry) => entry.chunkRefs!.single.attachmentId).toSet(),
        hasLength(2),
      );
      for (final entry in files) {
        final path = await storage.downloadFile(
          file: entry,
          targetDirectory: Directory('${directory.path}/${entry.id}'),
        );
        expect(await File(path).readAsBytes(), await file.readAsBytes());
      }
    },
  );

  test(
    'a deletion fence added after reservation blocks the batch plan and payload',
    () async {
      server.beforeMetadata = (record) {
        if (record['entryType'] == 'storageReference' &&
            (record['scope'] as String).startsWith('upload:') &&
            record['state'] == 'live') {
          final id = record['fileId'];
          server.add('101', {
            'schemaVersion': 1,
            'entryType': 'storageCleanup',
            'fileId': id,
            'scope': 'file:$id',
            'operationId': 'foreign-fence',
            'payloads': <dynamic>[],
          });
        }
      };
      await expectLater(upload('fenced', thumbnail: false), throwsStateError);
      expect(server.batches, isEmpty);
      expect(
        server.documents.where((d) => d['entryType'] == 'storageBatchPlan'),
        isEmpty,
      );
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );

  test(
    'the live page detects a reservation removed from the same catalog message',
    () async {
      await upload('old-member', thumbnail: false);
      String? catalogId;
      for (final row in server.messages['101']!.entries) {
        if ((await server.decode(row.value))?['entryType'] == 'storageThread') {
          catalogId = row.key;
        }
      }
      expect(catalogId, isNotNull);
      server.beforeMetadata = (record) {
        if (record['entryType'] == 'storageReference' &&
            (record['scope'] as String).startsWith('upload:') &&
            record['state'] == 'live') {
          final catalog =
              jsonDecode(
                    jsonEncode(
                      server.documents.lastWhere(
                        (d) => d['entryType'] == 'storageThread',
                      ),
                    ),
                  )
                  as Map<String, dynamic>;
          (catalog['members'] as List).removeWhere(
            (member) => member['fileId'] == record['fileId'],
          );
          catalog['revision'] = (catalog['revision'] as int) + 1;
          server.messages['101']![catalogId]!['content'] = jsonEncode(catalog);
        }
      };
      await expectLater(
        upload('removed-member', thumbnail: false),
        throwsStateError,
      );
      expect(server.batches, hasLength(1));
    },
  );

  test(
    'plan and receipt write failures recover in order after restart',
    () async {
      for (final phase in ['storageBatchPlan', 'storageBatchReceipt']) {
        final before = server.batches.length;
        server.beforeMetadata = (record) {
          if (record['entryType'] == phase) {
            final request = RequestOptions();
            throw DioException.badResponse(
              statusCode: 403,
              requestOptions: request,
              response: Response(requestOptions: request, statusCode: 403),
            );
          }
        };
        await expectLater(upload(phase, thumbnail: false), throwsException);
        final checkpoint = manager.stateFor(phase)!;
        expect(checkpoint.uploadedChunks, isEmpty);
        expect(checkpoint.metadataMessageId, isNull);
        expect(
          server.batches,
          hasLength(before + (phase == 'storageBatchReceipt' ? 1 : 0)),
        );
        server.beforeMetadata = null;
        manager = TransferManager(TransferStateRepository());
        await manager.loadAll();
        storage = server.storage(local);
        final saved = await upload(phase, thumbnail: false);
        expect(saved.chunkRefs, hasLength(1));
        expect(server.batches, hasLength(before + 1));
      }
    },
  );

  test(
    'a lost publication response reuses the saved version after restart',
    () async {
      server.unknownMetadataAck = true;
      await expectLater(
        upload('lost-publication', thumbnail: false),
        throwsException,
      );
      final checkpoint = manager.stateFor('lost-publication')!;
      expect(checkpoint.metadataMessageId, isNull);
      expect(checkpoint.uploadedChunks, hasLength(1));
      expect(server.messages['100'], hasLength(1));
      expect(server.batches, hasLength(1));
      manager = TransferManager(TransferStateRepository());
      await manager.loadAll();
      storage = server.storage(local);
      final recovered = await upload('lost-publication', thumbnail: false);
      expect(recovered.namesMessageId, server.messages['100']!.keys.single);
      expect(recovered.versionId, checkpoint.versionId);
      final again = await upload('lost-publication', thumbnail: false);
      expect(again.namesMessageId, recovered.namesMessageId);
      expect(server.messages['100'], hasLength(1));
      expect(server.batches, hasLength(1));
    },
  );

  test(
    'only a valid snapshot avoids replaying older journal pages after restart',
    () async {
      for (var i = 0; i < 220; i++) {
        server.add('101', {
          'schemaVersion': 2,
          'entryType': 'folderIndexHeader',
        });
      }
      await upload('snapshot-prime', thumbnail: false);
      final (cacheKey, envelope) = await snapshotEnvelope();
      final clear = await server.codec.decode(envelope, requireEncrypted: true);
      final customSnapshot = await MetadataCodec(
        writeKeyMode: () => 'custom',
        masterKeyResolver: (_) async => SecretKey(List.filled(32, 11)),
      ).encode(clear);
      final cursorAhead = jsonDecode(clear) as Map<String, dynamic>;
      (cursorAhead['frontiers'] as Map)['101'] = '999999';
      final ahead = await server.codec.encode(jsonEncode(cursorAhead));
      final partial = jsonDecode(clear) as Map<String, dynamic>;
      (partial['frontiers'] as Map).remove('101');
      final partialEnvelope = await server.codec.encode(jsonEncode(partial));
      final cases = {
        'valid': envelope,
        'missing': null,
        'corrupt': '{broken',
        'plaintext': clear,
        'partial': partialEnvelope,
        'ahead': ahead,
        'token': envelope,
        'key': customSnapshot,
      };
      final olderPages = <String>[];
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.method == 'GET' &&
                request.uri.path == '/channels/101/messages' &&
                request.uri.queryParameters.containsKey('before')) {
              olderPages.add(request.uri.queryParameters['before']!);
            }
            handler.next(request);
          },
        ),
      );
      for (final scenario in cases.entries) {
        final fresh = MemorySharedStore(local.identity);
        if (scenario.value case final cached?) {
          fresh.data[cacheKey] = {'envelope': cached};
        }
        storage = server.storage(
          fresh,
          botToken: scenario.key == 'token' ? 'another-test-token' : null,
          metadataCodec: scenario.key == 'key'
              ? MetadataCodec(
                  masterKeyResolver: (mode) async {
                    if (mode == 'standard') {
                      return StandardMasterKeyProvider.instance.loadMasterKey();
                    }
                    return SecretKey(List.filled(32, 12));
                  },
                )
              : null,
        );
        olderPages.clear();
        final saved = await upload(
          'snapshot-${scenario.key}',
          thumbnail: false,
        );
        expect(saved.chunkRefs, hasLength(1), reason: scenario.key);
        expect(
          olderPages,
          scenario.key == 'valid' ? isEmpty : isNotEmpty,
          reason: scenario.key,
        );
      }
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );

  test(
    'an authenticated snapshot alone cannot authorize remote payload deletion',
    () async {
      final file = await upload('stale-cleanup', thumbnail: false);
      final ref = file.chunkRefs!.single;
      final (cacheKey, envelope) = await snapshotEnvelope();
      final snapshot =
          jsonDecode(
                await server.codec.decode(envelope, requireEncrypted: true),
              )
              as Map<String, dynamic>;
      server.messages['100']!.remove(file.namesMessageId);
      final journal = server.messages['101']!;
      for (final item in journal.entries.toList()) {
        final document = await server.decode(item.value);
        if (document?['entryType'] == 'storageReference' &&
            document?['fileId'] == file.id) {
          journal.remove(item.key);
        }
      }
      String head(String channel) => server.messages[channel]!.keys
          .map(BigInt.parse)
          .reduce((a, b) => a > b ? a : b)
          .toString();
      snapshot['frontiers'] = {'30': head('30'), '101': head('101')};
      snapshot['logicalFrontier'] = head('101');
      snapshot['records'] = [
        {
          'channelId': '101',
          'messageId': head('101'),
          'json': {
            'schemaVersion': 1,
            'entryType': 'storageCleanup',
            'operationId': 'snapshot-only',
            'fileId': file.id,
            'scope': 'upload:abandoned',
            'payloads': [
              {
                'fileId': file.id,
                'versionId': file.versionId,
                'threadId': file.threadId,
                'storage': file.storage!.toJson(),
                'attachments': [ref.toJson()],
              },
            ],
          },
        },
      ];
      final fresh = MemorySharedStore(local.identity);
      fresh.data[cacheKey] = {
        'envelope': await server.codec.encode(jsonEncode(snapshot)),
      };
      storage = server.storage(fresh);
      server.calls.clear();
      await storage.recoverSharedStorage(const []);
      expect(
        server.calls.where((call) => call == ('GET', '/channels/101/messages')),
        hasLength(3),
      );
      expect(server.messages[file.threadId]![ref.messageId], isNotNull);
      expect(server.bytes[ref.attachmentId], isNotEmpty);
      expect(
        server.calls.where(
          (call) =>
              call.$2 ==
                  '/channels/${file.threadId}/messages/${ref.messageId}' &&
              (call.$1 == 'PATCH' || call.$1 == 'DELETE'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'cancelling one participant in a mixed accepted batch keeps the other checkpoint usable',
    () async {
      final cancelled = CancelToken();
      final file = await source('cancelled.jpg', 1);
      await manager.createUpload(
        transferId: 'cancelled',
        file: file,
        targetFolderId: 'root',
      );
      server.beforeMetadata = (d) {
        if (d['entryType'] == 'storageBatchReceipt') {
          cancelled.cancel('user');
        }
      };
      final failed = storage.uploadFile(
        file: file,
        logicalPath: '/',
        parentFolderId: 'root',
        previewFile: await source('cancel-thumb.jpg', 2),
        transferRecorder: manager.uploadRecorder('cancelled'),
        cancelToken: cancelled,
      );
      final expectation = expectLater(failed, throwsA(isA<DioException>()));
      final survivor = await upload('survivor');
      await expectation;
      await manager.cancel('cancelled');
      await storage.cancelSharedTransfer(manager.stateFor('cancelled')!);
      final path = await storage.downloadFile(
        file: survivor,
        targetDirectory: Directory('${directory.path}/survivor'),
      );
      expect(await File(path).length(), 256);
      expect(
        server.messages[survivor.threadId]![survivor
            .chunkRefs!
            .single
            .messageId]!['attachments'],
        hasLength(2),
      );
    },
  );
}

class _InterruptedUpload implements TransferInterruption {
  const _InterruptedUpload();
}
