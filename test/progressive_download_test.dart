import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a checkpoint pins the file, version and payload inside a shared pool',
    () {
      final file = OrganessoniumFile(
        id: 'file-a',
        name: 'fixture.bin',
        threadId: 'pool',
        namesMessageId: 'metadata-a',
        path: '/',
        type: OrganessoniumEntryType.file,
        sizeBytes: 4,
        versionId: 'v1',
        chunkMessageIds: const ['chunk-a'],
        uploadedAt: DateTime.utc(2026),
      );
      final state =
          PersistentTransferState.download(
            transferId: 'download',
            fileId: file.id,
            fileName: file.name,
            mimeType: file.mimeType,
            sizeBytes: file.sizeBytes,
            checksum: '',
            destinationPath: '',
          ).copyWith(
            versionId: file.versionId,
            threadId: file.threadId,
            downloadChunks: const [
              TransferChunkState(index: 0, messageId: 'chunk-a'),
            ],
          );
      expect(state.matchesPayload(file), isTrue);
      expect(state.matchesPayload(file.copyWith(id: 'file-b')), isFalse);
      expect(state.matchesPayload(file.copyWith(versionId: 'v2')), isFalse);
      expect(
        state.matchesPayload(file.copyWith(chunkMessageIds: ['chunk-b'])),
        isFalse,
      );
    },
  );

  for (final encrypted in [false, true]) {
    test(
      'assembles ${encrypted ? 'encrypted' : 'legacy'} parts and clears temporary files',
      () async {
        final previousHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousHttpOverrides);
        final metadata = encrypted
            ? EncryptionMetadata(
                version: 1,
                mode: EncryptionMode.standard,
                salt: base64UrlEncode(List<int>.filled(16, 1)),
              )
            : const EncryptionMetadata.legacy();
        final encryptionService = EncryptionService();
        final parts = <List<int>>[
          for (var index = 1; index <= 2; index++)
            encrypted
                ? await encryptionService.encryptBytes(
                    index == 1 ? [1, 2, 3] : [4, 5],
                    fileId: 'file',
                    metadata: metadata,
                    role: EncryptionPayloadRole.original,
                    chunkIndex: index,
                    chunkCount: 2,
                  )
                : index == 1
                ? [1, 2, 3]
                : [4, 5],
        ];
        final target = await Directory.systemTemp.createTemp(
          'progressive-download-',
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final baseUrl = 'http://127.0.0.1:${server.port}/';
        var firstPartDiscarded = false;
        server.listen((request) async {
          if (request.uri.path == '/channels/thread/messages') {
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode([
                {'id': 'thread', 'content': '', 'attachments': []},
                for (var index = 1; index <= 2; index++)
                  {
                    'id': 'part-$index',
                    'content': '',
                    'attachments': [
                      {
                        'id': 'attachment-$index',
                        'filename': 'part-$index.bin',
                        'url': 'https://cdn.discordapp.com/part-$index',
                        'size': parts[index - 1].length,
                      },
                    ],
                  },
              ]),
            );
          } else if (request.uri.path == '/part-1') {
            request.response.add(parts[0]);
          } else if (request.uri.path == '/part-2') {
            final temporary = target.listSync().whereType<Directory>().toList();
            if (temporary.length == 1) {
              final files = temporary.single
                  .listSync()
                  .whereType<File>()
                  .toList();
              firstPartDiscarded =
                  files.length == 1 &&
                  files.single.path.endsWith(
                    encrypted ? 'reconstructed.part' : 'assembled.part',
                  ) &&
                  files.single.lengthSync() == 3;
            }
            request.response.add(parts[1]);
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        });
        final dio = Dio(BaseOptions(baseUrl: baseUrl));
        final cdn = Dio()..httpClientAdapter = _LoopbackCdnAdapter(baseUrl);
        addTearDown(() async {
          dio.close();
          cdn.close();
          await server.close(force: true);
          if (await target.exists()) await target.delete(recursive: true);
        });
        final service = DiscordRestStorageService(
          const AppSettings(language: 'en'),
          dio: dio,
          cdnDio: cdn,
          encryptionService: encryptionService,
        );
        final recorder = _Recorder();
        final progress = <double>[];
        final path = await service.downloadFile(
          file: OrganessoniumFile(
            id: 'file',
            name: 'example.bin',
            threadId: 'thread',
            namesMessageId: '',
            path: '/',
            type: OrganessoniumEntryType.file,
            sizeBytes: 5,
            uploadedAt: DateTime.utc(2026),
            chunkCount: 2,
            chunkMessageIds: const ['part-1', 'part-2'],
            encryption: metadata,
          ),
          targetDirectory: target,
          transferRecorder: recorder,
          onProgress: (value, _) => progress.add(value),
        );

        expect(firstPartDiscarded, isTrue);
        expect(await File(path).readAsBytes(), [1, 2, 3, 4, 5]);
        expect(target.listSync().whereType<Directory>(), isEmpty);
        expect(recorder.consumedPaths, ['', '']);
        expect(progress.last, 1);
        for (var index = 1; index < progress.length; index++) {
          expect(progress[index], greaterThanOrEqualTo(progress[index - 1]));
        }
      },
    );
  }
}

class _Recorder implements DownloadTransferRecorder {
  final consumedPaths = <String>[];

  @override
  Future<void> prepared({required List<TransferChunkState> chunks}) async {}

  @override
  Future<void> chunkDownloaded({
    required int index,
    required String messageId,
    required int sizeBytes,
    required String tempChunkPath,
  }) async {
    consumedPaths.add(tempChunkPath);
  }
}

class _LoopbackCdnAdapter implements HttpClientAdapter {
  _LoopbackCdnAdapter(this.baseUrl);

  final String baseUrl;
  final _adapter = IOHttpClientAdapter();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? data,
    Future<void>? cancel,
  ) {
    final local = Uri.parse(baseUrl).resolve(options.uri.path);
    return _adapter.fetch(
      options.copyWith(path: local.toString()),
      data,
      cancel,
    );
  }

  @override
  void close({bool force = false}) => _adapter.close(force: force);
}
