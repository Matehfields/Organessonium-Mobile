import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/folder_serial_repository.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/folder_serial_codec.dart';

void main() {
  late Directory temporary;
  late FolderSerialRepository repository;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('serial_remote_cache_');
    repository = FolderSerialRepository(baseDirectory: temporary);
  });

  tearDown(() async {
    if (await temporary.exists()) {
      await temporary.delete(recursive: true);
    }
  });

  test('caches a downloaded folder serial only under its own ID', () async {
    final serial = _serial('folder-a');
    final bytes = const FolderSerialCodec().encodeFolder(serial);

    final cached = await repository.cacheDownloadedSerial('folder-a', bytes);
    expect(cached.folderId, 'folder-a');
    expect((await repository.loadFolder('folder-a'))?.folderName, 'Folder A');
    expect(
      () => repository.cacheDownloadedSerial('folder-b', bytes),
      throwsA(isA<FormatException>()),
    );
  });

  test('replaces only the matching local serial atomically', () async {
    final codec = const FolderSerialCodec();
    await repository.cacheDownloadedSerial(
      'folder-a',
      codec.encodeFolder(_serial('folder-a', name: 'Before')),
    );
    await repository.cacheDownloadedSerial(
      'folder-b',
      codec.encodeFolder(_serial('folder-b', name: 'Unaffected')),
    );
    final replacement = codec.encodeFolder(
      _serial(
        'folder-a',
        name: 'After',
        generatedAt: DateTime.utc(2026, 7, 21),
      ),
    );

    await repository.cacheDownloadedSerial('folder-a', replacement);

    expect((await repository.loadFolder('folder-a'))?.folderName, 'After');
    expect((await repository.loadFolder('folder-b'))?.folderName, 'Unaffected');
    expect(
      await repository.cachedSerialSha256('folder-a'),
      sha256.convert(replacement).toString(),
    );
  });

  test(
    'recovers the preceding valid serial after an unreadable replacement',
    () async {
      final first = await repository.encodeSerial(_serial('folder-a'));
      await repository.cacheDownloadedSerial('folder-a', first);
      await repository.cacheDownloadedSerial(
        'folder-a',
        await repository.encodeSerial(_serial('folder-a', name: 'After')),
      );
      final current = File(
        '${temporary.path}/downloaded/folder_Zm9sZGVyLWE.bin',
      );
      await current.writeAsBytes([0x4f, 0x53, 0x45, 0x52]);

      final reopened = FolderSerialRepository(baseDirectory: temporary);
      final restored = await reopened.loadCachedSerial('folder-a');
      expect(restored?.serial.folderName, 'Folder A');
      expect(restored?.sha256, sha256.convert(first).toString());

      await reopened.removeFolder('folder-a');
      expect(await reopened.loadFolder('folder-a'), isNull);
    },
  );

  test('validates the dedicated favorites serial kind', () async {
    final favorites = FolderSerial(
      folderId: favoritesSerialId,
      parentFolderId: 'root',
      folderName: favoritesSerialId,
      generatedAt: DateTime.utc(2026, 7, 20),
      aggregate: FolderSerialAggregate.empty,
      children: const [],
      kind: FolderSerialKind.favorites,
    );

    await repository.cacheDownloadedSerial(
      favoritesSerialId,
      const FolderSerialCodec().encodeFolder(favorites),
    );

    expect(
      (await repository.loadFavorites())?.kind,
      FolderSerialKind.favorites,
    );
  });

  test(
    'reads a large encrypted serial with or without a digest and rejects a bad tag',
    () async {
      final children = List.generate(
        640,
        (index) => FolderSerialEntry(
          id: 'file-$index',
          namesMessageId: '$index',
          parentFolderId: 'large',
          name: '${'photo_' * 16}$index.jpg',
          threadId: 'storage-$index',
          type: OrganessoniumEntryType.file,
          uploadedAt: DateTime.utc(2026),
        ),
      );
      final serial = _serial('large', children: children);
      expect(
        const FolderSerialCodec().encodeFolder(serial).length,
        greaterThan(64 * 1024),
      );
      final bytes = await repository.encodeSerial(serial);
      await repository.cacheDownloadedSerial(serial.folderId, bytes);
      final loaded = await repository.loadCachedSerial(serial.folderId);
      expect(loaded?.sha256, sha256.convert(bytes).toString());
      expect(
        loaded?.serial.children.map((item) => item.id),
        children.map((item) => item.id),
      );
      expect(
        (await repository.loadFolder(
          serial.folderId,
        ))?.children.map((item) => item.id),
        children.map((item) => item.id),
      );

      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final tag = base64.decode(envelope['tag'] as String)..[0] ^= 1;
      envelope['tag'] = base64.encode(tag);
      final stored = await Directory(
        '${temporary.path}/downloaded',
      ).list().single;
      await File(stored.path).writeAsString(jsonEncode(envelope));
      await expectLater(
        repository.loadFolder(serial.folderId),
        throwsA(
          isA<MetadataCodecException>().having(
            (error) => error.error,
            'error',
            MetadataError.authenticationFailed,
          ),
        ),
      );
    },
  );
}

FolderSerial _serial(
  String id, {
  String name = 'Folder A',
  DateTime? generatedAt,
  List<FolderSerialEntry> children = const [],
}) {
  return FolderSerial(
    folderId: id,
    parentFolderId: 'root',
    folderName: name,
    generatedAt: generatedAt ?? DateTime.utc(2026, 7, 20),
    aggregate: FolderSerialAggregate.empty,
    children: children,
  );
}
