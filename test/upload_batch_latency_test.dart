import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/repositories/transfer_state_repository.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/transfer_concurrency_gate.dart';
import 'package:organessonium/src/services/transfer_manager.dart';

import 'support/shared_storage_server.dart';

const _baseline = bool.fromEnvironment('STAGE07_BASELINE');
const _benchmark = bool.fromEnvironment('STAGE07_BENCHMARK');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  test('ten small originals share one payload with one upload slot', () async {
    final directory = await Directory.systemTemp.createTemp('small-uploads-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    final server = SharedStorageServer();
    addTearDown(() async {
      server.dio.close();
      server.cdn.close();
      messenger.setMockMethodCallHandler(paths, null);
      await directory.delete(recursive: true);
    });
    server.add('100', {
      'schemaVersion': 2,
      'entryType': 'folderIndexHeader',
      'folderId': 'root',
      'parentFolderId': 'root',
      'name': 'root',
    }, id: '100');
    server.add('101', {
      'schemaVersion': 2,
      'entryType': 'folderIndexHeader',
      'folderId': 'storage-v2',
      'parentFolderId': 'root',
      'name': 'storage-v2',
    }, id: '101');
    final storage = server.storage(MemorySharedStore());
    final manager = TransferManager(TransferStateRepository());
    final jobs = <Future<void> Function()>[];
    final messages = <String>{};
    final attachments = <String>{};
    for (var i = 0; i < 10; i++) {
      final id = 'small-$i';
      final file = await File('${directory.path}/$id.bin').writeAsBytes([i]);
      await manager.createUpload(
        transferId: id,
        file: file,
        targetFolderId: 'root',
      );
      jobs.add(() async {
        final recorder = manager.uploadRecorder(id);
        expect(
          await storage.joinSmallFileBatch(
            file: file,
            recorder: recorder,
            publishMetadata: true,
          ),
          isTrue,
        );
        final uploaded = await storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: recorder,
        );
        messages.add(uploaded.chunkRefs!.single.messageId);
        attachments.add(uploaded.chunkRefs!.single.attachmentId);
        expect(uploaded.storage?.isShared, isTrue);
        expect(uploaded.namesMessageId, isNotEmpty);
      });
    }
    final gate = TransferConcurrencyGate(maxConcurrent: 1);
    await storage.withSmallFileBatch(
      jobs,
      concurrency: gate,
      slotWait: const Duration(seconds: 5),
    );
    expect(server.batches.map((batch) => batch.length), [10]);
    expect(messages, hasLength(1));
    expect(attachments, hasLength(10));
    expect(gate.activeCount, 0);
  });

  for (final (blocked, olderCatalog, label) in [
    (false, false, 'one producer'),
    (true, false, 'blocked peer'),
    (false, true, 'catalog outside the replay page'),
  ]) {
    test('partial batch with $label', () async {
      final directory = await Directory.systemTemp.createTemp('batch-latency-');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      final server = SharedStorageServer();
      addTearDown(() async {
        server.dio.close();
        server.cdn.close();
        messenger.setMockMethodCallHandler(paths, null);
        await directory.delete(recursive: true);
      });
      final storage = server.storage(MemorySharedStore());
      final manager = TransferManager(TransferStateRepository());
      final file = await File(
        '${directory.path}/fixture.bin',
      ).writeAsBytes([1, 2, 3]);
      if (olderCatalog) {
        await manager.createUpload(
          transferId: 'prime',
          file: file,
          targetFolderId: 'root',
        );
        await storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder('prime'),
        );
        for (var i = 0; i < 150; i++) {
          server.add('101', {
            'schemaVersion': 2,
            'entryType': 'folderIndexHeader',
          });
        }
      }
      final beforeBatches = server.batches.length;
      await manager.createUpload(
        transferId: 'sample',
        file: file,
        targetFolderId: 'root',
      );
      final barrier = Completer<void>();
      final peerStarted = Completer<void>();
      final peer = blocked
          ? storage.withUploadProducer(() async {
              peerStarted.complete();
              await barrier.future;
            })
          : null;
      if (peer != null) await peerStarted.future;
      final clock = Stopwatch();
      var readyAt = 0;
      var planAt = 0;
      var planUs = 0;
      server.beforeMetadata = (record) {
        if (record['entryType'] == 'storageBatchPlan') {
          planUs = clock.elapsedMicroseconds;
          planAt = server.calls.length;
        }
      };
      try {
        final uploaded = await storage.uploadFile(
          file: file,
          logicalPath: '/',
          parentFolderId: 'root',
          transferRecorder: manager.uploadRecorder('sample'),
          onProgress: (_, phase) {
            if (phase == 'Encrypting file' && !clock.isRunning) {
              readyAt = server.calls.length;
              clock.start();
            }
          },
        );
        expect(uploaded.chunkRefs, hasLength(1));
        expect(
          server.batches.skip(beforeBatches).map((batch) => batch.length),
          [1],
        );
        expect(planUs, greaterThan(0));
        final reads = server.calls
            .sublist(readyAt, planAt)
            .where((call) => call.$1 == 'GET')
            .toList();
        final journalPages = reads
            .where((call) => call.$2 == '/channels/101/messages')
            .length;
        final catalogGets = reads
            .where((call) => call.$2.startsWith('/channels/101/messages/'))
            .length;
        expect(journalPages, 1);
        expect(catalogGets, _baseline || olderCatalog ? 1 : 0);
        if (!_baseline) expect(planUs, lessThan(2000000));
        if (_benchmark) {
          stdout.writeln(
            jsonEncode({
              'blockedPeer': blocked,
              'olderCatalog': olderCatalog,
              'readyToPlanUs': planUs,
              'journalPages': journalPages,
              'catalogGets': catalogGets,
            }),
          );
        }
      } finally {
        barrier.complete();
        await peer;
      }
    });
  }
}
