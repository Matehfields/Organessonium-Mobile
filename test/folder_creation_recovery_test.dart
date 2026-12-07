import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/l10n/app_strings.dart';
import 'package:organessonium/src/models/app_failure.dart';
import 'package:organessonium/src/models/folder_index.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/crypto/serial_metadata_transport.dart';
import 'package:organessonium/src/services/debug_log_service.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/storage/shared_storage_local_store.dart';
import 'package:organessonium/src/ui/files/folder_destination_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/shared_storage_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final route in [
    'channels/20/threads',
    'channels/50/messages',
    'channels/30/messages',
    'channels/100/messages',
  ]) {
    test(
      'accepted $route with lost response publishes exactly one folder after restart',
      () async {
        final server = _FolderServer(route)..channel('50', type: 0);
        addTearDown(() {
          server.dio.close();
          server.cdn.close();
        });
        SharedStorageLocalStore store = MemorySharedStore();
        SqliteSharedStorageLocalStore? disk;
        Directory? directory;
        if (route.endsWith('/threads')) {
          sqfliteFfiInit();
          databaseFactory = databaseFactoryFfiNoIsolate;
          directory = await Directory.systemTemp.createTemp('folder-recovery-');
          disk = SqliteSharedStorageLocalStore(directory: directory);
          store = disk;
          addTearDown(() async {
            await disk!.close();
            await directory!.delete(recursive: true);
          });
        }
        final first = server.storage(store);
        final draft = OrganessoniumFile.folder('Câmera e férias', '/');

        await expectLater(first.createFolder(draft), throwsA(_creationPending));
        expect(server.lostResponse, isTrue);
        expect(
          server.calls.where((call) => call == ('POST', '/$route')),
          hasLength(1),
        );

        final firstThread = server.channels.values.singleWhere(
          (channel) => channel['parent_id'] == '20',
        );
        if (disk != null) {
          (firstThread['thread_metadata'] as Map)['archived'] = true;
          await disk.close();
          disk = SqliteSharedStorageLocalStore(directory: directory);
          store = disk;
        }
        final restarted = server.storage(store);
        await restarted.recoverPendingFolderCreations(shouldYield: () => false);
        final saved = await restarted.createFolder(draft);
        final reader = server.storage(MemorySharedStore());
        final index = await reader.loadFolderIndex();
        final mapping = index[draft.id]!;
        final entries = await reader.loadFolderEntries(folderId: 'root');
        expect(entries.single.namesMessageId, saved.namesMessageId);
        expect(entries.single.name, draft.name);
        expect(entries.single.threadId, mapping.threadId);
        final bytes = await reader.downloadSerial(
          draft.id,
          expectedSha256: mapping.serialSha256,
        );
        final serial = await SerialMetadataTransport(
          server.codec,
        ).decodeFolder(bytes!);
        expect(serial.kind, FolderSerialKind.folder);
        expect(serial.folderId, draft.id);
        expect(serial.children, isEmpty);

        expect(server.calls.where((call) => call.$1 == 'POST'), hasLength(4));
        expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
        expect(
          server.channels.values.where(
            (channel) => channel['parent_id'] == '20',
          ),
          hasLength(1),
        );
        expect(server.messages['50'], hasLength(1));
      },
    );
  }

  test(
    'denied readback preserves the draft until retry and does not publish an incomplete folder',
    () async {
      final server = _FolderServer('channels/50/messages')
        ..channel('50', type: 0);
      addTearDown(() {
        server.dio.close();
        server.cdn.close();
      });
      final store = MemorySharedStore();
      final first = server.storage(store);
      final draft = OrganessoniumFile.folder('Relatórios', '/');
      await expectLater(first.createFolder(draft), throwsA(_creationPending));

      server.getFailure = 403;
      server.getFailureChannel = '50';
      final restarted = server.storage(store);
      final retry = OrganessoniumFile.folder(draft.name, '/');
      await expectLater(
        restarted.createFolder(retry),
        throwsA(_creationPending),
      );
      expect(server.messages['100'], isEmpty);
      expect(server.calls.where((call) => call.$1 == 'POST'), hasLength(2));
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);

      server.getFailure = null;
      expect((await restarted.createFolder(retry)).id, draft.id);
      expect(server.messages['100'], hasLength(1));
      expect(server.calls.where((call) => call.$1 == 'POST'), hasLength(4));
    },
  );

  test(
    'legacy manifest write resumes without converting it or changing sibling records',
    () async {
      final server = _FolderServer('channels/30/messages/900', method: 'PATCH')
        ..channel('50', type: 0);
      addTearDown(() {
        server.dio.close();
        server.cdn.close();
      });
      server.messages['30']!.clear();
      server.add('30', {
        'schemaVersion': 1,
        'entryType': 'folderIndex',
        'futureField': {'keep': true},
        'folders': [
          {'folderId': 'root', 'threadId': '100'},
          {'folderId': 'archive', 'threadId': '103', 'extension': 'preserve'},
        ],
      }, id: '900');
      final store = MemorySharedStore();
      final first = server.storage(store);
      final folder = OrganessoniumFile.folder('Legado', '/');
      await expectLater(first.createFolder(folder), throwsA(_creationPending));
      final restarted = server.storage(store);
      await restarted.recoverPendingFolderCreations(shouldYield: () => false);
      final reader = server.storage(MemorySharedStore());
      final index = await reader.loadFolderIndex();
      expect(
        (await reader.loadFolderEntries(folderId: 'root')).single.id,
        folder.id,
      );
      expect(index['archive']!.threadId, '103');
      expect(index[folder.id]!.serialMessageId, isNotEmpty);
      final message = server.messages['30']!.values.single;
      final manifest = await server.decode(message);
      expect(FolderIndexManifest.fromJson(manifest!)[folder.id], isNotNull);
      expect(manifest['futureField'], {'keep': true});
      expect((manifest['folders'] as List)[1]['extension'], 'preserve');
      expect(
        server.calls.where(
          (call) => call == ('PATCH', '/channels/30/messages/900'),
        ),
        hasLength(1),
      );
      expect(server.calls.where((call) => call.$1 == 'DELETE'), isEmpty);
    },
  );

  test(
    'AppState exposes the confirmed folder while the parent refresh is blocked',
    () async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const photos = MethodChannel('com.fluttercandies/photo_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final directory = await Directory.systemTemp.createTemp('folder-state-');
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      messenger.setMockMethodCallHandler(photos, (_) async => null);
      final server = SharedStorageServer()..channel('50', type: 0);
      final service = server.storage(MemorySharedStore());
      final state = AppState(discord: service, settings: service.settings);
      final listing = Completer<void>(), unblock = Completer<void>();
      server.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.method == 'GET' &&
                request.uri.path == '/channels/100/messages' &&
                !listing.isCompleted) {
              listing.complete();
              await unblock.future;
            }
            handler.next(request);
          },
        ),
      );
      try {
        final saved = await state
            .createFolder('Câmera e férias')
            .timeout(const Duration(seconds: 5));
        await listing.future.timeout(const Duration(seconds: 5));
        expect(state.files.single.id, saved.id);
        expect(state.files.single.name, 'Câmera e férias');
        expect(unblock.isCompleted, isFalse);
      } finally {
        state.dispose();
        unblock.complete();
        await Future<void>.delayed(Duration.zero);
        await DebugLogService.instance.flush();
        server.dio.close();
        server.cdn.close();
        final db = File('${directory.path}/organessonium.db');
        if (await db.exists()) await (await openDatabase(db.path)).close();
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(photos, null);
        await directory.delete(recursive: true);
      }
    },
  );

  testWidgets('destination creates a visible folder after the dialog closes', (
    tester,
  ) async {
    final state = _FolderDestinationState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const FolderDestinationScreen(
            action: FolderDestinationAction.upload,
            entries: [],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Câmera e férias');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Câmera e férias'), findsOneWidget);
  });
}

final _creationPending = isA<LocalizedStateError>().having(
  (error) => error.failure.code,
  'failure code',
  AppFailureCode.discordFolderCreationPending,
);

class _FolderDestinationState extends AppState {
  List<OrganessoniumFile> _created = const [];

  @override
  List<OrganessoniumFile> get files => _created;

  @override
  Future<OrganessoniumFile> createFolderAt(
    String name, {
    required String parentPath,
    required String parentFolderId,
  }) async {
    final folder = OrganessoniumFile.folder(
      name,
      parentPath,
      parentFolderId: parentFolderId,
    );
    _created = [folder];
    notifyListeners();
    return folder;
  }
}

class _FolderServer extends SharedStorageServer {
  _FolderServer(this.routeToInterrupt, {this.method = 'POST'});

  final String routeToInterrupt;
  final String method;
  bool lostResponse = false;

  @override
  Future<dynamic> request(RequestOptions options) async {
    final result = await super.request(options);
    if (!lostResponse &&
        options.method == method &&
        options.uri.path == '/$routeToInterrupt') {
      lostResponse = true;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    }
    return result;
  }
}
