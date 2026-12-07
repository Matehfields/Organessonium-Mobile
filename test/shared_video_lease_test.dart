import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/video_stream_source.dart';
import 'package:organessonium/src/services/discord_storage_service.dart';
import 'package:organessonium/src/services/native_video_player_platform.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Delegate extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
}

class _Storage implements VideoStreamingStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final cancelDuringCreation in [false, true]) {
    test(
      'video read lease ends after native disposal, including late creation: $cancelDuringCreation',
      () async {
        final original = VideoPlayerPlatform.instance;
        VideoPlayerPlatform.instance = _Delegate();
        final backend = Completer<Map<String, Object?>>();
        var disposed = false, releases = 0;
        final source = VideoStreamSource(
          fileId: 'file',
          threadId: 'pool',
          mimeType: 'video/mp4',
          key: Uint8List(32),
          chunks: const [
            VideoStreamChunk(
              messageId: 'message',
              attachmentId: 'attachment',
              name: 'video.bin',
              url: 'https://cdn.discordapp.com/test',
              attachmentBytes: 100,
              plaintextBytes: 30,
            ),
          ],
        );
        source.releaseRead = () async {
          expect(disposed, isTrue);
          releases++;
        };
        const channel = MethodChannel('organessonium/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'create') {
                return backend.future;
              }
              if (call.method == 'dispose') {
                disposed = true;
              }
              return null;
            });
        final adapter = NativeVideoPlayerPlatform.install();
        final registration = adapter.register(
          source,
          _Storage(),
          1,
          CancelToken(),
          null,
        );
        try {
          final creating = adapter.createWithOptions(
            VideoCreationOptions(
              viewType: VideoViewType.textureView,
              dataSource: DataSource(
                sourceType: DataSourceType.network,
                uri: registration.uri.toString(),
              ),
            ),
          );
          await Future<void>.delayed(Duration.zero);
          if (cancelDuringCreation) {
            final expectation = expectLater(creating, throwsStateError);
            adapter.unregister(registration);
            expect(releases, 0);
            backend.complete({'playerId': 17, 'textureId': 18});
            await expectation;
            await registration.creationSettled;
          } else {
            backend.complete({'playerId': 17, 'textureId': 18});
            final id = await creating;
            source.clearKey();
            expect(releases, 0);
            await adapter.dispose(id!);
          }
          expect(releases, 1);
          await source.close();
          expect(releases, 1);
        } finally {
          VideoPlayerPlatform.instance = original;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        }
      },
    );
  }
}
