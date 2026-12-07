import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/chunk_reference.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/download_diagnostics.dart';
import 'package:organessonium/src/services/metadata_service.dart';
import 'package:organessonium/src/services/transfer_manager.dart';
import 'package:organessonium/src/services/transfer_recorder.dart';

import 'support/shared_storage_server.dart';

const _baseline = bool.fromEnvironment('STAGE06_LEGACY_BASELINE');
const _printBenchmark = bool.fromEnvironment('STAGE06_BENCHMARK');
const _thread = '1000';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final count in [1, 10, 120]) {
    test('legacy download with $count known chunk messages', () async {
      final fixture = await _DownloadFixture.create(count, history: 500);
      final elapsed = Stopwatch()..start();
      final output = await fixture.download();
      elapsed.stop();

      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(fixture.http.requests('listing'), _baseline ? 5 : 0);
      expect(fixture.http.requests('message'), _baseline ? 0 : count);
      expect(fixture.http.requests('cdn'), count);
      if (_printBenchmark) {
        stdout.writeln(
          jsonEncode({
            'chunks': count,
            'totalUs': elapsed.elapsedMicroseconds,
            for (final stage in ['listing', 'message', 'cdn'])
              stage: fixture.http.summary(stage),
          }),
        );
      }
    });
  }

  if (_baseline) return;

  test(
    '16 encrypted CDN parts overlap and reconstruct in file order',
    () async {
      final fixture = await _DownloadFixture.create(
        19,
        grouped: true,
        encrypted: true,
        downloadThreads: 16,
      );
      fixture.http.measurePayloadConcurrency = true;
      final output = await fixture.download();
      expect(fixture.http.peakPayloads, 16);
      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(
        await fixture.directory.list().where((e) => e is Directory).isEmpty,
        isTrue,
      );
    },
  );

  test(
    '120 ordered refs share 12 messages and one lookup budget across downloads',
    () async {
      final fixture = await _DownloadFixture.create(120, grouped: true);
      final second = await Directory(
        '${fixture.directory.path}/second',
      ).create();
      final outputs = await Future.wait([
        fixture.download(),
        fixture.service.downloadFile(
          file: fixture.file,
          targetDirectory: second,
        ),
      ]);

      for (final path in outputs) {
        expect(await File(path).readAsBytes(), fixture.plaintext);
      }
      expect(fixture.http.requests('message'), 12);
      expect(fixture.http.requests('listing'), 0);
      expect(fixture.http.requests('cdn'), 240);
      expect(fixture.http.peakMessages, lessThanOrEqualTo(4));
    },
  );

  test(
    'hydration uses the cached folder mapping and the download keeps its journal scope',
    () async {
      final journal = SharedStorageServer();
      final fixture = await _DownloadFixture.create(1, journal: journal);
      journal.add(
        '100',
        const MetadataService().fileMetadataFromFile(fixture.file).toJson(),
        id: '900',
      );
      await fixture.service.loadFolderIndex();
      journal.calls.clear();
      Map<String, Object>? measurements;
      final output = await DownloadDiagnostics.trace(() async {
        final metadata = await fixture.service.loadEntryDetails(
          namesMessageId: '900',
        );
        expect(journal.calls, [('GET', '/channels/100/messages/900')]);
        return fixture.download(file: metadata);
      }, onComplete: (metrics) => measurements = metrics);
      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(
        journal.documents
            .where((document) => document['entryType'] == 'storageReference')
            .map((document) => document['state']),
        ['live', 'released'],
      );
      if (DownloadDiagnostics.enabled) {
        expect(measurements, containsPair('metadata.requests', 1));
        expect(measurements, containsPair('journal.requests', greaterThan(0)));
        expect(measurements!['metadata.responseBytes'], greaterThan(0));
        expect(measurements!['journal.responseBytes'], greaterThan(0));
        expect(measurements, containsPair('chunkMessage.requests', 1));
        expect(measurements, containsPair('channelListing.requests', 0));
      }
    },
  );

  test(
    'legacy direct 404 recovers only the missing ID from the first page',
    () async {
      final fixture = await _DownloadFixture.create(2, history: 500);
      final missing = fixture.file.chunkMessageIds.last;
      fixture.http.direct404.add(missing);
      // Keep the requested message on the first fallback page.
      for (var id = 1100; id < 1500; id++) {
        fixture.http.messages.remove('$id');
      }
      Map<String, Object>? measurements;
      final output = await DownloadDiagnostics.trace(
        fixture.download,
        onComplete: (metrics) => measurements = metrics,
      );
      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(fixture.http.requests('message'), 2);
      expect(fixture.http.requests('listing'), 1);
      if (DownloadDiagnostics.enabled) {
        expect(measurements, containsPair('legacy404Fallbacks', 1));
        expect(measurements, containsPair('chunks', 2));
        expect(measurements, containsPair('chunkMessage.requests', 2));
        expect(measurements, containsPair('channelListing.requests', 1));
        expect(measurements, containsPair('cdn.responseBytes', 2));
        expect(
          measurements!['channelListing.responseBytes'],
          fixture.http.summary('listing')['responseBytes'],
        );
        expect(measurements!.values.every((value) => value is int), isTrue);
      }
    },
  );

  test(
    'legacy missing chunk stops at five pages without using another ID',
    () async {
      final fixture = await _DownloadFixture.create(1, history: 520);
      fixture.http.messages.remove(fixture.file.chunkMessageIds.single);
      await expectLater(fixture.download(), throwsFormatException);
      expect(fixture.http.requests('message'), 1);
      expect(fixture.http.requests('listing'), 5);
      expect(fixture.http.requests('cdn'), 0);
      expect(await fixture.directory.list().toList(), isEmpty);
    },
  );

  test(
    'invalid or absent attachment data cannot publish an empty file',
    () async {
      for (final removeSize in [false, true]) {
        final fixture = await _DownloadFixture.create(1, grouped: true);
        final message = fixture.http.messages.values.single;
        if (removeSize) {
          fixture.http.attachments(message).single.remove('size');
          fixture.http.payloads['/part/0'] = [];
        } else {
          fixture.http.attachments(message).clear();
        }
        await expectLater(
          fixture.download(file: fixture.file.copyWith(sizeBytes: 0)),
          throwsFormatException,
        );
        expect(fixture.http.requests('listing'), 0);
        expect(fixture.http.requests('cdn'), 0);
        expect(await fixture.directory.list().toList(), isEmpty);
      }
    },
  );

  test(
    'a 429 retries the same message without using a channel listing',
    () async {
      final fixture = await _DownloadFixture.create(1);
      fixture.http.rateLimitOnce.add(fixture.file.chunkMessageIds.single);
      final output = await fixture.download();
      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(fixture.http.requests('message'), 2);
      expect(fixture.http.requests('listing'), 0);
    },
  );

  test('expired CDN URL renews the same attachment ID and size', () async {
    final fixture = await _DownloadFixture.create(2, grouped: true);
    final message = fixture.http.messages.values.single;
    final attachments = fixture.http.attachments(message);
    attachments.last['filename'] = attachments.first['filename'];
    fixture.http.expireOnce['/part/0'] = () {
      attachments.first['url'] = 'https://cdn.discordapp.com/part/fresh';
      fixture.http.payloads['/part/fresh'] = fixture.plaintext.take(1).toList();
      attachments
        ..add(attachments.first)
        ..removeAt(0);
    };
    Map<String, Object>? measurements;
    final output = await DownloadDiagnostics.trace(
      fixture.download,
      onComplete: (metrics) => measurements = metrics,
    );
    expect(await File(output).readAsBytes(), fixture.plaintext);
    expect(
      fixture.http.payloadRequests,
      unorderedEquals(['/part/0', '/part/fresh', '/part/1']),
    );
    expect(
      fixture.http.payloadRequests.indexOf('/part/0'),
      lessThan(fixture.http.payloadRequests.indexOf('/part/fresh')),
    );
    expect(fixture.http.requests('message'), 2);
    expect(fixture.http.requests('listing'), 0);
    if (DownloadDiagnostics.enabled) {
      expect(measurements, containsPair('chunkMessage.requests', 1));
      expect(measurements, containsPair('urlRenewal.requests', 1));
      expect(measurements, containsPair('cdn.requests', 3));
    }
  });

  test('oversized body and failed AES-GCM never publish output', () async {
    final plaintext = await _DownloadFixture.create(1);
    plaintext.http.payloads['/part/0'] = [0, 1];
    await expectLater(plaintext.download(), throwsStateError);
    expect(await plaintext.directory.list().toList(), isEmpty);

    final encrypted = await _DownloadFixture.create(1, encrypted: true);
    final payload = encrypted.http.payloads['/part/0']!;
    payload[payload.length - 1] ^= 1;
    await expectLater(
      encrypted.download(),
      throwsA(isA<EncryptionAuthenticationException>()),
    );
    expect(await encrypted.directory.list().toList(), isEmpty);
  });

  test(
    'failed second chunk preserves a legacy prefix and rejects a changed version',
    () async {
      final fixture = await _DownloadFixture.create(2, encrypted: true);
      final repository = _TransferRepository(fixture.directory);
      final manager = TransferManager(repository);
      await manager.createDownload(
        transferId: 'resume',
        file: fixture.file,
        destinationPath: '${fixture.directory.path}/file.bin',
      );
      fixture.http.unavailablePayloads.add('/part/1');
      await expectLater(
        fixture.download(recorder: manager.downloadRecorder('resume')),
        throwsA(isA<EncryptionException>()),
      );
      final checkpoint = manager.stateFor('resume')!;
      final prefix = File('${checkpoint.tempPath}/reconstructed.part');
      expect(await prefix.readAsBytes(), [0]);
      expect(checkpoint.downloadChunks.first.attachmentId, isEmpty);

      final recovered = TransferManager(repository);
      await recovered.loadAll();
      final recorder = recovered.downloadRecorder('resume');
      fixture.http.payloadRequests.clear();
      await expectLater(
        fixture.download(
          file: fixture.file.copyWith(versionId: 'replaced'),
          recorder: recorder,
        ),
        throwsFormatException,
      );
      expect(fixture.http.payloadRequests, isEmpty);
      expect(await prefix.readAsBytes(), [0]);

      fixture.http.unavailablePayloads.clear();
      final output = await fixture.download(recorder: recorder);
      expect(await File(output).readAsBytes(), fixture.plaintext);
      expect(fixture.http.payloadRequests, ['/part/1']);
      expect(await prefix.exists(), isFalse);
    },
  );
}

class _DownloadFixture {
  _DownloadFixture(this.http, this.service, this.file, this.directory);

  final _DownloadHttp http;
  final DiscordRestStorageService service;
  final OrganessoniumFile file;
  final Directory directory;

  static int _serial = 0;

  static Future<_DownloadFixture> create(
    int count, {
    int history = 0,
    bool grouped = false,
    bool encrypted = false,
    int downloadThreads = 4,
    SharedStorageServer? journal,
  }) async {
    final http = _DownloadHttp(journal);
    final rest = Dio(BaseOptions(baseUrl: 'https://api.fixture.invalid/'))
      ..httpClientAdapter = http;
    final cdn = Dio()..httpClientAdapter = http;
    final directory = await Directory.systemTemp.createTemp('direct-download-');
    addTearDown(() async {
      rest.close(force: true);
      cdn.close(force: true);
      await directory.delete(recursive: true);
    });
    final service = DiscordRestStorageService(
      AppSettings(
        language: 'en',
        downloadThreads: downloadThreads,
        botToken: 'download-fixture-${_serial++}',
        namesChannelId: journal == null ? '' : '30',
        appsForumId: journal == null ? '' : '10',
        foldersForumId: journal == null ? '' : '20',
      ),
      dio: rest,
      cdnDio: cdn,
      sharedStorageLocalStore: journal == null ? null : MemorySharedStore(),
    );
    for (var i = 0; i < history; i++) {
      http.messages['${1000 + i}'] = {
        'id': '${1000 + i}',
        'content': 'Unrelated message in the payload thread.',
        'attachments': [],
      };
    }
    final ids = [
      for (var i = 0; i < count; i++) '${1001 + (grouped ? i ~/ 10 : i)}',
    ];
    final encryption = encrypted
        ? EncryptionMetadata(
            version: 1,
            mode: EncryptionMode.standard,
            salt: base64UrlEncode(List<int>.filled(16, 2)),
          )
        : const EncryptionMetadata.legacy();
    final crypto = EncryptionService();
    for (var i = 0; i < count; i++) {
      final part = [i % 256];
      http.setPart(
        ids[i],
        i,
        encrypted
            ? await crypto.encryptBytes(
                part,
                fileId: 'fixture-file',
                metadata: encryption,
                role: EncryptionPayloadRole.original,
                chunkIndex: i + 1,
                chunkCount: count,
              )
            : part,
      );
    }
    final file = OrganessoniumFile(
      id: 'fixture-file',
      name: 'fixture.bin',
      type: OrganessoniumEntryType.file,
      threadId: _thread,
      namesMessageId: '',
      path: '/',
      uploadedAt: DateTime.utc(2026),
      sizeBytes: count,
      chunkCount: count,
      batchId: 'fixture-batch',
      versionId: 'fixture-version',
      encryption: encryption,
      chunkMessageIds: grouped ? [] : ids,
      chunkRefs: grouped
          ? [
              for (var i = count - 1; i >= 0; i--)
                ChunkReference(
                  index: i,
                  messageId: ids[i],
                  attachmentId: 'attachment-$i',
                ),
            ]
          : null,
    );
    return _DownloadFixture(http, service, file, directory);
  }

  List<int> get plaintext => [
    for (var i = 0; i < file.chunkCount; i++) i % 256,
  ];

  Future<String> download({
    OrganessoniumFile? file,
    DownloadTransferRecorder? recorder,
  }) => service.downloadFile(
    file: file ?? this.file,
    targetDirectory: directory,
    transferRecorder: recorder,
  );
}

class _TransferRepository extends TransferStateRepository {
  _TransferRepository(this.root);

  final Directory root;

  @override
  Future<Directory> get transfersDirectory =>
      Directory('${root.path}/checkpoints').create();
}

class _DownloadHttp implements HttpClientAdapter {
  _DownloadHttp(this.journal);

  final SharedStorageServer? journal;
  static const _headers = <String, List<String>>{
    'content-type': ['application/json'],
    'x-ratelimit-bucket': ['fixture'],
    'x-ratelimit-limit': ['1000'],
    'x-ratelimit-remaining': ['999'],
    'x-ratelimit-reset-after': ['0.001'],
  };
  final messages = <String, Map<String, Object?>>{};
  final payloads = <String, List<int>>{};
  final direct404 = <String>{};
  final rateLimitOnce = <String>{};
  final expireOnce = <String, void Function()>{};
  final unavailablePayloads = <String>{};
  final payloadRequests = <String>[];
  int _activeMessages = 0;
  int peakMessages = 0;
  bool measurePayloadConcurrency = false;
  int _activePayloads = 0;
  int peakPayloads = 0;
  final _responses = <({String stage, int bytes, int us})>[];

  List<Map<String, Object?>> attachments(Map<String, Object?> message) =>
      (message['attachments'] as List).cast<Map<String, Object?>>();

  void setPart(String messageId, int index, List<int> bytes) {
    final path = '/part/$index';
    payloads[path] = List.of(bytes);
    final existing = messages[messageId];
    final parts = existing?['attachments'] as List? ?? <Map<String, Object?>>[];
    messages[messageId] = {
      'id': messageId,
      'content': '',
      'attachments': parts
        ..add({
          'id': 'attachment-$index',
          'filename': 'part-$index.bin',
          'url': 'https://cdn.discordapp.com$path',
          'size': bytes.length,
        }),
    };
  }

  int requests(String stage) =>
      _responses.where((r) => r.stage == stage).length;

  Map<String, int> summary(String stage) {
    final rows = _responses.where((r) => r.stage == stage);
    return {
      'requests': rows.length,
      'responseBytes': rows.fold(0, (sum, row) => sum + row.bytes),
      'httpUs': rows.fold(0, (sum, row) => sum + row.us),
    };
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final clock = Stopwatch()..start();
    final path = options.uri.path;
    final isMessage = path.startsWith('/channels/$_thread/messages/');
    if (isMessage && ++_activeMessages > peakMessages) {
      peakMessages = _activeMessages;
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
    if (isMessage) _activeMessages--;
    if (path.startsWith('/part/')) {
      if (measurePayloadConcurrency) {
        _activePayloads++;
        if (_activePayloads > peakPayloads) peakPayloads = _activePayloads;
        await Future<void>.delayed(
          Duration(milliseconds: path == '/part/0' ? 180 : 90),
        );
        _activePayloads--;
      }
      payloadRequests.add(path);
      final expired = expireOnce.remove(path);
      if (expired != null) {
        expired();
        return _reply('cdn', [], 403, clock);
      }
      if (unavailablePayloads.contains(path)) {
        return _reply('cdn', [], 503, clock);
      }
      final data = payloads[path];
      return _reply('cdn', data ?? [], data == null ? 404 : 200, clock);
    }
    if (path == '/channels/$_thread/messages') {
      final query = options.uri.queryParameters;
      final before = int.tryParse(query['before'] ?? '') ?? 10000;
      final ids =
          messages.keys.map(int.parse).where((id) => id < before).toList()
            ..sort((a, b) => b.compareTo(a));
      final page = ids
          .take(int.parse(query['limit']!))
          .map((id) => messages['$id']);
      return _reply(
        'listing',
        utf8.encode(jsonEncode(page.toList())),
        200,
        clock,
      );
    }
    if (isMessage) {
      final id = options.uri.pathSegments.last;
      if (rateLimitOnce.remove(id)) {
        return _reply(
          'message',
          utf8.encode('{"retry_after":0.001}'),
          429,
          clock,
        );
      }
      final message = direct404.contains(id) ? null : messages[id];
      return _reply(
        'message',
        utf8.encode(jsonEncode(message ?? {'code': 10008})),
        message == null ? 404 : 200,
        clock,
      );
    }
    if (journal case final server?) {
      final result = await server.request(options);
      return _reply('registry', utf8.encode(jsonEncode(result)), 200, clock);
    }
    fail('Unexpected request to the HTTP fixture.');
  }

  ResponseBody _reply(
    String stage,
    List<int> bytes,
    int status,
    Stopwatch clock,
  ) {
    _responses.add((
      stage: stage,
      bytes: bytes.length,
      us: clock.elapsedMicroseconds,
    ));
    return ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        ..._headers,
        'content-length': ['${bytes.length}'],
        if (stage == 'cdn') 'content-type': ['application/octet-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
