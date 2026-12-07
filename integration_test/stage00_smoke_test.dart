import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/ui/preview/preview_screen.dart';
import 'package:organessonium/src/ui/splash/splash_screen.dart';
import 'package:organessonium/src/ui/widgets/empty_state.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:video_player/video_player.dart';

import '../tool/stage00_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  if (const bool.fromEnvironment('STAGE00_EXPORT_FIXTURE')) {
    testWidgets('exports a large verified file through the Android channel', (
      tester,
    ) async {
      final package = await PackageInfo.fromPlatform();
      expect(package.packageName, 'com.matehfields.organessonium.stage00');
      final directory = await Directory.systemTemp.createTemp(
        'stage00_export_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = File('${directory.path}/fixture.bin');
      final block = Uint8List.fromList(
        List.generate(1024 * 1024, (i) => i % 251),
      );
      final writer = await source.open(mode: FileMode.write);
      try {
        for (var i = 0; i < 64; i++) {
          await writer.writeFrom(block);
        }
      } finally {
        await writer.close();
      }
      const downloads = MethodChannel('organessonium/downloads');
      final name = 'stage00_${DateTime.now().microsecondsSinceEpoch}.bin';
      final target = await downloads.invokeMethod<String>('saveToDownloads', {
        'sourcePath': source.path,
        'fileName': name,
        'mimeType': 'application/octet-stream',
        'relativePath': 'Stage00',
      });
      expect(target, endsWith('/Stage00/$name'));
      final exported = File(target!);
      addTearDown(exported.delete);
      expect(await exported.length(), 64 * 1024 * 1024);
      expect(
        await sha256.bind(exported.openRead()).first,
        await sha256.bind(source.openRead()).first,
      );
    });
    return;
  }

  testWidgets('opens the sample library, drawer, folder and transfer tab', (
    tester,
  ) async {
    if (Platform.isAndroid) {
      final package = await PackageInfo.fromPlatform();
      expect(package.packageName, 'com.matehfields.organessonium.stage00');
    }
    const emptyTransfers = bool.fromEnvironment('STAGE00_EMPTY_TRANSFERS');
    final state = Stage00Fixture(
      fileCount: 50,
      simultaneousTransfers: !emptyTransfers,
      transferTick: null,
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(notifier: state, child: const OrganessoniumApp()),
    );
    expect(find.byType(SplashScreen), findsOneWidget);
    state.showHome();
    await tester.pumpAndSettle();

    expect(find.text('Imagem 00049.png'), findsOneWidget);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Biblioteca'), findsOneWidget);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pasta de teste'));
    await tester.pumpAndSettle();
    expect(find.text('Imagem da pasta.png'), findsOneWidget);
    await tester.tap(find.text('Transferências').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    if (emptyTransfers) {
      expect(find.text('Nenhuma transferência').hitTestable(), findsOneWidget);
      final artwork = find
          .descendant(
            of: find.byType(IllustratedEmptyState).hitTestable(),
            matching: find.byType(Image),
          )
          .hitTestable();
      expect(artwork, findsOneWidget);
      final provider = tester.widget<Image>(artwork).image as ResizeImage;
      expect(
        provider.imageProvider,
        const AssetImage('assets/images/empty_transfers.png'),
      );
      final ratio = tester.view.devicePixelRatio;
      expect(provider.height, (220 * ratio).ceil());
    } else {
      expect(find.text('Envio de teste').hitTestable(), findsOneWidget);
    }
    expect(find.text('Imagem da pasta.png').hitTestable(), findsNothing);
    await tester.tap(find.text('Arquivos').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Imagem da pasta.png').hitTestable(), findsOneWidget);

    state.showLibrary(0);
    await tester.pumpAndSettle();
    expect(find.text('Um lugar para os seus arquivos'), findsOneWidget);
  });

  const clip = String.fromEnvironment('STAGE00_VIDEO_FIXTURE');
  if (clip.isNotEmpty) {
    testWidgets('plays and scrubs a local video in the preview screen', (
      tester,
    ) async {
      final package = await PackageInfo.fromPlatform();
      expect(package.packageName, 'com.matehfields.organessonium.stage00');
      final directory = await Directory.systemTemp.createTemp('stage00_video_');
      addTearDown(() => directory.delete(recursive: true));
      final bytes = base64Decode(clip);
      final video = await File(
        '${directory.path}/fixture.mp4',
      ).writeAsBytes(bytes);
      final state = Stage00Fixture(fileCount: 0)..showHome();
      addTearDown(state.dispose);
      final file = OrganessoniumFile(
        id: 'mock_fixture_video',
        name: 'fixture.mp4',
        threadId: 'mock_fixture_payload',
        namesMessageId: '',
        path: '/',
        type: OrganessoniumEntryType.file,
        mimeType: 'video/mp4',
        sizeBytes: bytes.length,
        uploadedAt: DateTime.utc(2026),
        cacheLocalPath: video.path,
      );
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(home: PreviewScreen(file: file, readOnly: true)),
        ),
      );
      final player = find.byType(VideoPlayer);
      for (
        var attempt = 0;
        attempt < 60 && player.evaluate().isEmpty;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player, findsOneWidget);
      final controller = tester.widget<VideoPlayer>(player).controller;
      expect(controller.value.isInitialized, isTrue);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.value.isPlaying, isTrue);
      expect(await controller.position, greaterThan(Duration.zero));

      final progress = tester.getRect(find.byType(VideoProgressIndicator));
      await tester.tapAt(
        Offset(progress.left + progress.width * .65, progress.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        await controller.position,
        greaterThan(const Duration(seconds: 1)),
      );
      await controller.pause();
      expect(controller.value.isPlaying, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
