import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/discord_storage_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/preview/preview_image_return.dart';
import 'package:organessonium/src/ui/preview/preview_screen.dart';
import 'package:organessonium/src/ui/widgets/file_item_card.dart';
import 'package:organessonium/src/ui/widgets/file_item_tile.dart';

class _LocalPreviewState extends AppState {
  _LocalPreviewState(this.imagePath);
  final String imagePath;
  Future<void>? pendingImage;

  @override
  Future<String> ensurePreviewCached(
    OrganessoniumFile file, {
    TransferProgress? onProgress,
    CancelToken? cancelToken,
    int? maxDownloadBytes,
  }) async {
    await pendingImage;
    return imagePath;
  }

  @override
  Future<void> releasePreview(
    OrganessoniumFile file,
    String? path, {
    bool force = false,
  }) async {}
}

void main() {
  testWidgets('mouse zoom and rounded image return preserve the source card', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('image_zoom_');
    final path = '${dir.path}/portrait.png';
    File(path).writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAABIAAAAgCAIAAACQHr+mAAAACXBIWXMAAAABAAAAAQBPJcTWAAAAH0lEQVR4nGP8y0AOYCFL16i2UW2j2ka1jWob1UYnbQCC2wF7OHfV2gAAAABJRU5ErkJggg==',
      ),
    );
    final state = _LocalPreviewState(path);
    final file = OrganessoniumFile(
      id: 'local',
      name: 'A portrait with a long filename.png',
      threadId: '',
      namesMessageId: '',
      path: '/',
      type: OrganessoniumEntryType.file,
      sizeBytes: 1,
      uploadedAt: DateTime(2026),
      mimeType: 'image/png',
    );
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          Navigator.of(context).push(previewRoute(file: file)),
                      child: const Text('Abrir prévia'),
                    ),
                  ),
                ),
                Positioned(
                  left: 24,
                  top: 186,
                  width: 160,
                  height: 146,
                  child: Builder(
                    builder: (context) => FileItemCard(
                      file: file,
                      onOpen: () =>
                          Navigator.of(context).push(previewRoute(file: file)),
                      onMore: () {},
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future<PhotoViewControllerBase<PhotoViewControllerValue>>
    openImage() async {
      await tester.tap(find.text('Abrir prévia'));
      final photo = find.byType(PhotoView);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 65));
        if (photo.evaluate().isNotEmpty) {
          final controller = tester.widget<PhotoView>(photo).controller!;
          if (controller.scale != null) return controller;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      throw TestFailure('Preview image did not finish loading');
    }

    final controller = await openImage();
    await tester.pumpAndSettle();
    final base = controller.scale!;
    await tester.tap(find.byTooltip('Zoom in'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base * 1.5, 0.001));
    await tester.tap(find.byTooltip('Zoom out'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    const cursor = Offset(110, 250);
    const viewportCenter = Offset(180, 320);
    final originalImagePoint = (cursor - viewportCenter) / base;
    void wheel(
      double dy, {
      Offset position = cursor,
      PointerDeviceKind kind = PointerDeviceKind.mouse,
    }) => tester.binding.handlePointerEvent(
      PointerScrollEvent(
        kind: kind,
        position: position,
        scrollDelta: Offset(0, dy),
      ),
    );
    wheel(-48);
    await tester.pumpAndSettle();
    expect(controller.scale!, greaterThan(base));
    final anchoredPoint =
        (cursor - viewportCenter - controller.position) / controller.scale!;
    expect(anchoredPoint.dx, closeTo(originalImagePoint.dx, 0.01));
    expect(anchoredPoint.dy, closeTo(originalImagePoint.dy, 0.01));
    wheel(48);
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    expect(controller.position, Offset.zero);
    const toolbarPointer = Offset(180, 24);
    wheel(-48, position: toolbarPointer);
    await tester.pumpAndSettle();
    expect(controller.scale!, greaterThan(base));
    wheel(48, position: toolbarPointer);
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    wheel(-48, kind: PointerDeviceKind.unknown);
    await tester.pumpAndSettle();
    expect(controller.scale!, greaterThan(base));
    wheel(48, kind: PointerDeviceKind.unknown);
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    await tester.tapAt(const Offset(180, 320));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(180, 320));
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base * 1.5, 0.001));
    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<NeverScrollableScrollPhysics>(),
    );
    await tester.timedDragFrom(
      const Offset(180, 200),
      const Offset(0, 260),
      const Duration(milliseconds: 480),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PreviewScreen), findsOneWidget);
    final first = await tester.startGesture(const Offset(100, 320), pointer: 1);
    final second = await tester.startGesture(
      const Offset(260, 320),
      pointer: 2,
    );
    await tester.pump();
    await first.moveTo(const Offset(120, 320));
    await second.moveTo(const Offset(240, 320));
    await tester.pump();
    await first.moveTo(const Offset(170, 320));
    await second.moveTo(const Offset(190, 320));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isNot(isA<NeverScrollableScrollPhysics>()),
    );
    // Zoom stays relative to the contained image after resizing the viewport.
    await tester.binding.setSurfaceSize(const Size(360, 800));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(180, 400));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(180, 400));
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base * 1.5, 0.001));
    await tester.tapAt(const Offset(180, 400));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(180, 400));
    await tester.pumpAndSettle();
    expect(controller.scale, closeTo(base, 0.001));
    final page = find.byType(PageView);
    final center = tester.getCenter(page);
    final preview = tester.state(find.byType(PhotoView));
    final toolbar = find.byIcon(Icons.arrow_back);
    final toolbarTop = tester.getTopLeft(toolbar).dy;
    final flight = find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint && widget.painter is PreviewImageFlightPainter,
    );
    PreviewImageFlightPainter imageFlight() =>
        tester.widget<CustomPaint>(flight).painter!
            as PreviewImageFlightPainter;
    final target = find.byType(PreviewCardTarget, skipOffstage: false);
    final media = find.descendant(
      of: target,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is PreviewCardPart &&
            widget.kind == PreviewCardPartKind.media,
      ),
    );
    final targetOpacity = find
        .descendant(
          of: target,
          matching: find.byType(Opacity, skipOffstage: false),
          skipOffstage: false,
        )
        .first;
    final shortPull = await tester.startGesture(center);
    await shortPull.moveBy(const Offset(0, 26));
    await tester.pump();
    await shortPull.moveBy(const Offset(0, 35));
    await tester.pump();
    expect(imageFlight().geometry.clip.center.dy, greaterThan(center.dy));
    expect(tester.getTopLeft(toolbar).dy, toolbarTop);
    expect(
      imageFlight().card!.bounds.contains(imageFlight().card!.title.center),
      isTrue,
    );
    expect(tester.widget<Opacity>(targetOpacity).opacity, 0);
    expect(find.text('Abrir prévia'), findsOneWidget);
    expect(tester.state(find.byType(PhotoView)), same(preview));
    await shortPull.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(page), center);
    expect(find.byType(PreviewScreen), findsOneWidget);
    expect(tester.widget<Opacity>(targetOpacity).opacity, 1);
    expect(flight, findsNothing);

    final longPull = await tester.startGesture(center);
    await longPull.moveBy(const Offset(0, 26));
    await tester.pump();
    await longPull.moveBy(const Offset(0, 244));
    await tester.pump();
    final from = imageFlight().geometry.clip;
    final destination = tester.getRect(target);
    final mediaDestination = tester.getRect(media);
    final titleDestination = tester.getRect(
      find.descendant(of: target, matching: find.text(file.name)),
    );
    await longPull.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    final firstFrame = imageFlight().card!;
    final firstImage = imageFlight().geometry.clip;
    await tester.pump(const Duration(milliseconds: 55));
    final frame = imageFlight().card!;
    final landing = imageFlight().geometry;
    final titleGap = titleDestination.top - mediaDestination.top;
    expect(firstFrame.title.top - firstImage.top, closeTo(titleGap, 0.01));
    expect(frame.title.top - landing.clip.top, closeTo(titleGap, 0.01));
    expect(tester.getTopLeft(toolbar).dy, toolbarTop);
    expect(
      (frame.title.center - titleDestination.center).distance,
      lessThan((firstFrame.title.center - titleDestination.center).distance),
    );
    expect(
      (frame.bounds.center - destination.center).distance,
      lessThan((firstFrame.bounds.center - destination.center).distance),
    );
    expect(
      (landing.clip.center - mediaDestination.center).distance,
      lessThan((from.center - mediaDestination.center).distance),
    );
    expect(landing.radius, greaterThan(0));
    expect(tester.widget<Opacity>(targetOpacity).opacity, 0);
    await tester.pumpAndSettle();
    expect(find.byType(PreviewScreen), findsNothing);
    expect(find.text('Abrir prévia'), findsOneWidget);
    expect(tester.getRect(target), destination);
    expect(tester.widget<Opacity>(targetOpacity).opacity, 1);

    for (final systemBack in [false, true]) {
      await openImage();
      await tester.pumpAndSettle();
      expect(find.byType(PhotoView), findsOneWidget);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(toolbar);
      }
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(flight, findsOneWidget);
      expect(tester.widget<Opacity>(targetOpacity).opacity, 0);
      final midFlight = imageFlight().geometry;
      expect(
        imageFlight().card!.title.top - midFlight.clip.top,
        closeTo(titleGap, 0.01),
      );
      expect(tester.getTopLeft(toolbar).dy, toolbarTop);
      expect(midFlight.radius, greaterThan(0));
      expect(midFlight.clip.center.dy, lessThan(center.dy));
      await tester.pumpAndSettle();
      expect(find.byType(PreviewScreen), findsNothing);
      expect(tester.widget<Opacity>(targetOpacity).opacity, 1);
    }

    // Close during the opening transition with the full image still pending.
    final loading = Completer<void>();
    state.pendingImage = loading.future;
    await tester.tap(find.text('Abrir prévia'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(find.byType(PhotoView), findsNothing);
    final quickPull = await tester.startGesture(center);
    await quickPull.moveBy(const Offset(0, 30));
    await tester.pump();
    await quickPull.moveBy(const Offset(0, 210));
    await tester.pump();
    expect(flight, findsOneWidget);
    expect(tester.widget<Opacity>(targetOpacity).opacity, 0);
    await quickPull.up();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      (imageFlight().geometry.clip.center - mediaDestination.center).distance,
      lessThan(48),
    );
    expect(
      imageFlight().card!.title.top - imageFlight().geometry.clip.top,
      closeTo(titleGap, 0.01),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewScreen), findsNothing);
    expect(tester.widget<Opacity>(targetOpacity).opacity, 1);
    loading.complete();
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    dir.deleteSync(recursive: true);
  });

  testWidgets(
    'file icons return to the list and reduced motion fades in place',
    (tester) async {
      final state = _LocalPreviewState('');
      final file = OrganessoniumFile(
        id: 'archive',
        name: 'archive.zip',
        threadId: '',
        namesMessageId: '',
        path: '/',
        type: OrganessoniumEntryType.file,
        sizeBytes: 42,
        chunkCount: 1,
        uploadedAt: DateTime(2026),
        mimeType: 'application/zip',
      );
      final flight = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter is PreviewImageFlightPainter,
      );
      for (final reduced in [false, true]) {
        await tester.pumpWidget(
          AppScope(
            notifier: state,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduced),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => FileItemTile(
                    file: file,
                    onOpen: () =>
                        Navigator.of(context).push(previewRoute(file: file)),
                    onMore: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        final source = find.byType(PreviewCardTarget);
        final destination = tester.getRect(source);
        await tester.tap(find.text(file.name));
        await tester.pumpAndSettle();
        final page = find.byType(PageView);
        final center = tester.getCenter(page);
        await tester.timedDragFrom(
          center,
          const Offset(0, 220),
          const Duration(milliseconds: 100),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(Duration(milliseconds: reduced ? 45 : 180));
        if (reduced) {
          expect(flight, findsNothing);
          expect(tester.getCenter(page), center);
          final opacityWidgets = tester.widgetList<Opacity>(
            find.ancestor(of: page, matching: find.byType(Opacity)),
          );
          expect(
            opacityWidgets.any((o) => o.opacity > 0 && o.opacity < 1),
            isTrue,
          );
        } else {
          final painter =
              tester.widget<CustomPaint>(flight).painter!
                  as PreviewImageFlightPainter;
          expect(painter.geometry.clip.overlaps(destination), isTrue);
          expect(painter.card!.bounds.overlaps(destination), isTrue);
        }
        await tester.pumpAndSettle();
        expect(find.byType(PreviewScreen), findsNothing);
        expect(tester.getRect(source), destination);
      }
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
}
