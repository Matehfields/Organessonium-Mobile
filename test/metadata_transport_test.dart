import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/l10n/app_strings.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/folder_index.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/crypto/serial_metadata_transport.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/folder_serial_codec.dart';
import 'package:organessonium/src/services/serial_index_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late MetadataCodec codec;
  late _Discord adapter;
  late DiscordRestStorageService service;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('metadata_transport_');
    codec = MetadataCodec();
    adapter = _Discord();
    for (final id in ['root', 'synchronized', 'photos']) {
      adapter.mappings.add({
        'id': 'map-$id',
        'author': {'bot': true},
        'content': await codec.encode(
          jsonEncode(
            FolderIndexEntry(
              folderId: id,
              threadId: 'thread-$id',
            ).toMappingJson(),
          ),
        ),
      });
    }
    final dio = Dio(BaseOptions(baseUrl: 'https://discord.test/'))
      ..httpClientAdapter = adapter;
    service = DiscordRestStorageService(
      AppSettings(
        botToken: directory.path,
        namesChannelId: 'names',
        foldersForumId: 'folders',
        serialChannelId: 'serial',
      ),
      metadataCodec: codec,
      dio: dio,
      cdnDio: Dio()..httpClientAdapter = adapter,
      sharedStorageLocalStore: MemorySharedStore(),
    );
  });
  tearDown(() => directory.delete(recursive: true));

  test(
    'metadata CDN rejects an unapproved host before opening a connection',
    () async {
      final server = SharedStorageServer();
      final storage = server.storage(MemorySharedStore());
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final message = server.add('100', {}, id: '2200');
      message['content'] = 'metadata';
      message['attachments'] = [
        {
          'id': 'private',
          'filename': 'metadata.json',
          'url': 'https://attachments.example.invalid/metadata',
          'proxy_url': 'https://media.discordapp.net:8443/metadata',
        },
      ];
      final cdn = _HeaderlessMetadata();
      server.cdn.httpClientAdapter = cdn;
      await expectLater(
        storage.loadEntryDetails(namesMessageId: '2200'),
        throwsA(isA<DiscordRestException>()),
      );
      expect(cdn.bytesServed, 0);
    },
  );

  test('public REST errors include codes without server or network text', () {
    final request = RequestOptions(path: 'https://discord.test/resource');
    final response = Response<Map<String, Object?>>(
      requestOptions: request,
      statusCode: 400,
      data: {'code': 50035, 'message': 'fixture-private-marker'},
    );
    final http = DiscordRestException.fromDio(
      DioException.badResponse(
        statusCode: 400,
        requestOptions: request,
        response: response,
      ),
    );
    final network = DiscordRestException.fromDio(
      DioException(
        requestOptions: request,
        message: 'fixture-private-marker',
        type: DioExceptionType.connectionError,
      ),
    );
    expect(http.message, contains('400 (50035)'));
    expect(http.toString(), isNot(contains('fixture-private-marker')));
    expect(network.toString(), isNot(contains('fixture-private-marker')));
  });

  test(
    'an oversized headerless metadata attachment stops streaming at the limit',
    () async {
      final server = SharedStorageServer();
      final storage = server.storage(MemorySharedStore());
      addTearDown(server.dio.close);
      addTearDown(server.cdn.close);
      final message = server.add('100', {}, id: '2200');
      message['content'] = 'metadata';
      message['attachments'] = [
        {
          'id': 'oversize',
          'filename': 'metadata.json',
          'url': 'https://cdn.discordapp.com/oversize',
        },
      ];
      final cdn = _HeaderlessMetadata();
      server.cdn.httpClientAdapter = cdn;

      await expectLater(
        storage.loadEntryDetails(namesMessageId: '2200'),
        throwsA(
          isA<MetadataCodecException>().having(
            (error) => error.error,
            'error',
            MetadataError.tooLarge,
          ),
        ),
      );
      expect(
        cdn.bytesServed,
        lessThan(2 * MetadataCryptoParameters.maxEnvelopeBytes),
      );
    },
  );

  testWidgets(
    'a metadata failure displays an error instead of empty-folder artwork or endless loading',
    (tester) async {
      final state = _MetadataErrorState();
      final selection = FileSelectionController();
      final offset = ValueNotifier<double>(0);
      addTearDown(state.dispose);
      addTearDown(selection.dispose);
      addTearDown(offset.dispose);
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.dark(),
            home: Scaffold(
              body: FilesHomeScreen(
                selectionController: selection,
                topContentInset: 0,
                topBarHiddenOffset: offset,
                onDirectUserScroll: (_) {},
                onEnsureTopBarVisible: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Metadados indisponíveis'), findsOneWidget);
      expect(find.text('Falha de autenticação dos metadados.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Image), findsNothing);
    },
  );

  test(
    'encrypted folder listings hydrate the same identities and propagate tampering',
    () async {
      final plaintext = jsonEncode({
        'schemaVersion': 2,
        'entryType': 'file',
        'fileId': 'photo',
        'threadId': 'payload-thread',
        'name': 'café 📷.jpg',
        'mimeType': 'image/jpeg',
        'sizeBytes': 123,
        'uploadedAt': '2026-10-06T12:00:00Z',
        'batchId': 'batch',
        'parentFolderId': 'photos',
        'chunks': ['chunk'],
        'preview': {'thumbnailMessageId': 'thumbnail'},
        'fav': true,
      });
      final encrypted = await codec.encode(plaintext);
      adapter.children = [
        {
          'id': 'metadata',
          'content': encrypted,
          'author': {'bot': true},
        },
      ];
      final files = await service.loadFolderEntries(folderId: 'photos');
      expect(files.single.name, 'café 📷.jpg');
      expect(files.single.previewMessageId, 'thumbnail');
      expect(files.single.favorite, isTrue);
      expect(files.single.chunkMessageIds, ['chunk']);
      final corrupt = jsonDecode(encrypted) as Map<String, dynamic>;
      final tag = base64.decode(corrupt['tag'] as String)..[0] ^= 1;
      corrupt['tag'] = base64.encode(tag);
      adapter.children.single['content'] = jsonEncode(corrupt);
      await expectLater(
        service.loadFolderEntries(folderId: 'photos'),
        throwsA(
          isA<MetadataCodecException>().having(
            (e) => e.error,
            'error',
            MetadataError.authenticationFailed,
          ),
        ),
      );
    },
  );

  test(
    'folder creation encrypts header, mapping and metadata with an opaque post title',
    () async {
      final folder = OrganessoniumFile(
        id: 'private-folder-id',
        name: 'Fotos particulares',
        threadId: '',
        namesMessageId: '',
        path: '/',
        parentFolderId: 'root',
        type: OrganessoniumEntryType.folder,
        uploadedAt: DateTime.utc(2026, 10, 6),
        sizeBytes: 0,
        mimeType: '',
      );
      await service.createFolder(folder, publishSerial: false);
      final post = adapter.writes
          .firstWhere((r) => r.path.endsWith('/threads'))
          .payload;
      expect(post['name'], isNot(folder.name));
      expect(post['name'], isNot(folder.id));
      final header =
          jsonDecode(
                await codec.decode(
                  (post['message'] as Map)['content'] as String,
                ),
              )
              as Map;
      expect(header['entryType'], 'folderIndexHeader');
      expect(header['name'], folder.name);
      final objects = <Map>[];
      for (final record in adapter.writes.where(
        (r) => r.path.endsWith('/messages'),
      )) {
        final content = record.payload['content'] as String;
        expect(codec.isEncrypted(content), isTrue);
        objects.add(jsonDecode(await codec.decode(content)) as Map);
      }
      expect(
        objects.map((r) => r['entryType']),
        containsAll(['folderIndex', 'folder']),
      );
      expect(
        adapter.writes.every(
          (r) => !jsonEncode(r.payload).contains(folder.name),
        ),
        isTrue,
      );
    },
  );

  test(
    'serial cache preserves encrypted wire bytes and unchanged reconciliation never republishes',
    () async {
      final repository = FolderSerialRepository(
        baseDirectory: directory,
        metadataCodec: codec,
      );
      final index = SerialIndexService(repository);
      final first = await index.reconcileFolder(
        folderId: 'photos',
        parentFolderId: 'root',
        folderName: 'Fotos particulares',
        children: const [],
      );
      expect(codec.isEncrypted(utf8.decode(first.bytes)), isTrue);
      final decoded = await SerialMetadataTransport(codec).decode(first.bytes);
      expect(ByteData.sublistView(decoded).getUint16(4, Endian.little), 3);
      final reopened = await FolderSerialRepository(
        baseDirectory: directory,
        metadataCodec: codec,
      ).loadCachedSerial('photos');
      expect(reopened!.bytes, first.bytes);
      expect(reopened.sha256, sha256.convert(first.bytes).toString());
      await service.synchronizeSerials({'photos': first.bytes});
      final serialPost = adapter.writes.firstWhere(
        (r) => r.path == 'channels/serial/messages',
      );
      final caption =
          jsonDecode(
                await codec.decode(serialPost.payload['content'] as String),
              )
              as Map;
      expect(caption.keys.toSet(), {
        'schema',
        'entryType',
        'folderId',
        'sha256',
      });
      expect(caption['sha256'], reopened.sha256);
      expect(serialPost.filename, 'serial.bin');
      final writes = adapter.writes.length;
      final same = await index.reconcileFolder(
        folderId: 'photos',
        parentFolderId: 'root',
        folderName: 'Fotos particulares',
        children: const [],
      );
      expect(same.changed, isFalse);
      expect(same.bytes, first.bytes);
      await service.synchronizeSerials({'photos': same.bytes});
      expect(adapter.writes.length, writes);
    },
  );

  test(
    'legacy serial read keeps exact bytes without migration and invalid encrypted OSER stays an error',
    () async {
      final repo = FolderSerialRepository(
        baseDirectory: directory,
        metadataCodec: codec,
      );
      final raw = const FolderSerialCodec().encodeFolder(
        FolderSerial(
          folderId: 'photos',
          parentFolderId: 'root',
          folderName: 'Fotos',
          generatedAt: DateTime.utc(2026),
          aggregate: FolderSerialAggregate.empty,
          children: const [],
        ),
        schemaVersion: 4,
      );
      await repo.cacheDownloadedSerial('photos', raw);
      adapter.mappings.last['content'] = await codec.encode(
        jsonEncode(
          const FolderIndexEntry(folderId: 'photos', threadId: 'thread-photos')
              .copyWith(
                serialMessageId: 'legacy-serial',
                serialSha256: sha256.convert(raw).toString(),
              )
              .toMappingJson(),
        ),
      );
      await service.synchronizeSerials({'photos': raw});
      expect(adapter.writes, isEmpty);
      final same = await SerialIndexService(repo).reconcileFolder(
        folderId: 'photos',
        parentFolderId: 'root',
        folderName: 'Fotos',
        children: const [],
      );
      expect(same.changed, isFalse);
      expect(same.bytes, raw);
      final bad = Uint8List.fromList(
        utf8.encode(
          await codec.encode(
            jsonEncode({
              'schemaVersion': 1,
              'entryType': 'folderSerialData',
              'data': base64.encode([1, 2, 3]),
            }),
          ),
        ),
      );
      await expectLater(
        repo.cacheDownloadedSerial('photos', bad),
        throwsA(isA<MetadataCodecException>()),
      );
      expect((await repo.loadCachedSerial('photos'))!.bytes, raw);
    },
  );
}

class _HeaderlessMetadata implements HttpClientAdapter {
  int bytesServed = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Stream<Uint8List> stream() async* {
      final chunk = Uint8List(256 * 1024);
      while (bytesServed < 3 * MetadataCryptoParameters.maxEnvelopeBytes) {
        bytesServed += chunk.length;
        yield chunk;
      }
    }

    return ResponseBody(stream(), 200);
  }

  @override
  void close({bool force = false}) {}
}

class _MetadataErrorState extends AppState {
  @override
  AppSettings get settings => const AppSettings(language: 'pt-BR');
  @override
  String? get currentFolderMetadataError =>
      'Falha de autenticação dos metadados.';
}

class _Write {
  _Write(this.path, this.payload, this.filename);
  final String path;
  final Map payload;
  final String? filename;
}

class _Discord implements HttpClientAdapter {
  final mappings = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> children = [];
  final writes = <_Write>[];
  final created = <(String, String), Map<String, dynamic>>{};
  final attachments = <String, Uint8List>{};
  var next = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host == 'cdn.discordapp.com') {
      final bytes = attachments[options.uri.pathSegments.last];
      return ResponseBody.fromBytes(bytes ?? [], bytes == null ? 404 : 200);
    }
    await requestStream?.drain<void>();
    Object body;
    if (options.method == 'GET') {
      final segments = options.uri.pathSegments;
      if (segments.length == 4) {
        final result =
            created[(segments[1], segments[3])] ??
            mappings.where((row) => row['id'] == segments[3]).firstOrNull;
        body = result == null
            ? {'code': 10008}
            : {'attachments': [], ...result};
        return ResponseBody.fromString(
          jsonEncode(body),
          result == null ? 404 : 200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      body = options.path.startsWith('channels/names/messages?')
          ? mappings
          : children;
    } else {
      final form = options.data;
      final payload = form is FormData
          ? jsonDecode(
                  form.fields.singleWhere((f) => f.key == 'payload_json').value,
                )
                as Map
          : form as Map;
      writes.add(
        _Write(
          options.path,
          payload,
          form is FormData ? form.files.single.value.filename : null,
        ),
      );
      final id = options.method == 'PATCH'
          ? options.uri.pathSegments.last
          : 'created-${next++}';
      final uploaded = <Map<String, dynamic>>[];
      if (form is FormData) {
        for (final file in form.files) {
          final filename = file.value.filename;
          if (filename == null || !filename.endsWith('.bin')) continue;
          final attachmentId = 'attachment-${attachments.length}';
          attachments[attachmentId] = Uint8List.fromList(
            await file.value
                .clone()
                .finalize()
                .expand((chunk) => chunk)
                .toList(),
          );
          uploaded.add({
            'id': attachmentId,
            'filename': filename,
            'size': file.value.length,
            'url': 'https://cdn.discordapp.com/$attachmentId',
          });
        }
      }
      final isThread = options.path.endsWith('/threads');
      final document = {
        'id': id,
        'content': isThread
            ? (payload['message'] as Map)['content']
            : payload['content'] ?? '',
        'author': {'bot': true},
        'attachments': uploaded,
      };
      final channel = isThread ? id : options.uri.pathSegments[1];
      created[(channel, id)] = document;
      if (channel == 'names' && options.method == 'PATCH') {
        final index = mappings.indexWhere((row) => row['id'] == id);
        if (index >= 0) mappings[index] = document;
      }
      body = {...document, if (isThread) 'message': document};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
