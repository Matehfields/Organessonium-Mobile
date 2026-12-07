import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/pending_deletion.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';

void main() {
  late Directory temporary;
  late FolderSerialRepository repository;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('pending_deletions_');
    repository = FolderSerialRepository(baseDirectory: temporary);
  });

  tearDown(() async {
    if (await temporary.exists()) {
      await temporary.delete(recursive: true);
    }
  });

  test('persists enough information to resume a deletion', () async {
    final batch = _batch('transfer-a', 'file-a');

    await repository.savePendingDeletion(batch);
    final restored = await repository.loadPendingDeletions();

    expect(restored, hasLength(1));
    expect(restored.single.transferId, 'transfer-a');
    expect(restored.single.entries.single.id, 'file-a');
    expect(restored.single.entries.single.threadId, 'thread-file-a');
    expect(restored.single.completedIds, isEmpty);
  });

  test(
    'serializes concurrent writes without losing a deletion batch',
    () async {
      await Future.wait([
        repository.savePendingDeletion(_batch('transfer-a', 'file-a')),
        repository.savePendingDeletion(_batch('transfer-b', 'file-b')),
      ]);

      final restored = await repository.loadPendingDeletions();
      expect(
        restored.map((batch) => batch.transferId),
        unorderedEquals(['transfer-a', 'transfer-b']),
      );
    },
  );

  test('updates progress and removes only finalized batches', () async {
    final first = _batch('transfer-a', 'file-a');
    final second = _batch('transfer-b', 'file-b');
    await repository.savePendingDeletion(first);
    await repository.savePendingDeletion(second);

    await repository.savePendingDeletion(
      first.copyWith(completedIds: const {'file-a'}),
    );
    await repository.removePendingDeletions(const ['transfer-a']);

    final restored = await repository.loadPendingDeletions();
    expect(restored, hasLength(1));
    expect(restored.single.transferId, 'transfer-b');
  });

  test(
    'recovers a queue left in the legacy rename gap without reviving it',
    () async {
      await repository.savePendingDeletion(_batch('transfer-a', 'file-a'));
      final target = File('${temporary.path}/pending_deletions.bin');
      await target.rename('${target.path}.tmp');

      final reopened = FolderSerialRepository(baseDirectory: temporary);
      expect(
        (await reopened.loadPendingDeletions()).single.transferId,
        'transfer-a',
      );
      await reopened.removePendingDeletions(['transfer-a']);
      expect(await reopened.loadPendingDeletions(), isEmpty);
      expect(await File('${target.path}.tmp').exists(), isFalse);
    },
  );
}

PendingDeletionBatch _batch(String transferId, String entryId) {
  return PendingDeletionBatch(
    transferId: transferId,
    title: entryId,
    createdAt: DateTime.utc(2026, 7, 22),
    entries: [
      PendingDeletionEntry(
        id: entryId,
        name: '$entryId.jpg',
        threadId: 'thread-$entryId',
        namesMessageId: 'metadata-$entryId',
        path: '/',
        parentFolderId: 'root',
        isFolder: false,
      ),
    ],
  );
}
