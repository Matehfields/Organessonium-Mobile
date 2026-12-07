import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/models/chunk_reference.dart';
import 'package:organessonium/src/models/content_checksums.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/models/transfer_task.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/content_checksum_service.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/local_cache_manager.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';
import 'package:organessonium/src/ui/widgets/transfer_activity_tile.dart';

import 'support/shared_storage_server.dart';

const whole =
    'bef57ec7f53a6d40beb640a780a639c83bc29ac8a9816f1fc6c5c6dcd93c4721';
const abc = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
const def = 'cb8379ac2098aa165029e3938a51da0bcecfc008fd6795f401178647f96c5b34';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late SharedStorageServer server;
  late MemorySharedStore local;
  late TransferStateRepository repository;
  late TransferManager manager;
  const service = ContentChecksumService();
  const metadata = MetadataService();
  final crypto = EncryptionService();
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('checksum-v1-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    server = SharedStorageServer();
    local = MemorySharedStore();
    repository = TransferStateRepository();
    manager = TransferManager(repository);
  });
  tearDown(() async {
    server.dio.close();
    server.cdn.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    await directory.delete(recursive: true);
  });

  Future<File> source(String name, List<int> bytes) =>
      File('${directory.path}/$name').writeAsBytes(bytes);
  ContentChecksums vector() =>
      ContentChecksums(sha256: whole, chunkSizeBytes: 3, chunks: [abc, def]);

  Future<OrganessoniumFile> fixture({
    ContentChecksums? checksums,
    bool legacy = false,
  }) async {
    server.channel('500');
    final encryption = legacy
        ? const EncryptionMetadata.legacy()
        : EncryptionMetadata(
            version: 1,
            mode: EncryptionMode.standard,
            salt: crypto.generateFileSalt(),
          );
    for (var index = 0; index < 2; index++) {
      final plain = utf8.encode(index == 0 ? 'abc' : 'def');
      final bytes = legacy
          ? Uint8List.fromList(plain)
          : await crypto.encryptBytes(
              plain,
              fileId: 'fixture',
              metadata: encryption,
              role: EncryptionPayloadRole.original,
              chunkIndex: index + 1,
              chunkCount: 2,
            );
      server.bytes['${700 + index}'] = bytes;
      server.messages['500']!['${600 + index}'] = {
        'id': '${600 + index}',
        'author': {'bot': true},
        'content': '',
        'attachments': [
          {
            'id': '${700 + index}',
            'filename': 'payload.bin',
            'size': bytes.length,
            'url': 'https://cdn.discordapp.com/${700 + index}',
            'proxy_url': '',
          },
        ],
      };
    }
    final file = OrganessoniumFile(
      id: 'fixture',
      name: 'fixture.bin',
      threadId: '500',
      namesMessageId: '9000',
      path: '/',
      parentFolderId: 'root',
      type: OrganessoniumEntryType.file,
      sizeBytes: 6,
      uploadedAt: DateTime.utc(2026),
      batchId: 'batch',
      versionId: 'v1',
      chunkCount: 2,
      encryption: encryption,
      checksums: checksums,
      chunkRefs: [
        for (var index = 0; index < 2; index++)
          ChunkReference(
            index: index,
            messageId: '${600 + index}',
            attachmentId: '${700 + index}',
          ),
      ],
    );
    server.add('100', metadata.fileMetadataFromFile(file).toJson(), id: '9000');
    return file;
  }

  test(
    'desktop vector, empty input and exact chunk boundaries use conventional SHA-256',
    () async {
      final original = await source('vector', utf8.encode('abcdef'));
      expect((await service.compute(original, 3)).toJson(), vector().toJson());
      for (final bytes in [
        <int>[],
        [1],
        [1, 2, 3],
        [1, 2, 3, 4],
      ]) {
        final file = await source('boundary', bytes);
        final checksums = await service.compute(file, 3);
        expect(checksums.sha256, hash.sha256.convert(bytes).toString());
        expect(
          checksums.chunks.length,
          bytes.isEmpty ? 1 : (bytes.length + 2) ~/ 3,
        );
        checksums.validate(bytes.length);
        if (bytes.isEmpty) expect(checksums.chunks.single, checksums.sha256);
      }
    },
  );

  test(
    'declared malformed manifests never downgrade and version/cache/checkpoint round trips preserve hashes',
    () async {
      final file = await fixture(checksums: vector());
      final json = metadata.fileMetadataFromFile(file).toJson();
      for (final bad in [
        {...vector().toJson(), 'sha256': '$whole\n'},
        null,
        {},
        {...vector().toJson(), 'version': 2},
        {...vector().toJson(), 'algorithm': 'sha256'},
        {...vector().toJson(), 'sha256': whole.toUpperCase()},
        {...vector().toJson(), 'chunkSizeBytes': 0},
        {
          ...vector().toJson(),
          'chunks': [abc],
        },
        {
          ...vector().toJson(),
          'chunks': [abc, 'invalid'],
        },
      ]) {
        expect(
          () => metadata.parseMap({...json, 'checksums': bad}),
          throwsException,
        );
      }
      final roundtrip = OrganessoniumFile.fromMap(file.toMap());
      expect(roundtrip.checksums, vector());
      final oldCache = file.toMap()..remove('checksums_json');
      oldCache['metadata_extensions_json'] = jsonEncode({
        'checksums': vector().toJson(),
      });
      expect(OrganessoniumFile.fromMap(oldCache).checksums, vector());
      final updated = file.copyWith(
        name: 'renamed',
        versionId: 'v2',
        favorite: true,
        previousVersions: [file.archivedSnapshot(DateTime.utc(2026, 10, 17))],
      );
      final restored = metadata
          .parseMap(metadata.fileMetadataFromFile(updated).toJson())
          .toOrganessoniumFile(metadataMessageId: '9000');
      expect(restored.checksums, vector());
      expect(restored.previousVersions.single.checksums, vector());
      final merged = metadata.mergeEntryJson(
        json,
        metadata.fileMetadataFromFile(updated),
      );
      expect(merged['checksums'], vector().toJson());
      final noManifest = metadata
          .parseMap({...json}..remove('checksums'))
          .toOrganessoniumFile(metadataMessageId: '9000');
      expect(noManifest.checksums, isNull);
    },
  );

  test(
    'range preparation rejects changed plaintext before producing ciphertext',
    () async {
      final file = await source('changed', utf8.encode('xyz'));
      final encrypted = File('${directory.path}/cipher.bin');
      await expectLater(
        crypto.encryptFileRange(
          source: file,
          destination: encrypted,
          offset: 0,
          length: 3,
          fileId: 'fixture',
          metadata: EncryptionMetadata(
            version: 1,
            mode: EncryptionMode.standard,
            salt: crypto.generateFileSalt(),
          ),
          role: EncryptionPayloadRole.original,
          chunkIndex: 1,
          chunkCount: 1,
          expectedPlaintextSha256: abc,
        ),
        throwsA(isA<ContentChecksumMismatch>()),
      );
      expect(await encrypted.exists(), isFalse);
    },
  );

  test(
    'shared and dedicated uploads persist manifests before the first payload and reconstruct exact bytes',
    () async {
      for (final layout in [3, 2]) {
        final file = await source('upload-$layout.bin', utf8.encode('abcdef'));
        final id = 'upload-$layout';
        await manager.createUpload(
          transferId: id,
          file: file,
          targetFolderId: 'root',
        );
        if (layout == 2) {
          await repository.save(
            manager
                .stateFor(id)!
                .copyWith(
                  payloadLayoutVersion: 2,
                  sharedAllocationPending: false,
                ),
          );
          manager = TransferManager(repository);
          await manager.loadAll();
        }
        final storage = server.storage(local);
        var checked = false;
        server.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.data is FormData) {
                checked = true;
                expect(manager.stateFor(id)!.checksums!.sha256, whole);
              }
              handler.next(request);
            },
          ),
        );
        final saved = await storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder(id),
        );
        expect(checked, isTrue);
        expect(saved.checksums!.sha256, whole);
        expect(saved.checksums!.chunks.single, whole);
        final checkpoint = (await repository.list()).singleWhere(
          (s) => s.transferId == id,
        );
        expect(checkpoint.checksums, saved.checksums);
        final result = await storage.downloadFile(
          file: saved,
          targetDirectory: Directory('${directory.path}/out-$layout'),
        );
        expect(await File(result).readAsBytes(), utf8.encode('abcdef'));
        server.dio.interceptors.removeAt(0);
      }
    },
  );

  test(
    'old partially confirmed uploads remain without a synthesized manifest on resume',
    () async {
      final file = await source('old.bin', utf8.encode('abcdef'));
      await manager.createUpload(
        transferId: 'old',
        file: file,
        targetFolderId: 'root',
      );
      final storage = server.storage(local);
      server.beforeMetadata = (data) {
        if (data['entryType'] == 'file') throw StateError('stop metadata');
      };
      await expectLater(
        storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder('old'),
        ),
        throwsException,
      );
      final old = manager.stateFor('old')!;
      expect(old.uploadedChunks, isNotEmpty);
      await repository.save(
        PersistentTransferState.fromJson(old.toJson()..remove('checksums')),
      );
      manager = TransferManager(repository);
      await manager.loadAll();
      server.beforeMetadata = null;
      final saved = await storage.uploadFile(
        file: file,
        logicalPath: '/',
        parentFolderId: 'root',
        transferRecorder: manager.uploadRecorder('old'),
      );
      expect(saved.checksums, isNull);
    },
  );

  test(
    'valid GCM with divergent plaintext is rejected without replacing the destination or exposing plaintext',
    () async {
      final file = await fixture(checksums: vector());
      server.bytes['701'] = await crypto.encryptBytes(
        utf8.encode('xyz'),
        fileId: file.id,
        metadata: file.encryption,
        role: EncryptionPayloadRole.original,
        chunkIndex: 2,
        chunkCount: 2,
      );
      final cache = LocalCacheManager();
      final previous = await source('previous', utf8.encode('keep me'));
      final target = File(await cache.filePathFor(file));
      await previous.copy(target.path);
      await expectLater(
        server
            .storage(local)
            .downloadFile(
              file: file,
              targetDirectory: await cache.filesDirectory,
            ),
        throwsA(isA<ContentChecksumMismatch>()),
      );
      expect(await target.readAsString(), 'keep me');
      server.bytes['701'] = await crypto.encryptBytes(
        utf8.encode('def'),
        fileId: file.id,
        metadata: file.encryption,
        role: EncryptionPayloadRole.original,
        chunkIndex: 2,
        chunkCount: 2,
      );
      final cancel = CancelToken();
      await expectLater(
        server
            .storage(local)
            .downloadFile(
              file: file,
              targetDirectory: await cache.filesDirectory,
              cancelToken: cancel,
              onProgress: (value, _) {
                if (value >= .97) cancel.cancel('user');
              },
            ),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(await target.readAsString(), 'keep me');
      final result = await server
          .storage(local)
          .downloadFile(
            file: file,
            targetDirectory: await cache.filesDirectory,
          );
      expect(await File(result).readAsString(), 'abcdef');
    },
  );

  test(
    'whole-file mismatch fails without an unsafe-open path and removes incomplete output',
    () async {
      final file = await fixture(
        checksums: ContentChecksums(
          sha256: '0' * 64,
          chunkSizeBytes: 3,
          chunks: [abc, def],
        ),
      );
      final cache = LocalCacheManager();
      final target = File(await cache.filePathFor(file));
      await target.writeAsString('previous');
      await manager.createDownload(
        transferId: 'whole',
        file: file,
        destinationPath: target.path,
      );
      await expectLater(
        server
            .storage(local)
            .downloadFile(
              file: file,
              targetDirectory: await cache.filesDirectory,
              transferRecorder: manager.downloadRecorder('whole'),
            ),
        throwsA(
          isA<ContentChecksumMismatch>().having((e) => e.part, 'part', isFalse),
        ),
      );
      expect(await target.readAsString(), 'previous');
      expect(
        (await (await cache.filesDirectory).list().toList())
            .whereType<Directory>(),
        isEmpty,
      );
    },
  );

  test(
    'tampered plaintext download checkpoints are truncated and downloaded again',
    () async {
      final file = await fixture(checksums: vector());
      final cache = LocalCacheManager();
      final root = await cache.filesDirectory;
      await manager.createDownload(
        transferId: 'resume',
        file: file,
        destinationPath: await cache.filePathFor(file),
      );
      final recorder = manager.downloadRecorder('resume');
      final payloadRecorder = recorder as PayloadDownloadTransferRecorder;
      final staging = await Directory(
        '${root.path}/organessonium_decrypt_saved',
      ).create();
      await payloadRecorder.assemblyPrepared(staging.path);
      await File('${staging.path}/reconstructed.part').writeAsString('xyz');
      await payloadRecorder.payloadChunkDownloaded(
        TransferChunkState(
          index: 0,
          messageId: '600',
          attachmentId: '700',
          sizeBytes: 73,
          logicalSizeBytes: 3,
          checksum: abc,
          downloaded: true,
        ),
      );
      final output = await server
          .storage(local)
          .downloadFile(
            file: file,
            targetDirectory: root,
            transferRecorder: recorder,
          );
      expect(await File(output).readAsString(), 'abcdef');
      expect(await staging.exists(), isFalse);
    },
  );

  test(
    'plaintext legacy checksum files and old encrypted files still download',
    () async {
      for (final legacy in [true, false]) {
        final file = await fixture(
          checksums: legacy ? vector() : null,
          legacy: legacy,
        );
        final output = await server
            .storage(local)
            .downloadFile(
              file: file,
              targetDirectory: Directory('${directory.path}/legacy-$legacy'),
            );
        expect(await File(output).readAsString(), 'abcdef');
      }
    },
  );

  test(
    'empty encrypted files retain their one empty chunk and validate on download',
    () async {
      final file = await source('empty.bin', []);
      final storage = server.storage(local);
      await manager.createUpload(
        transferId: 'empty',
        file: file,
        targetFolderId: 'root',
      );
      final uploaded = await storage.uploadFile(
        file: file,
        logicalPath: '/',
        parentFolderId: 'root',
        transferRecorder: manager.uploadRecorder('empty'),
      );
      expect(uploaded.checksums!.chunks, [hash.sha256.convert([]).toString()]);
      final output = await storage.downloadFile(
        file: uploaded,
        targetDirectory: Directory('${directory.path}/empty'),
      );
      expect(await File(output).length(), 0);
    },
  );

  testWidgets(
    'checksum failures appear on the existing transfer card without offering unsafe open',
    (tester) async {
      Object? failure;
      await tester.runAsync(() async {
        final file = await fixture(
          checksums: ContentChecksums(
            sha256: '0' * 64,
            chunkSizeBytes: 3,
            chunks: [abc, def],
          ),
        );
        try {
          await server
              .storage(local)
              .downloadFile(
                file: file,
                targetDirectory: Directory('${directory.path}/ui'),
              );
        } catch (error) {
          failure = error;
        }
      });
      expect(failure, isA<ContentChecksumMismatch>());
      final state = AppState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 260,
                height: 420,
                child: TransferActivityTile(
                  task: TransferTask(
                    id: 'checksum',
                    title: 'fixture.bin',
                    direction: TransferDirection.download,
                    status: TransferStatus.error,
                    progress: .97,
                    message: failure.toString(),
                    createdAt: DateTime.utc(2026),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text(failure.toString()), findsOneWidget);
      expect(find.text('Abrir mesmo assim'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'original video passes exact per-chunk hashes to the native bridge without claiming a whole-file check',
    () async {
      final file = (await fixture(
        checksums: vector(),
      )).copyWith(mimeType: 'video/mp4');
      final stream = await server
          .storage(local)
          .openVideoStream(file: file, lowQuality: false);
      try {
        final chunks = stream.toPlatform(0)['chunks'] as List;
        expect(chunks.map((c) => (c as Map)['sha256']), [abc, def]);
        expect(stream.toPlatform(0).containsKey('sha256'), isFalse);
      } finally {
        await stream.close();
      }
    },
  );
}
