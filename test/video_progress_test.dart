import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/repositories/video_progress_repository.dart';
import 'package:organessonium/src/storage/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'SQLite resumes playback after reopening and rejects stale saves after deletion and logout',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final directory = await Directory.systemTemp.createTemp(
        'video_progress_',
      );
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      var database = LocalDatabase();
      try {
        var repository = VideoProgressRepository(database);
        await repository.save(
          'stable-id',
          repository.stamp('stable-id'),
          30,
          100,
        );
        await (await database.database).close();
        database = LocalDatabase();
        repository = VideoProgressRepository(database);
        expect((await repository.load('stable-id'))!.resumeFor(100), 30);
        final deletedStamp = repository.stamp('stable-id');
        await repository.remove('stable-id');
        await repository.save('stable-id', deletedStamp, 50, 100);
        expect(await repository.load('stable-id'), isNull);
        final logoutStamp = repository.stamp('stable-id');
        await repository.save('stable-id', logoutStamp, 40, 100);
        await repository.clearOnLogout();
        await repository.save('stable-id', logoutStamp, 60, 100);
        expect(await repository.load('stable-id'), isNull);
        await repository.save(
          'stable-id',
          repository.stamp('stable-id'),
          96,
          100,
        );
        expect((await repository.load('stable-id'))!.seconds, 0);
      } finally {
        await (await database.database).close();
        messenger.setMockMethodCallHandler(paths, null);
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'watched position survives a compatible duration and completion restarts at zero',
    () {
      final saved = VideoProgressRecord(30, 100, DateTime(2026));
      expect(saved.resumeFor(100), 30);
      expect(saved.resumeFor(104), 30);
      expect(saved.resumeFor(120), 0);
      expect(VideoProgressRecord(95, 100, DateTime(2026)).resumeFor(100), 0);
      expect(VideoProgressRecord(-1, 100, DateTime(2026)).resumeFor(100), 0);
      expect(
        VideoProgressRecord(double.nan, 100, DateTime(2026)).resumeFor(100),
        0,
      );
    },
  );
  test('corrupt local records are ignored', () {
    expect(VideoProgressRecord.parse('invalid'), isNull);
    expect(
      VideoProgressRecord.parse(
        jsonEncode({'seconds': -5, 'duration': 100, 'updatedAt': '2026-10-03'}),
      ),
      isNull,
    );
    expect(
      VideoProgressRecord.parse(
        jsonEncode({'seconds': 4, 'duration': 100, 'updatedAt': '2026-10-03'}),
      )!.resumeFor(100),
      4,
    );
  });
  test('prefetch setting defaults to one, supports zero and is bounded', () {
    expect(AppSettings.fromPreferences({}).videoPrefetchChunks, 1);
    for (final n in [0, 1, 3, 6]) {
      expect(
        AppSettings.fromPreferences(
          AppSettings(videoPrefetchChunks: n).toPreferences(),
        ).videoPrefetchChunks,
        n,
      );
    }
    expect(
      AppSettings.fromPreferences({
        'videoPrefetchChunks': '99',
      }).videoPrefetchChunks,
      6,
    );
    expect(
      AppSettings.fromPreferences({
        'videoPrefetchChunks': '-3',
      }).videoPrefetchChunks,
      0,
    );
  });
}
