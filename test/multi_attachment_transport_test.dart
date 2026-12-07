import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:organessonium/src/config/discord_limits.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/chunk_reference.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/folder_index.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/repositories/file_repository.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/discord_rate_limiter.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';
import 'package:organessonium/src/services/local_cache_manager.dart';
import 'package:organessonium/src/services/upload_service.dart';
import 'package:organessonium/src/services/metadata_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late TransferManager manager;
  late _Discord discord;
  late DiscordRestStorageService storage;
  final codec = MetadataCodec();
  final crypto = EncryptionService();
  late EncryptionMetadata encryption;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('multi-attachment-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    manager = _LegacyTransferManager(TransferStateRepository());
    encryption = EncryptionMetadata(
      version: 1,
      mode: EncryptionMode.standard,
      salt: crypto.generateFileSalt(),
    );
    discord = _Discord();
    final dio = Dio(BaseOptions(baseUrl: 'https://discord.test/'));
    dio.interceptors.add(InterceptorsWrapper(onRequest: discord.request));
    storage = DiscordRestStorageService(
      AppSettings(
        botToken: directory.path,
        appsForumId: 'forum',
        namesChannelId: 'names',
        language: 'en',
      ),
      dio: dio,
      cdnDio: discord.cdn,
      metadataCodec: codec,
      encryptionService: crypto,
    );
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    discord.cdn.close();
    await directory.delete(recursive: true);
  });

  Future<File> resumedSource(
    int count, {
    int layout = 2,
    bool starter = true,
  }) async {
    const size = 256;
    final source = await File(
      '${directory.path}/source.bin',
    ).writeAsBytes(List.generate(count * size, (i) => (i * 7) % 251));
    final original = await source.readAsBytes();
    final first = await crypto.encryptBytes(
      original.sublist(0, size),
      fileId: 'file',
      metadata: encryption,
      role: EncryptionPayloadRole.original,
      chunkIndex: 1,
      chunkCount: count,
    );
    discord.messages['starter'] = _message('starter', [
      _attachment('first', 'chunk-1.bin', first.length),
    ]);
    discord.payloads['first'] = first;
    final now = DateTime.now().toUtc();
    await manager.save(
      PersistentTransferState(
        transferId: 'transfer',
        transferType: PersistentTransferType.upload,
        status: PersistentTransferStatus.recovering,
        createdAt: now,
        updatedAt: now,
        sourcePath: source.path,
        fileName: 'source.bin',
        fileId: 'file',
        payloadLayoutVersion: layout,
        encryption: encryption,
        sizeBytes: original.length,
        checksum: sha256.convert(original).toString(),
        threadId: starter ? 'thread' : '',
        batchId: 'batch',
        totalChunks: count,
        chunkSizeBytes: size,
        uploadedChunks: starter
            ? [
                TransferChunkState(
                  index: 0,
                  messageId: 'starter',
                  attachmentId: layout == 2 ? 'first' : '',
                  sizeBytes: first.length,
                  logicalSizeBytes: size,
                ),
              ]
            : const [],
      ),
    );
    return source;
  }

  Future<dynamic> upload(File source, {File? preview}) => storage.uploadFile(
    file: source,
    logicalPath: '/',
    parentFolderId: 'root',
    videoPreviewFile: preview,
    transferRecorder: manager.uploadRecorder('transfer'),
    publishMetadata: false,
  );

  test(
    'native 480p generation advances total upload progress only after preparation',
    () async {
      const previewChannel = MethodChannel('organessonium/media_preview');
      const methodCodec = StandardMethodCodec();
      final events = <(double, String)>[];
      final files = _RecordingFiles();
      String? target;
      Future<void> nativeProgress(int percent) async {
        final done = Completer<void>();
        ui.channelBuffers.push(
          previewChannel.name,
          methodCodec.encodeMethodCall(
            MethodCall('videoPreviewProgress', {
              'targetPath': target,
              'progress': percent,
            }),
          ),
          (_) => done.complete(),
        );
        await done.future;
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(previewChannel, (call) async {
            final arguments = Map<String, Object?>.from(call.arguments as Map);
            final path = arguments['targetPath'] as String;
            await File(path).writeAsBytes(List.generate(96, (i) => i));
            if (call.method == 'videoPreview480p') {
              expect(discord.batchSizes, isEmpty);
              expect(events.map((event) => event.$1), everyElement(0));
              target = path;
              for (final percent in [10, 40, 80, 100]) {
                await nativeProgress(percent);
              }
            }
            return path;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(previewChannel, null),
      );
      final source = await File(
        '${directory.path}/video.mp4',
      ).writeAsBytes(List.generate(768, (i) => i % 251));
      final uploads = UploadService(storage, files, LocalCacheManager());
      await manager.createUpload(
        transferId: 'transfer',
        file: source,
        targetFolderId: 'root',
      );
      final uploaded = await uploads.upload(
        file: source,
        logicalPath: '/',
        parentFolderId: 'root',
        transferRecorder: manager.uploadRecorder('transfer'),
        onProgress: (value, stage) => events.add((value, stage)),
      );

      final preparation = events.where((e) => e.$2 == 'Preparing file');
      expect(preparation, isNotEmpty);
      expect(preparation.map((e) => e.$1), everyElement(0));
      final generation = events
          .where((e) => e.$2 == 'Generating 480p video preview')
          .map((e) => e.$1)
          .toSet()
          .toList();
      expect(generation.length, greaterThanOrEqualTo(5));
      expect(generation.last, greaterThan(0));
      expect(generation.last, lessThan(1));
      for (var i = 1; i < events.length; i++) {
        expect(events[i].$1, greaterThanOrEqualTo(events[i - 1].$1));
      }
      expect(events.last.$1, 1);
      expect(uploaded.videoPreviewChunkRefs, hasLength(1));
      expect(files.saved?.id, uploaded.id);
      expect(await File(target!).exists(), isFalse);
      final count = events.length;
      await nativeProgress(50);
      expect(events, hasLength(count));
    },
  );

  test(
    'ordinary uploads keep preparation at zero without a preview phase',
    () async {
      final source = await File(
        '${directory.path}/source.bin',
      ).writeAsBytes([1, 2, 3]);
      final events = <(double, String)>[];
      await manager.createUpload(
        transferId: 'transfer',
        file: source,
        targetFolderId: 'root',
      );
      await storage.uploadFile(
        file: source,
        logicalPath: '/',
        parentFolderId: 'root',
        onProgress: (value, stage) => events.add((value, stage)),
        transferRecorder: manager.uploadRecorder('transfer'),
      );
      expect(
        events.where((e) => e.$2 == 'Preparing file').map((e) => e.$1),
        everyElement(0),
      );
      expect(events.firstWhere((e) => e.$1 > 0).$2, 'Encrypting part 1/1');
      expect(events.last.$1, 1);
    },
  );

  test(
    'replacements keep three authenticated versions in one post and preserve the current version on failure',
    () async {
      OrganessoniumFile? current;
      final originals = <String, List<int>>{};
      final source = File('${directory.path}/document.bin');
      const metadata = MetadataService();
      for (var i = 1; i <= 3; i++) {
        final bytes = List<int>.generate(32 * i, (n) => (n + i) % 251);
        await source.writeAsBytes(bytes);
        final transferId = 'version-$i';
        await manager.createUpload(
          transferId: transferId,
          file: source,
          targetFolderId: 'root',
          replacing: current,
        );
        final next = await storage.uploadFile(
          file: source,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder(transferId),
          publishMetadata: current == null,
        );
        if (current == null) {
          current = next;
        } else {
          expect(next.id, current.id);
          expect(next.threadId, current.threadId);
          expect(next.encryption.salt, isNot(current.encryption.salt));
          final replacement = next.copyWith(
            uploadedAt: current.uploadedAt,
            previousVersions: [
              current.archivedSnapshot(next.contentUploadedAt),
              ...current.previousVersions,
            ],
          );
          current = await storage.replaceRegistryEntry(current, replacement);
        }
        originals[current.versionId] = bytes;
      }
      expect(discord.forumCreates, 1);
      expect(current!.previousVersions, hasLength(2));
      expect(current.previousVersions.map((v) => v.id).toSet(), {current.id});
      final remote = await storage.loadEntryDetails(
        namesMessageId: current.namesMessageId,
      );
      expect(remote.versionId, 'version-3');
      expect(remote.previousVersions.map((v) => v.versionId), [
        'version-2',
        'version-1',
      ]);
      final json =
          jsonDecode(
                await codec.decode(
                  discord.messages[current.namesMessageId]!['content']
                      as String,
                ),
              )
              as Map;
      expect((json['versions'] as List).map((v) => v['versionId']), [
        'version-1',
        'version-2',
      ]);
      expect(json.containsKey('previousVersions'), isFalse);
      expect(
        () => FileMetadata.fromJson({
          ...Map<String, dynamic>.from(json),
          'versions': [
            (json['versions'] as List).first,
            (json['versions'] as List).first,
          ],
        }),
        throwsA(isA<MetadataValidationException>()),
      );
      expect(remote.uploadedAt, remote.previousVersions.last.uploadedAt);
      expect(remote.storedSizeBytes, 192);
      final local = OrganessoniumFile.fromMap(remote.toMap());
      expect(local.previousVersions.first.versionId, 'version-2');
      final cache = LocalCacheManager();
      final paths = <String>{};
      for (final version in [remote, ...remote.previousVersions]) {
        final path = await storage.downloadFile(
          file: version,
          targetDirectory: directory,
        );
        expect(await File(path).readAsBytes(), originals[version.versionId]);
        expect(p.basename(path), p.basename(await cache.filePathFor(version)));
        paths.add(path);
      }
      expect(paths, hasLength(3));
      final snapshotState = await manager.createDownload(
        transferId: 'historical',
        file: remote.previousVersions.first,
        destinationPath: await cache.filePathFor(remote.previousVersions.first),
      );
      expect(
        PersistentTransferState.fromJson(
          Map<String, dynamic>.from(snapshotState.toJson()),
        ).downloadMetadata!['versionId'],
        'version-2',
      );
      final preserved = metadata.mergeEntryJson(
        Map<String, dynamic>.from(json),
        metadata.fileMetadataFromFile(
          remote.copyWith(favorite: true, name: 'renamed.bin'),
        ),
      );
      expect((preserved['versions'] as List).length, 2);
      final previewSource = <String, dynamic>{
        ...Map<String, dynamic>.from(json),
        'preview': {'thumbnailMessageId': 'old-thumbnail', 'width': 4096},
      };
      final replacedPreview = metadata.mergeEntryJson(
        previewSource,
        metadata.fileMetadataFromFile(
          remote.copyWith(
            batchId: 'fresh-preview-batch',
            previewMessageId: 'new-thumbnail',
          ),
        ),
      );
      expect(replacedPreview['preview'], {
        'thumbnailMessageId': 'new-thumbnail',
      });
      expect(
        (preserved['versions'] as List).last['payload']['encryption'],
        (json['versions'] as List).last['payload']['encryption'],
      );
      final changed = remote.copyWith(
        versionId: 'another-client',
        batchId: 'different-content',
      );
      discord.messages[current.namesMessageId]!['content'] = await metadata
          .toInlineJson(metadata.fileMetadataFromFile(changed));
      await expectLater(
        storage.replaceRegistryEntry(
          remote,
          remote.copyWith(versionId: 'pending-version'),
        ),
        throwsStateError,
      );
      discord.messages[current.namesMessageId]!['content'] = await metadata
          .toInlineJson(metadata.fileMetadataFromFile(remote));
      discord.rejectMetadata = true;
      await expectLater(
        storage.replaceRegistryEntry(
          remote,
          remote.copyWith(
            versionId: 'failed-version',
            previousVersions: [
              remote.archivedSnapshot(DateTime.now()),
              ...remote.previousVersions,
            ],
          ),
        ),
        throwsA(isA<DiscordRestException>()),
      );
      discord.rejectMetadata = false;
      expect(
        (await storage.loadEntryDetails(
          namesMessageId: current.namesMessageId,
        )).versionId,
        remote.versionId,
      );
      expect(discord.deleted, isFalse);
    },
  );

  test(
    'initial forum post has one encrypted attachment and uses its actual starter message ID',
    () async {
      final source = await File(
        '${directory.path}/empty.bin',
      ).writeAsBytes(const []);
      await manager.createUpload(
        transferId: 'transfer',
        file: source,
        targetFolderId: 'root',
      );
      final file = await upload(source);
      expect(discord.batchSizes, [1]);
      expect(file.chunkMessageIds, isEmpty);
      expect(file.chunkRefs.single.messageId, 'message-1');
      expect(file.threadId, 'thread');
      expect(file.chunkRefs.single.attachmentId, 'attachment-1-0');
      final checkpoint = (await TransferStateRepository().list()).single;
      expect(checkpoint.payloadLayoutVersion, 2);
      expect(checkpoint.uploadedChunks.single.logicalSizeBytes, 0);
      expect(checkpoint.encryption, file.encryption);
      expect(
        directory.listSync().whereType<Directory>().where(
          (d) => d.path.contains('encrypt_'),
        ),
        isEmpty,
      );
    },
  );

  test('encrypts the next multipart before the current ACK arrives', () async {
    final source = await resumedSource(22);
    discord.beforePayloadAcknowledgement = (sequence) async {
      if (sequence != 1) return;
      final encrypted = directory.listSync().whereType<Directory>().singleWhere(
        (item) => item.path.contains('encrypt_'),
      );
      final next = File('${encrypted.path}/chunk-12.bin');
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (!await next.exists() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await next.exists(), isTrue);
    };
    final result = await upload(source);
    expect(result.chunkRefs, hasLength(22));
    expect(discord.batchSizes, [10, 10, 1]);
  });

  for (final batch in [1, 2, 10]) {
    test(
      'sends $batch attachments and maps a shuffled acknowledgement by filename',
      () async {
        final source = await resumedSource(batch + 1);
        final file = await upload(source);
        expect(discord.batchSizes, [batch]);
        expect(
          file.chunkRefs.map((r) => r.index),
          List.generate(batch + 1, (i) => i),
        );
        expect(file.chunkRefs.skip(1).map((r) => r.messageId).toSet(), {
          'message-1',
        });
        expect(
          file.chunkRefs.skip(1).map((r) => r.attachmentId),
          List.generate(batch, (i) => 'attachment-1-$i'),
        );
        final state = (await TransferStateRepository().list()).single;
        expect(state.uploadedChunks, hasLength(batch + 1));
        for (final ref in file.chunkRefs) {
          final header = crypto.inspectEnvelope(
            discord.payloads[ref.attachmentId]!,
          );
          expect(header.chunkIndex, ref.index + 1);
          expect(header.chunkCount, batch + 1);
        }
        final content = await codec.decode(discord.contents.single);
        expect(
          jsonDecode(content)['content'],
          batch == 1
              ? 'file:file role:original chunk:2/${batch + 1} encryption:v1'
              : 'file:file role:original chunks:${List.generate(batch, (i) => i + 2).join(',')}/${batch + 1} encryption:v1',
        );
      },
    );
  }

  test(
    '26 chunks resume after an interrupted batch without retransmitting confirmed chunks',
    () async {
      final source = await resumedSource(26);
      discord.failRequest = 2;
      await expectLater(upload(source), throwsA(isA<DiscordRestException>()));
      final confirmed = manager.stateFor('transfer')!.uploadedChunks;
      expect(confirmed.map((c) => c.index), [
        ...List.generate(11, (i) => i),
        ...List.generate(5, (i) => 21 + i),
      ]);
      final restored = TransferManager(TransferStateRepository());
      await restored.loadAll();
      manager = restored;
      discord.failRequest = null;
      final file = await upload(source);
      expect(discord.batchSizes, [10, 10, 5, 10]);
      expect(file.chunkRefs, hasLength(26));
      for (final part in confirmed) {
        expect(file.chunkRefs[part.index].messageId, part.messageId);
        expect(file.chunkRefs[part.index].attachmentId, part.attachmentId);
      }
      expect(file.chunkRefs[11].messageId, 'message-4');
      expect(manager.stateFor('transfer')!.pendingChunks, isEmpty);
    },
  );

  test(
    'legacy upload checkpoints continue with single messages and legacy chunks metadata',
    () async {
      final source = await resumedSource(4, layout: 1);
      final file = await upload(source);
      expect(discord.batchSizes, [1, 1, 1]);
      expect(file.chunkRefs, isNull);
      expect(file.chunkMessageIds, [
        'starter',
        'message-1',
        'message-2',
        'message-3',
      ]);
      expect(manager.stateFor('transfer')!.payloadLayoutVersion, 1);
    },
  );

  test('missing acknowledgements never commit a partial batch', () async {
    final source = await resumedSource(4);
    discord.incompleteAcknowledgement = true;
    await expectLater(upload(source), throwsFormatException);
    final checkpoint = (await TransferStateRepository().list()).single;
    expect(checkpoint.uploadedChunks, hasLength(1));
    expect(checkpoint.pendingChunks, [1, 2, 3]);
    expect(discord.batchSizes, [3]);
  });

  test(
    'capacity rejection halves batches while generic HTTP 400 is not retried',
    () async {
      final source = await resumedSource(11);
      discord.capacity = 4;
      final file = await upload(source);
      expect(discord.batchSizes, [10, 5, 2, 2, 2, 2, 2]);
      expect(file.chunkRefs, hasLength(11));
      expect(discord.attemptDigests[0].take(2), discord.attemptDigests[2]);
    },
  );

  test(
    'HTTP 429 reopens the same ciphertext and keeps the checkpoint intact',
    () async {
      final source = await resumedSource(3);
      discord.rateOnce = true;
      final file = await upload(source);
      expect(discord.batchSizes, [2, 2]);
      expect(discord.attemptDigests.first, discord.attemptDigests.last);
      expect(file.chunkRefs, hasLength(3));
    },
  );

  test(
    'multipart plans by aggregate bytes and rejects oversized wire bodies before HTTP',
    () async {
      final source = File('${directory.path}/large.bin');
      final output = await source.open(mode: FileMode.write);
      await output.truncate(EncryptionService.maximumPlaintextLength * 3 + 1);
      await output.close();
      await manager.createUpload(
        transferId: 'transfer',
        file: source,
        targetFolderId: 'root',
      );
      final file = await upload(source);
      expect(discord.batchSizes, [1, 1, 2]);
      expect(
        discord.multipartLengths,
        everyElement(lessThanOrEqualTo(DiscordLimits.messageRequestBytes)),
      );
      expect(file.chunkRefs, hasLength(4));
      var sent = false;
      final dio = Dio()
        ..interceptors.add(DiscordRateLimiter('local-aggregate-test'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            sent = true;
            h.resolve(Response(requestOptions: o, statusCode: 200));
          },
        ),
      );
      final ceiling = await File(
        '${directory.path}/ceiling.bin',
      ).open(mode: FileMode.write);
      await ceiling.truncate(DiscordLimits.attachmentBytes);
      await ceiling.close();
      final oversized = FormData.fromMap({
        'files[0]': await MultipartFile.fromFile(
          '${directory.path}/ceiling.bin',
        ),
        'files[1]': await MultipartFile.fromFile(
          '${directory.path}/ceiling.bin',
        ),
      });
      await expectLater(
        dio.post(
          'https://discord.test/channels/thread/messages',
          data: oversized,
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'status',
            413,
          ),
        ),
      );
      expect(sent, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('11 attachments are rejected locally before HTTP', () async {
    var called = false;
    final dio = Dio()..interceptors.add(DiscordRateLimiter('local-11-test'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          called = true;
          h.resolve(Response(requestOptions: o, statusCode: 200));
        },
      ),
    );
    final data = FormData.fromMap({
      for (var i = 0; i < 11; i++)
        'files[$i]': MultipartFile.fromBytes([1], filename: '$i.bin'),
    });
    await expectLater(
      dio.post('https://discord.test/channels/thread/messages', data: data),
      throwsA(isA<DioException>()),
    );
    expect(called, isFalse);
  });

  test(
    'download and streaming deduplicate messages and renew the exact attachment ID',
    () async {
      final source = await resumedSource(3);
      final file = await upload(source);
      final target = await Directory('${directory.path}/downloads').create();
      await manager.createDownload(
        transferId: 'download',
        file: file,
        destinationPath: '${target.path}/result',
      );
      final result = await storage.downloadFile(
        file: file,
        targetDirectory: target,
        transferRecorder: manager.downloadRecorder('download'),
      );
      expect(await File(result).readAsBytes(), await source.readAsBytes());
      expect(discord.gets, {'starter': 1, 'message-1': 1});
      expect(discord.cdnAdapter.requests, hasLength(3));
      expect(target.listSync().whereType<Directory>(), isEmpty);
      discord.gets.clear();
      final stream = await storage.openVideoStream(
        file: file,
        lowQuality: false,
      );
      expect(stream.length, await source.length());
      expect(
        discord.gets,
        isEmpty,
      ); // The completed DTO cache is shared with streaming.
      final attachment = discord.messages['message-1']!['attachments'] as List;
      attachment[0]['filename'] = 'same.bin';
      attachment[1]['filename'] = 'same.bin';
      attachment[0]['url'] =
          'https://cdn.discordapp.com/renewed-${attachment[0]['id']}';
      attachment[1]['url'] =
          'https://cdn.discordapp.com/renewed-${attachment[1]['id']}';
      final renewed = await storage.refreshVideoChunk(source: stream, index: 1);
      expect(
        renewed,
        'https://cdn.discordapp.com/renewed-${file.chunkRefs[1].attachmentId}',
      );
      stream.clearKey();
    },
  );

  test(
    '480p references use their own chunk count and exact attachment lookup',
    () async {
      final source = await File(
        '${directory.path}/original.bin',
      ).writeAsBytes([1, 2, 3]);
      await manager.createUpload(
        transferId: 'transfer',
        file: source,
        targetFolderId: 'root',
      );
      final preview = await File(
        '${directory.path}/preview.mp4',
      ).writeAsBytes([8, 7, 6, 5]);
      final file = await upload(source, preview: preview);
      expect(file.videoPreviewChunkRefs, hasLength(1));
      expect(file.videoPreviewChunkMessageIds, isEmpty);
      final previewRef = file.videoPreviewChunkRefs.single;
      final header = crypto.inspectEnvelope(
        discord.payloads[previewRef.attachmentId]!,
      );
      expect(header.role, EncryptionPayloadRole.videoPreview);
      expect(header.chunkIndex, 1);
      expect(header.chunkCount, 1);
      await storage.downloadVideoPreview(
        file: file,
        targetPath: '${directory.path}/downloaded-preview.mp4',
      );
      expect(
        await File('${directory.path}/downloaded-preview.mp4').readAsBytes(),
        [8, 7, 6, 5],
      );
      final stream = await storage.openVideoStream(
        file: file,
        lowQuality: true,
      );
      expect(stream.role, 3);
      expect(stream.chunks.single.attachmentId, previewRef.attachmentId);
      expect(stream.length, 4);
      stream.clearKey();
    },
  );

  test(
    '13 desktop 480p chunks in two messages download independently of the original index',
    () async {
      final source = await resumedSource(3);
      final original = await upload(source);
      final refs = <ChunkReference>[];
      final expected = <int>[];
      for (var i = 0; i < 13; i++) {
        final id = 'preview-$i';
        final messageId = i < 10 ? 'preview-a' : 'preview-b';
        final plain = [i, i + 1, 255, 0];
        expected.addAll(plain);
        final payload = await crypto.encryptBytes(
          plain,
          fileId: 'file',
          metadata: encryption,
          role: EncryptionPayloadRole.videoPreview,
          chunkIndex: i + 1,
          chunkCount: 13,
        );
        discord.payloads[id] = payload;
        final message = discord.messages.putIfAbsent(
          messageId,
          () => _message(messageId, []),
        );
        (message['attachments'] as List).insert(
          0,
          _attachment(id, 'same.bin', payload.length),
        );
        refs.add(
          ChunkReference(index: i, messageId: messageId, attachmentId: id),
        );
      }
      final file = original.copyWith(
        videoPreviewChunkRefs: refs,
        videoPreviewSizeBytes: expected.length,
      );
      final target = '${directory.path}/480p.mp4';
      await storage.downloadVideoPreview(file: file, targetPath: target);
      expect(await File(target).readAsBytes(), expected);
      expect(discord.gets, {'preview-a': 1, 'preview-b': 1});
      discord.gets.clear();
      final stream = await storage.openVideoStream(
        file: file,
        lowQuality: true,
      );
      expect(stream.chunks, hasLength(13));
      expect(stream.length, 52);
      expect(discord.gets, isEmpty);
      stream.clearKey();
      (discord.messages['preview-a']!['attachments'] as List).removeWhere(
        (a) => a['id'] == 'preview-0',
      );
      await expectLater(
        storage.refreshVideoChunk(source: stream, index: 0),
        throwsFormatException,
      );
      await expectLater(
        storage.openVideoStream(file: file, lowQuality: true),
        throwsFormatException,
      );
    },
  );

  test(
    'download pause retains the authenticated prefix and resumes without downloading it again',
    () async {
      final source = await resumedSource(3);
      final file = await upload(source);
      final target = await Directory('${directory.path}/downloads').create();
      await manager.createDownload(
        transferId: 'download',
        file: file,
        destinationPath: '${target.path}/result',
      );
      final token = CancelToken();
      discord.cdnAdapter.beforeFetch = (id) async {
        if (id != file.chunkRefs[1].attachmentId) return;
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!manager
            .stateFor('download')!
            .downloadChunks
            .any((c) => c.downloaded)) {
          if (DateTime.now().isAfter(deadline)) {
            throw StateError('The first part was never checkpointed.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        token.cancel('pause');
      };
      await expectLater(
        storage.downloadFile(
          file: file,
          targetDirectory: target,
          transferRecorder: manager.downloadRecorder('download'),
          cancelToken: token,
        ),
        throwsA(isA<DioException>()),
      );
      expect(
        manager.stateFor('download')!.downloadChunks.where((c) => c.downloaded),
        hasLength(1),
      );
      expect(
        Directory(manager.stateFor('download')!.tempPath).existsSync(),
        isTrue,
      );
      manager = TransferManager(TransferStateRepository());
      await manager.loadAll();
      discord.cdnAdapter.beforeFetch = null;
      final result = await storage.downloadFile(
        file: file,
        targetDirectory: target,
        transferRecorder: manager.downloadRecorder('download'),
      );
      expect(await File(result).readAsBytes(), await source.readAsBytes());
      expect(
        discord.cdnAdapter.requests.where((id) => id == 'first'),
        hasLength(1),
      );
      expect(target.listSync().whereType<Directory>(), isEmpty);
    },
  );

  test(
    'upload cancellation preserves acknowledged chunks and cleans staged ciphertext',
    () async {
      final source = await resumedSource(3, starter: false);
      final token = CancelToken();
      await expectLater(
        storage.uploadFile(
          file: source,
          logicalPath: '/',
          parentFolderId: 'root',
          publishMetadata: false,
          transferRecorder: manager.uploadRecorder('transfer'),
          cancelToken: token,
          onProgress: (value, label) {
            if (label.startsWith('Uploading part 1/3') &&
                manager.stateFor('transfer')!.uploadedChunks.isNotEmpty) {
              token.cancel();
            }
          },
        ),
        throwsA(isA<DioException>()),
      );
      expect(manager.stateFor('transfer')!.uploadedChunks, hasLength(1));
      expect(
        directory.listSync().whereType<Directory>().where(
          (d) => d.path.contains('encrypt_'),
        ),
        isEmpty,
      );
      final file = await upload(source);
      expect(discord.batchSizes, [1, 2]);
      expect(file.chunkRefs.first.messageId, 'message-1');
    },
  );

  test(
    'gallery uploads reuse the common uploader and its persisted identity after failure',
    () async {
      final source = await File(
        '${directory.path}/gallery.bin',
      ).writeAsBytes(List.generate(768, (i) => i % 251));
      final uploads = UploadService(
        storage,
        FileRepository(LocalDatabase()),
        LocalCacheManager(),
        transferManager: manager,
        generateVideoPreviews480p: false,
      );
      final recorder = await uploads.backupRecorder(
        file: source,
        folderId: 'photos',
        mediaId: 'media-1',
      );
      final id =
          (recorder as PayloadUploadTransferRecorder).resumeState!.transferId;
      await manager.save(
        manager.stateFor(id)!.copyWith(chunkSizeBytes: 256, totalChunks: 3),
      );
      discord.failRequest = 2;
      await expectLater(
        uploads.upload(
          file: source,
          logicalPath: '/photos',
          parentFolderId: 'photos',
          publishMetadata: false,
          transferRecorder: recorder,
        ),
        throwsA(isA<DiscordRestException>()),
      );
      final checkpoint = manager.stateFor(id)!;
      expect(checkpoint.uploadedChunks, hasLength(1));
      final second = await uploads.backupRecorder(
        file: source,
        folderId: 'photos',
        mediaId: 'media-1',
      );
      expect(
        (second as PayloadUploadTransferRecorder).resumeState!.transferId,
        id,
      );
      discord.failRequest = null;
      final file = await uploads.upload(
        file: source,
        logicalPath: '/photos',
        parentFolderId: 'photos',
        publishMetadata: false,
        transferRecorder: second,
      );
      expect(file.id, checkpoint.fileId);
      expect(
        file.chunkRefs!.first.messageId,
        checkpoint.uploadedChunks.first.messageId,
      );
      expect(discord.batchSizes, [1, 2, 2]);
    },
  );
}

class _RecordingFiles extends FileRepository {
  _RecordingFiles() : super(LocalDatabase());
  OrganessoniumFile? saved;

  @override
  Future<void> upsert(OrganessoniumFile file) async => saved = file;
}

Map<String, dynamic> _attachment(String id, String name, int size) => {
  'id': id,
  'filename': name,
  'size': size,
  'url': 'https://cdn.discordapp.com/$id',
};
Map<String, dynamic> _message(
  String id,
  List<Map<String, dynamic>> attachments,
) => {'id': id, 'content': '', 'attachments': attachments};

/// Fixtures below represent uploads that were already started with layout 2.
/// New layout-3 producers and their batching are exercised in shared_storage_v2_test.
class _LegacyTransferManager extends TransferManager {
  _LegacyTransferManager(super.repository);
  @override
  Future<PersistentTransferState> createUpload({
    required String transferId,
    required File file,
    required String targetFolderId,
    String logicalPath = '',
    OrganessoniumFile? replacing,
  }) async {
    final state = await super.createUpload(
      transferId: transferId,
      file: file,
      targetFolderId: targetFolderId,
      logicalPath: logicalPath,
      replacing: replacing,
    );
    return save(
      state.copyWith(
        payloadLayoutVersion: 2,
        sharedAllocationPending: false,
        threadId: replacing?.threadId ?? '',
        versionId: '',
      ),
    );
  }
}

class _Discord {
  _Discord() {
    cdnAdapter = _Cdn(payloads);
    cdn = Dio()..httpClientAdapter = cdnAdapter;
  }
  late final Dio cdn;
  late final _Cdn cdnAdapter;
  final messages = <String, Map<String, dynamic>>{};
  final payloads = <String, List<int>>{};
  final gets = <String, int>{};
  final batchSizes = <int>[];
  final multipartLengths = <int>[];
  final attemptDigests = <List<String>>[];
  final contents = <String>[];
  Future<void> Function(int sequence)? beforePayloadAcknowledgement;
  int? failRequest;
  int? capacity;
  bool incompleteAcknowledgement = false;
  bool rateOnce = false;
  int forumCreates = 0;
  bool rejectMetadata = false;
  bool deleted = false;

  void request(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      dynamic response;
      if (options.method == 'DELETE') {
        deleted = true;
        throw StateError('Versions must not delete existing content.');
      } else if ((options.method == 'PATCH' || options.method == 'POST') &&
          options.path.startsWith('channels/root-post/messages')) {
        if (rejectMetadata) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: options,
                statusCode: 403,
                data: {'message': 'Missing Permissions'},
              ),
            ),
          );
          return;
        }
        String envelope;
        if (options.data is FormData) {
          final form = options.data as FormData;
          final bytes = await form.files.single.value
              .clone()
              .finalize()
              .fold<BytesBuilder>(
                BytesBuilder(),
                (builder, bytes) => builder..add(bytes),
              );
          envelope = utf8.decode(bytes.takeBytes());
        } else {
          envelope = (options.data as Map)['content'] as String;
        }
        response = {
          'id': 'registry',
          'author': {'bot': true},
          'content': envelope,
          'attachments': [],
        };
        messages['registry'] = response as Map<String, dynamic>;
      } else if (options.method == 'GET' &&
          options.path.startsWith('channels/names/messages')) {
        response = [
          for (final id in ['root', 'synchronized'])
            {
              'id': 'mapping-$id',
              'author': {'bot': true},
              'content': jsonEncode(
                FolderIndexEntry(
                  folderId: id,
                  threadId: id == 'root' ? 'root-post' : 'sync-post',
                ).toMappingJson(),
              ),
            },
        ];
      } else if (options.method == 'PATCH') {
        response = {'id': 'thread'};
      } else if (options.method == 'GET') {
        final id = options.path.split('/').last;
        gets[id] = (gets[id] ?? 0) + 1;
        response = messages[id];
        if (response == null) {
          throw StateError('Unexpected request ${options.path}');
        }
      } else if (options.data is FormData) {
        final data = options.data as FormData;
        if (options.path.endsWith('/threads')) forumCreates++;
        final count = data.files.length;
        batchSizes.add(count);
        multipartLengths.add(data.length);
        final sequence = batchSizes.length;
        if (beforePayloadAcknowledgement != null) {
          options.onSendProgress?.call(data.length ~/ 2, data.length);
          await beforePayloadAcknowledgement!(sequence);
        }
        final digests = <String>[];
        final attachments = <Map<String, dynamic>>[];
        for (var i = 0; i < data.files.length; i++) {
          final part = data.files[i];
          expect(part.key, 'files[$i]');
          final bytes = part.value.clone().finalize();
          final id = 'attachment-$sequence-$i';
          if (part.value.length < 1024 * 1024) {
            final buffer = BytesBuilder(copy: false);
            await for (final chunk in bytes) {
              buffer.add(chunk);
            }
            final payload = buffer.takeBytes();
            payloads[id] = payload;
            digests.add(sha256.convert(payload).toString());
          } else {
            digests.add((await sha256.bind(bytes).first).toString());
          }
          attachments.add(
            _attachment(id, part.value.filename!, part.value.length),
          );
        }
        attemptDigests.add(digests);
        final json =
            jsonDecode(
                  data.fields.singleWhere((f) => f.key == 'payload_json').value,
                )
                as Map;
        final payload = (json['message'] ?? json) as Map;
        final local = payload['attachments'] as List;
        expect(local.map((a) => a['id']), List.generate(count, (i) => '$i'));
        expect(
          local.map((a) => a['filename']),
          data.files.map((f) => f.value.filename),
        );
        contents.add(payload['content'] as String);
        int? status;
        Map<String, dynamic>? error;
        if (failRequest == sequence) {
          status = 400;
          error = {
            'code': 50035,
            'errors': {
              'content': {
                '_errors': [
                  {'code': 'BASE_TYPE_REQUIRED'},
                ],
              },
            },
          };
        } else if (capacity != null && count > capacity!) {
          status = 400;
          error = {
            'code': 50035,
            'errors': {
              'attachments': {
                '_errors': [
                  {'code': 'BASE_TYPE_MAX_LENGTH'},
                ],
              },
            },
          };
        } else if (rateOnce) {
          rateOnce = false;
          status = 429;
          error = {'retry_after': 0.001, 'global': false};
        }
        if (status != null) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: options,
                statusCode: status,
                data: error,
              ),
            ),
          );
          return;
        }
        final confirmed = attachments.reversed.toList();
        if (incompleteAcknowledgement) confirmed.removeLast();
        final message = _message('message-$sequence', confirmed);
        messages[message['id'] as String] = message;
        response = options.path.endsWith('/threads')
            ? {'id': 'thread', 'message': message}
            : message;
      } else {
        throw StateError('Unexpected request ${options.path}');
      }
      handler.resolve(
        Response(requestOptions: options, statusCode: 200, data: response),
      );
    } catch (error, stack) {
      handler.reject(
        DioException(requestOptions: options, error: error, stackTrace: stack),
      );
    }
  }
}

class _Cdn implements HttpClientAdapter {
  _Cdn(this.payloads);
  final Map<String, List<int>> payloads;
  final requests = <String>[];
  Future<void> Function(String)? beforeFetch;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final id = options.uri.pathSegments.last;
    requests.add(id);
    await beforeFetch?.call(id);
    if (options.cancelToken?.isCancelled == true) {
      throw options.cancelToken!.cancelError!;
    }
    final bytes = payloads[id];
    if (bytes == null) return ResponseBody.fromString('Missing', 404);
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
