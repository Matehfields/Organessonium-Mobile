import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/models/file_sort.dart';
import 'package:organessonium/src/repositories/device_repository.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/state/devices_view_model.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/devices/devices_screen.dart';
import 'package:organessonium/src/ui/favorites/favorites_screen.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';
import 'package:organessonium/src/ui/widgets/empty_state.dart';
import 'package:organessonium/src/ui/widgets/drive_refresh_indicator.dart';

class _RefreshState extends AppState {
  final completion = Completer<void>();
  int refreshCount = 0;

  @override
  Future<void> refreshFiles() {
    refreshCount++;
    return completion.future;
  }
}

class _EmptyDeviceSource implements DeviceMetadataSource {
  final completion = Completer<void>();
  int refreshCount = 0;

  @override
  Future<void> refresh() {
    refreshCount++;
    return completion.future;
  }

  @override
  Future<bool> loadFolder({
    required String folderId,
    required String folderPath,
  }) async => true;

  @override
  bool isFolderLoaded(String folderId) => true;

  @override
  List<OrganessoniumFile> childrenOf(String parentFolderId) => const [];
}

class _FavoritesRefreshState extends AppState {
  _FavoritesRefreshState(this.entries, this.mode);

  final List<OrganessoniumFile> entries;
  final FileViewMode mode;
  final completion = Completer<List<OrganessoniumFile>>();
  int loads = 0;

  @override
  FileViewMode get viewMode => mode;

  @override
  Future<List<OrganessoniumFile>> loadFavoriteSerial({bool refresh = false}) {
    return ++loads == 1 ? Future.value(entries) : completion.future;
  }
}

class _GlowScrollBehavior extends MaterialScrollBehavior {
  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => GlowingOverscrollIndicator(
    axisDirection: details.direction,
    color: Colors.blue,
    child: child,
  );
}

void main() {
  testWidgets('reaching the leading edge requires a new pull to refresh', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DriveRefreshIndicator(
            onRefresh: () async => refreshes++,
            child: ListView.builder(
              controller: controller,
              itemExtent: 48,
              itemCount: 60,
              itemBuilder: (context, index) => Text('Item $index'),
            ),
          ),
        ),
      ),
    );
    const contact = Offset(300, 190);
    controller.jumpTo(96);
    await tester.pump();
    await tester.dragFrom(contact, const Offset(0, 380));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(refreshes, 0);

    final reversal = await tester.startGesture(contact);
    await reversal.moveBy(const Offset(0, -90));
    await tester.pump();
    expect(controller.offset, greaterThan(0));
    await reversal.moveBy(const Offset(0, 440));
    await tester.pump();
    expect(controller.offset, 0);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    await reversal.up();
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    await tester.dragFrom(contact, const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets(
    'refresh hides after five seconds while the index keeps updating',
    (tester) async {
      final completion = Completer<void>();
      var refreshCount = 0;
      var indexUpdated = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: DriveRefreshIndicator(
              onRefresh: () async {
                refreshCount++;
                await completion.future;
                indexUpdated = true;
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [Text('Index')],
              ),
            ),
          ),
        ),
      );
      Future<void> pull() async {
        await tester.drag(find.byType(ListView), const Offset(0, 400));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      await pull();
      expect(refreshCount, 1);
      await tester.pump(const Duration(milliseconds: 4900));
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(indexUpdated, isFalse);
      await pull();
      expect(refreshCount, 1, reason: 'Do not start a second scan in flight.');
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      completion.complete();
      await tester.pump();
      expect(indexUpdated, isTrue);
      await pull();
      expect(refreshCount, 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pull arrow grows linearly from its first visible frame', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var refreshCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: DriveRefreshIndicator(
            onRefresh: () async => refreshCount++,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [Text('Refresh')],
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(const Offset(180, 100));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    final arrowPaint = find.descendant(
      of: find.byType(DriveRefreshIndicator),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.foregroundPainter.runtimeType.toString() ==
                '_PullArrowPainter',
      ),
    );
    void checkPaintedArrow(double fingerDistance) {
      final dynamic painter = tester
          .widget<CustomPaint>(arrowPaint)
          .foregroundPainter;
      final fraction = (fingerDistance / 128).clamp(0.0, 1.0);
      final adjusted = math.max(fraction - 0.4, 0) * 5 / 3;
      expect(
        painter.arcSweep,
        closeTo(adjusted * 0.8 * 2 * math.pi, 0.001),
        reason: 'The arc must expand evenly at $fingerDistance dp of pull.',
      );
      expect(painter.arrowScale, closeTo(adjusted, 0.001));
      expect(
        (painter.arcStart as double) + (painter.arcSweep as double),
        closeTo(-math.pi / 4 + adjusted * 2 * math.pi, 0.001),
      );
    }

    checkPaintedArrow(40);
    for (var distance = 44.0; distance <= 128; distance += 4) {
      await gesture.moveBy(const Offset(0, 4));
      await tester.pump(const Duration(milliseconds: 16));
      checkPaintedArrow(distance);
      if (distance == 64) {
        await tester.runAsync(() async {
          final dynamic painter = tester
              .widget<CustomPaint>(arrowPaint)
              .foregroundPainter;
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..scale(8);
          painter.paint(canvas, const Size(40, 40));
          final picture = recorder.endRecording();
          final image = await picture.toImage(320, 320);
          final pixels = (await image.toByteData())!;
          final angle = (painter.arcStart + painter.arcSweep) as double;
          // Sample the former gap halfway between the arc end and arrow base.
          const gap = RefreshProgressIndicator.defaultStrokeWidth / 4;
          final x = ((20 + 10 * math.cos(angle) - gap * math.sin(angle)) * 8)
              .floor();
          final y = ((20 + 10 * math.sin(angle) + gap * math.cos(angle)) * 8)
              .floor();
          expect(
            pixels.getUint8((y * 320 + x) * 4 + 3),
            greaterThan(200),
            reason: 'The rendered arrow must remain joined to its arc.',
          );
          image.dispose();
          picture.dispose();
        });
      }
    }
    await tester.pump(const Duration(milliseconds: 100));
    checkPaintedArrow(128);
    for (var distance = 124.0; distance >= 40; distance -= 4) {
      await gesture.moveBy(const Offset(0, -4));
      await tester.pump(const Duration(milliseconds: 16));
      checkPaintedArrow(distance);
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(refreshCount, 0);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('empty devices still shows the refresh indicator', (
    tester,
  ) async {
    final state = AppState();
    final source = _EmptyDeviceSource();
    final viewModel = DevicesViewModel(DeviceRepository(source));
    addTearDown(state.dispose);
    addTearDown(viewModel.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: DevicesScreen(viewModel: viewModel)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget);
    expect(find.byType(IllustratedEmptyState), findsOneWidget);
    expect(find.text('Devices'), findsNothing);

    final list = tester.state<ScrollableState>(find.byType(Scrollable));
    final canceled = await tester.startGesture(const Offset(180, 100));
    await canceled.moveBy(const Offset(0, 160));
    await tester.pump();
    await canceled.moveBy(const Offset(0, -240));
    await tester.pump();
    expect(list.position.pixels, 0);
    await canceled.up();
    await tester.pumpAndSettle();
    expect(source.refreshCount, 0);
    expect(find.byType(RefreshProgressIndicator), findsNothing);

    final gesture = await tester.startGesture(const Offset(180, 100));
    await gesture.moveBy(const Offset(0, 600));
    await tester.pump();
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 250));
    expect(source.refreshCount, 1);
    expect(find.byType(IllustratedEmptyState), findsOneWidget);
    source.completion.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('favorites share Files pull for empty, grid and list views', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final folder = OrganessoniumFile(
      id: 'starred-folder',
      name: 'Starred folder',
      threadId: '',
      namesMessageId: '',
      path: '/',
      parentFolderId: 'root',
      type: OrganessoniumEntryType.folder,
      sizeBytes: 0,
      uploadedAt: DateTime(2026),
      favorite: true,
    );
    for (var view = 0; view < 3; view++) {
      final state = _FavoritesRefreshState(
        view == 0 ? [] : [folder],
        view == 2 ? FileViewMode.list : FileViewMode.grid,
      );
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(body: FavoritesScreen(key: ValueKey(view))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Favorites'), findsNothing);
      final visibleContent = view == 0
          ? find.byKey(const ValueKey('favorites-empty'))
          : find.text('Starred folder');
      final beforePull = tester.getTopLeft(visibleContent);
      final gesture = await tester.startGesture(const Offset(180, 100));
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump();
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(
        tester.getCenter(find.byType(RefreshProgressIndicator)).dy,
        closeTo(20, 0.01),
      );
      await gesture.moveBy(const Offset(0, 400));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 250));
      expect(state.loads, 2);
      expect(visibleContent, findsOneWidget);
      expect(tester.getTopLeft(visibleContent), beforePull);
      state.completion.complete(state.entries);
      await tester.pumpAndSettle();
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    }
  });

  testWidgets(
    'short pull cancels and full pull refreshes once until complete',
    (tester) async {
      final state = _RefreshState()..enterDemoMode();
      final selection = FileSelectionController();
      final topBarOffset = ValueNotifier<double>(0);
      addTearDown(state.dispose);
      addTearDown(selection.dispose);
      addTearDown(topBarOffset.dispose);
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: FilesHomeScreen(
                selectionController: selection,
                topContentInset: 64,
                topBarHiddenOffset: topBarOffset,
                onDirectUserScroll: (_) {},
                onEnsureTopBarVisible: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 40));
      await tester.pumpAndSettle();
      expect(state.refreshCount, 0);
      expect(find.byType(RefreshProgressIndicator), findsNothing);

      final gesture = await tester.startGesture(const Offset(180, 250));
      await gesture.moveBy(const Offset(0, 400));
      await tester.pump();
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(
        tester.getCenter(find.byType(RefreshProgressIndicator)).dy,
        lessThan(200),
      );
      expect(state.refreshCount, 0);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(state.refreshCount, 1);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pump(const Duration(milliseconds: 200));
      expect(state.refreshCount, 1);
      state.completion.complete();
      await tester.pumpAndSettle();
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    },
  );

  testWidgets('pull follows the finger independently of viewport height', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final height in [600.0, 1000.0]) {
      final controller = ScrollController();
      final completion = Completer<void>();
      final trailingGlow = <bool>[];
      int refreshCount = 0;
      await tester.binding.setSurfaceSize(Size(360, height));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          scrollBehavior: _GlowScrollBehavior(),
          home: Scaffold(
            body: NotificationListener<OverscrollIndicatorNotification>(
              onNotification: (notification) {
                if (!notification.leading) {
                  trailingGlow.add(notification.accepted);
                }
                return false;
              },
              child: DriveRefreshIndicator(
                key: ValueKey(height),
                onRefresh: () {
                  refreshCount++;
                  return completion.future;
                },
                child: ListView.builder(
                  controller: controller,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemExtent: 80,
                  itemCount: 50,
                  itemBuilder: (_, index) => Text('Item $index'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(const Offset(180, 100));
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump();
      expect(
        tester.getCenter(find.byType(RefreshProgressIndicator)).dy,
        closeTo(20, 0.5),
      );
      expect(controller.offset, 0);
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump();
      var extendedY = tester
          .getCenter(find.byType(RefreshProgressIndicator))
          .dy;
      expect(extendedY, closeTo(56.8, 0.5));
      final arrowPaint = find.descendant(
        of: find.byType(DriveRefreshIndicator),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.foregroundPainter.runtimeType.toString() ==
                  '_PullArrowPainter',
        ),
      );
      double arrowAngle() {
        final transform = tester
            .renderObject<RenderBox>(arrowPaint)
            .getTransformTo(null);
        final dynamic painter = tester
            .widget<CustomPaint>(arrowPaint)
            .foregroundPainter;
        return math.atan2(transform.storage[1], transform.storage[0]) +
            (painter.arcStart as double) +
            (painter.arcSweep as double);
      }

      var previousAngle = arrowAngle();
      var paintedRotation = 0.0;
      void recordRotation() {
        final angle = arrowAngle();
        final delta =
            (angle - previousAngle + math.pi) % (2 * math.pi) - math.pi;
        expect(delta, greaterThanOrEqualTo(-0.001));
        paintedRotation += delta;
        previousAngle = angle;
      }

      await gesture.moveBy(const Offset(0, 160));
      await tester.pump();
      recordRotation();
      expect(paintedRotation, greaterThan(0));
      extendedY = tester.getCenter(find.byType(RefreshProgressIndicator)).dy;
      expect(extendedY, closeTo(82.4, 0.5));
      for (var step = 0; step < 16; step++) {
        final previousY = extendedY;
        await gesture.moveBy(const Offset(0, 80));
        await tester.pump();
        recordRotation();
        extendedY = tester.getCenter(find.byType(RefreshProgressIndicator)).dy;
        expect(extendedY, greaterThan(previousY));
      }
      expect(
        paintedRotation,
        lessThan(2 * math.pi),
        reason: 'A long pull must not add extra turns to the painted arrow.',
      );
      expect(extendedY, lessThan(108));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final returningY = tester
          .getCenter(find.byType(RefreshProgressIndicator))
          .dy;
      expect(returningY, closeTo((44 + extendedY) / 2, 0.5));
      await tester.pump(const Duration(milliseconds: 150));
      expect(refreshCount, 1);
      expect(
        tester.getCenter(find.byType(RefreshProgressIndicator)).dy,
        closeTo(44, 0.5),
      );
      final spinnerPaint = find.descendant(
        of: find.byType(RefreshProgressIndicator),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() ==
                  '_RefreshProgressIndicatorPainter',
        ),
      );
      final spinnerTransform = tester
          .renderObject<RenderBox>(spinnerPaint)
          .getTransformTo(null);
      final dynamic spinner = tester.widget<CustomPaint>(spinnerPaint).painter;
      final spinnerEnd =
          math.atan2(spinnerTransform.storage[1], spinnerTransform.storage[0]) +
          (spinner.arcStart as double) +
          (spinner.arcSweep as double);
      expect(
        (spinnerEnd - previousAngle + math.pi) % (2 * math.pi) - math.pi,
        closeTo(0, 0.001),
        reason: 'Starting refresh must preserve the pull arc endpoint.',
      );
      completion.complete();
      await tester.pumpAndSettle();

      // Retracing a held pull first returns the circle, then scrolls the list.
      final reverse = await tester.startGesture(const Offset(180, 100));
      await reverse.moveBy(const Offset(0, 160));
      await tester.pump();
      await reverse.moveBy(const Offset(0, -80));
      await tester.pump();
      expect(trailingGlow, contains(false));
      expect(trailingGlow, isNot(contains(true)));
      expect(controller.offset, 0);
      expect(
        tester.getCenter(find.byType(RefreshProgressIndicator)).dy,
        closeTo(20, 0.5),
      );
      await reverse.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(controller.offset, closeTo(40, 0.5));
      await reverse.up();
      await tester.pumpAndSettle();
      expect(refreshCount, 1);
      expect(find.byType(RefreshProgressIndicator), findsNothing);

      // Reaching the top from inside the list is ordinary scroll, not refresh.
      final reveal = await tester.startGesture(const Offset(180, 100));
      await reveal.moveBy(const Offset(0, 300));
      await tester.pump();
      expect(controller.offset, 0);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      await reveal.up();
      await tester.pumpAndSettle();
      expect(refreshCount, 1);
      trailingGlow.clear();
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(trailingGlow, contains(true));
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });
}
