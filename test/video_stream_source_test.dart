import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/crypto/encryption_service.dart';
import 'package:organessonium/src/services/video_network_priority.dart';

void main() {
  test(
    'mixed historical chunks use real attachment sizes and renew only the matching URL',
    () async {
      var requests = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests++;
            final id = options.path.split('/').last;
            final size = id == 'a' ? 10 * 1024 * 1024 : 20 * 1024 * 1024;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'id': id,
                  'attachments': [
                    {
                      'filename': '$id.bin',
                      'size': size,
                      'url':
                          'https://cdn.discordapp.com/attachments/$id?version=$requests',
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      final storage = DiscordRestStorageService(const AppSettings(), dio: dio);
      final source = await storage.openVideoStream(
        file: _file(30 * 1024 * 1024),
        lowQuality: false,
      );
      expect(source.chunks.map((c) => c.plaintextBytes), [
        10 * 1024 * 1024,
        20 * 1024 * 1024,
      ]);
      expect(source.length, 30 * 1024 * 1024);
      expect(source.key, isNull);
      expect(requests, 2);
      final url = await storage.refreshVideoChunk(source: source, index: 1);
      expect(url, endsWith('version=3'));
      expect(requests, 3);
      await expectLater(
        storage.openVideoStream(file: _file(1), lowQuality: false),
        throwsFormatException,
      );
    },
  );
  test(
    'v1 original and 480p indexes subtract authenticated envelope overhead',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) => h.resolve(
            Response(
              requestOptions: o,
              statusCode: 200,
              data: {
                'id': o.path.split('/').last,
                'attachments': [
                  {
                    'filename': 'chunk.enc',
                    'size': 170,
                    'url': 'https://cdn.discordapp.com/attachments/chunk',
                  },
                ],
              },
            ),
          ),
        ),
      );
      final storage = DiscordRestStorageService(
        const AppSettings(),
        dio: dio,
        encryptionService: EncryptionService(
          keyResolver: HkdfEncryptionKeyResolver(),
        ),
      );
      final file = _file(200).copyWith(
        encryption: EncryptionMetadata(
          version: 1,
          mode: EncryptionMode.standard,
          salt: base64Url.encode(Uint8List(16)).replaceAll('=', ''),
        ),
        videoPreviewMessageId: 'preview',
      );
      final original = await storage.openVideoStream(
        file: file,
        lowQuality: false,
      );
      expect(original.length, 200);
      expect(original.key!.length, 32);
      expect(original.role, 1);
      final preview = await storage.openVideoStream(
        file: file,
        lowQuality: true,
      );
      expect(preview.length, 100);
      expect(preview.role, 3);
      original.clearKey();
      preview.clearKey();
      expect(original.key, everyElement(0));
    },
  );
  test(
    'full-download cancellation does not cancel the active player',
    () async {
      VideoNetworkPriority.update(1, true);
      final token = CancelToken();
      final waiting = VideoNetworkPriority.wait(token);
      token.cancel();
      await expectLater(waiting, throwsA(isA<DioException>()));
      var started = false;
      final other = VideoNetworkPriority.wait(null).then((_) => started = true);
      await Future<void>.delayed(Duration.zero);
      expect(started, isFalse);
      VideoNetworkPriority.update(1, false);
      await other;
      expect(started, isTrue);
    },
  );

  testWidgets('continuous video buffering cannot starve a download', (
    tester,
  ) async {
    VideoNetworkPriority.update(1, true);
    addTearDown(() => VideoNetworkPriority.update(1, false));
    var started = false;
    final waiting = VideoNetworkPriority.wait(null).then((_) => started = true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(started, isFalse);
    await tester.pump(const Duration(milliseconds: 600));
    await waiting;
    expect(started, isTrue);
  });
}

OrganessoniumFile _file(int size) => OrganessoniumFile(
  id: 'file',
  name: 'test.mp4',
  threadId: 'thread',
  namesMessageId: 'metadata',
  path: '/test.mp4',
  type: OrganessoniumEntryType.file,
  sizeBytes: size,
  uploadedAt: DateTime(2026),
  mimeType: 'video/mp4',
  chunkCount: 2,
  chunkMessageIds: const ['a', 'b'],
);
