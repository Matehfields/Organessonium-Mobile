import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/media_preview_generator.dart';
import 'package:path/path.dart' as p;

void main() {
  testWidgets(
    'generates an image thumbnail that can be decoded and displayed',
    (tester) async {
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('organessonium_thumbnail_test_'),
      );
      addTearDown(() => directory!.delete(recursive: true));
      final target = File(p.join(directory!.path, 'thumbnail.png'));
      final generated = await tester.runAsync(
        () => MediaPreviewGenerator().writeImageThumbnail(
          source: File('assets/images/logo.png').absolute,
          target: target,
          targetSize: 160,
        ),
      );
      expect(generated?.path, target.path);

      final image = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          await target.readAsBytes(),
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      });
      addTearDown(image!.dispose);
      await tester.pumpWidget(RawImage(image: image));
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, image);
      expect(image.width, 160);
      expect(image.height, 160);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preserves the edges and aspect ratio of photos', (tester) async {
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('thumbnail_fit_');
      addTearDown(() => directory.delete(recursive: true));
      for (final (width, height, expectedWidth, expectedHeight) in [
        (400, 800, 200, 400),
        (800, 400, 400, 200),
        (80, 160, 80, 160),
      ]) {
        final source = File(p.join(directory.path, 'source.png'));
        final target = File(p.join(directory.path, 'thumbnail.png'));
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder)
          ..drawColor(const ui.Color(0xFFFF0000), ui.BlendMode.src);
        canvas.drawRect(
          ui.Rect.fromLTRB(
            width * 0.85,
            height * 0.85,
            width.toDouble(),
            height.toDouble(),
          ),
          ui.Paint()..color = const ui.Color(0xFF0000FF),
        );
        final picture = recorder.endRecording();
        final original = await picture.toImage(width, height);
        try {
          final png = (await original.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          await source.writeAsBytes(png.buffer.asUint8List());
        } finally {
          original.dispose();
          picture.dispose();
        }

        final thumbnail = await MediaPreviewGenerator().writeImageThumbnail(
          source: source,
          target: target,
        );
        final codec = await ui.instantiateImageCodec(
          await thumbnail!.readAsBytes(),
        );
        try {
          final decoded = (await codec.getNextFrame()).image;
          try {
            expect(
              (decoded.width, decoded.height),
              (expectedWidth, expectedHeight),
            );
            final pixels = (await decoded.toByteData())!;
            expect(pixels.getUint32(0), 0xFF0000FF);
            expect(pixels.getUint32(pixels.lengthInBytes - 4), 0x0000FFFF);
          } finally {
            decoded.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
    });
  });
}
