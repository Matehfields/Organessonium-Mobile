import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/backup_queue_item.dart';
import 'package:organessonium/src/models/gallery_backup_settings.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/backup_queue_repository.dart';
import 'package:organessonium/src/services/backup_queue_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:organessonium/src/theme/app_theme.dart';
import 'package:organessonium/src/ui/settings/backup_activity_screen.dart';
import 'package:organessonium/src/ui/settings/gallery_backup_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('backup details show active and waiting files in the same grid', (
    tester,
  ) async {
    final state = _BackupState();
    addTearDown(state.dispose);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const GalleryBackupScreen(),
        ),
      ),
    );
    expect(find.text('Uploading 60/406'), findsOneWidget);
    expect(find.text('photo.jpg'), findsOneWidget);
    expect(find.byIcon(Symbols.cloud_upload_rounded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expand-backup-activities')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BackupActivityScreen), findsOneWidget);
    final activeProgress = find.descendant(
      of: find.byKey(const ValueKey('photo.jpg')),
      matching: find.byType(CircularProgressIndicator),
    );
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('next.mp4'), findsOneWidget);
    expect(tester.widget<CircularProgressIndicator>(activeProgress).value, 0);
    expect(find.byType(GridView), findsOneWidget);
    final cards = tester.renderObjectList<RenderBox>(find.byType(Card));
    expect(cards, hasLength(2));
    expect(cards.first.size.height, greaterThan(cards.first.size.width));
    state.progress = .25;
    state.stage = 'Generating 480p video preview';
    state.notifyListeners();
    await tester.pump();
    expect(find.textContaining('25%'), findsOneWidget);
    expect(tester.widget<CircularProgressIndicator>(activeProgress).value, .25);
    for (final stage in const [
      'Generating thumbnail',
      'Generating 480p video preview',
      'Uploading thumbnail to Discord',
      'Publishing metadata',
    ]) {
      state.stage = stage;
      state.notifyListeners();
      await tester.pump();
      expect(find.text(stage), findsOneWidget);
    }
    state.wait = DateTime.now().add(const Duration(seconds: 5));
    state.notifyListeners();
    await tester.pump();
    expect(find.byIcon(Symbols.schedule_rounded), findsOneWidget);
    expect(find.text('Resuming in 5s'), findsOneWidget);
    state.complete();
    await tester.pumpAndSettle();
    expect(find.text('photo.jpg'), findsNothing);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.byIcon(Symbols.schedule_rounded), findsNothing);
    state.nextActive = true;
    state.notifyListeners();
    await tester.pump();
    expect(find.text('next.mp4'), findsOneWidget);
    expect(find.text('Queued'), findsNothing);
    expect(find.byType(Card), findsOneWidget);
    state.nextActive = false;
    state.running = false;
    state.notifyListeners();
    await tester.pump();
    expect(find.text('Queued'), findsOneWidget);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('61'), findsOneWidget);
    expect(find.text('345'), findsOneWidget);
    expect(find.text('Publishing metadata'), findsNothing);
    for (final (label, name) in [
      ('Uploaded', 'photo.jpg'),
      ('Pending', 'next.mp4'),
      ('Failed', 'failed.jpg'),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
      expect(
        find.descendant(of: find.byType(GridView), matching: find.text(name)),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    state.enabled = false;
    state.notifyListeners();
    await tester.pump();
    expect(find.byIcon(Symbols.cloud_off_rounded), findsOneWidget);
    expect(find.text('Disabled'), findsOneWidget);
    state.enabled = true;
    state.notifyListeners();
    await tester.pump();
    expect(find.byIcon(Symbols.cloud_upload_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabling backup clears the saved queue and visible counters', (
    tester,
  ) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('backup-reset-'),
    ))!;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => directory.path);
    final database = LocalDatabase();
    final queue = BackupQueueRepository(database);
    final state = AppState();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
      await (await database.database).close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      await directory.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await queue.upsertAll([
        for (final status in [
          BackupQueueStatus.uploaded,
          BackupQueueStatus.queued,
          BackupQueueStatus.failed,
        ])
          BackupQueueItem(
            id: status.name,
            mediaId: status.name,
            fileName: '${status.name}.jpg',
            mimeType: 'image/jpeg',
            mediaType: 'image',
            sizeBytes: 100,
            createdAt: DateTime(2026),
            modifiedAt: DateTime(2026),
            albumId: 'camera',
            status: status,
          ),
      ]);
      await state.updateGalleryBackupSettings(
        GalleryBackupSettings(
          enabled: true,
          disclosureAccepted: true,
          selectedAlbumIds: const ['camera'],
          lastScanAt: DateTime(2026),
        ),
      );
    });
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const GalleryBackupScreen(),
        ),
      ),
    );
    expect(find.text('1'), findsNWidgets(3));
    await tester.runAsync(
      () => state.updateGalleryBackupSettings(
        state.galleryBackupSettings.copyWith(enabled: false),
      ),
    );
    await tester.pump();
    expect(find.text('0'), findsNWidgets(3));
    expect(find.byIcon(Symbols.cloud_off_rounded), findsOneWidget);
    expect(state.galleryBackupSettings.lastScanAt, isNull);
    expect(state.galleryBackupSettings.disclosureAccepted, isTrue);
    expect(state.galleryBackupSettings.selectedAlbumIds, ['camera']);
    expect(await tester.runAsync(queue.list), isEmpty);
    await tester.tap(find.byKey(const ValueKey('expand-backup-activities')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackupActivityScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BackupActivityScreen),
        matching: find.byType(GridView),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}

class _BackupState extends AppState {
  bool enabled = true;
  bool running = true;
  int revision = 0;
  bool done = false;
  bool nextActive = false;
  double progress = 0;
  DateTime? wait;
  String stage = 'Generating thumbnail';

  @override
  GalleryBackupSettings get galleryBackupSettings =>
      GalleryBackupSettings(enabled: enabled, disclosureAccepted: true);
  @override
  bool get backupRunning => running;
  @override
  BackupRunState get backupRunState => BackupRunState.uploading;
  @override
  int get backupPosition => 60;
  @override
  int get backupTotal => 406;
  @override
  double get backupProgress => .5;
  @override
  String get backupMessage => 'photo.jpg';
  @override
  BackupQueueSummary get backupSummary =>
      BackupQueueSummary(uploaded: done ? 61 : 60, pending: done ? 345 : 346);
  @override
  int get backupQueueRevision => revision;
  @override
  List<BackupQueueItem> get activeBackupItems => [
    if (!done) _item('photo.jpg', BackupQueueStatus.uploading),
    if (nextActive) _item('next.mp4', BackupQueueStatus.uploading),
  ];
  @override
  Future<List<BackupQueueItem>> backupQueueItems({
    Set<BackupQueueStatus>? statuses,
  }) async => [
    _item(
      'photo.jpg',
      done ? BackupQueueStatus.uploaded : BackupQueueStatus.uploading,
    ),
    _item('next.mp4', BackupQueueStatus.queued),
    _item('failed.jpg', BackupQueueStatus.failed),
  ];
  @override
  BackupQueueItem liveBackupItem(BackupQueueItem item) =>
      item.id == 'photo.jpg' && !done
      ? item.copyWith(retryAt: wait, stageMessage: stage)
      : item;
  @override
  Future<OrganessoniumFile?> uploadedBackupFile(BackupQueueItem item) async =>
      null;

  void complete() {
    done = true;
    wait = null;
    revision++;
    notifyListeners();
  }

  BackupQueueItem _item(String name, BackupQueueStatus status) =>
      BackupQueueItem(
        id: name,
        mediaId: name,
        fileName: name,
        mimeType: 'image/jpeg',
        mediaType: 'image',
        sizeBytes: 100,
        createdAt: DateTime(2026),
        modifiedAt: DateTime(2026),
        status: status,
        progress: progress,
      );
}
