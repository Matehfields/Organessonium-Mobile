import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/folder_serial_codec.dart';

void main() {
  const codec = FolderSerialCodec();
  final generatedAt = DateTime.utc(2026, 7, 19, 12, 30);

  test('round-trips a versioned folder serial', () {
    final serial = FolderSerial(
      folderId: 'folder-a',
      parentFolderId: 'root',
      folderName: 'Fotos',
      generatedAt: generatedAt,
      aggregate: const FolderSerialAggregate(
        totalItems: 2,
        fileCount: 1,
        folderCount: 1,
        totalBytes: 42,
        imageCount: 1,
        videoCount: 0,
        typeCounts: {'jpg': 1},
      ),
      children: [
        FolderSerialEntry(
          id: 'nested',
          namesMessageId: 'names-folder',
          parentFolderId: 'folder-a',
          name: 'Viagem',
          threadId: 'thread-folder',
          type: OrganessoniumEntryType.folder,
          uploadedAt: generatedAt,
          deviceType: OrganessoniumDeviceType.pc,
        ),
        FolderSerialEntry(
          id: 'photo',
          namesMessageId: 'names-photo',
          parentFolderId: 'folder-a',
          name: 'foto.jpg',
          threadId: 'thread-photo',
          type: OrganessoniumEntryType.file,
          uploadedAt: generatedAt,
          sizeBytes: 42,
          mimeType: 'image/jpeg',
          previewMessageId: 'thumb-photo',
          favorite: true,
          encryption: const EncryptionMetadata(
            version: 1,
            mode: EncryptionMode.custom,
            salt: 'EBESExQVFhcYGRobHB0eHw',
            keyId: 'key-1',
          ),
        ),
      ],
    );

    final bytes = codec.encodeFolder(serial);
    final identity = codec.decodeFolderIdentity(bytes);
    final decoded = codec.decodeFolder(bytes);

    expect(identity.folderId, 'folder-a');
    expect(identity.folderName, 'Fotos');
    expect(decoded.folderId, 'folder-a');
    expect(decoded.parentFolderId, 'root');
    expect(decoded.folderName, 'Fotos');
    expect(decoded.generatedAt, generatedAt);
    expect(decoded.aggregate.totalBytes, 42);
    expect(decoded.aggregate.typeCounts, {'jpg': 1});
    expect(decoded.children, hasLength(2));
    expect(decoded.children.first.deviceType, OrganessoniumDeviceType.pc);
    expect(decoded.children.last.previewMessageId, 'thumb-photo');
    expect(decoded.children.last.sizeBytes, 0);
    expect(
      codec
          .decodeFolder(codec.encodeFolder(serial, schemaVersion: 4))
          .children
          .last
          .sizeBytes,
      42,
    );
    expect(decoded.children.last.favorite, isTrue);
    expect(
      decoded.children.last.encryption,
      const EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.custom,
        salt: 'EBESExQVFhcYGRobHB0eHw',
        keyId: 'key-1',
      ),
    );

    final summary = decoded.children.last.toFile(parentPath: '/Fotos');
    expect(summary.sizeBytes, 0);
    expect(summary.chunkMessageIds, isEmpty);
    expect(summary.status, OrganessoniumFileStatus.metadataOnly);
    expect(summary.encryption, decoded.children.last.encryption);
  });

  test('rejects corrupt serial data', () {
    final bytes = Uint8List.fromList(
      codec.encodeFolder(
        FolderSerial(
          folderId: 'root',
          parentFolderId: 'root',
          folderName: 'root',
          generatedAt: generatedAt,
          aggregate: FolderSerialAggregate.empty,
          children: const [],
        ),
      ),
    );
    bytes[0] = 0;

    expect(() => codec.decodeFolder(bytes), throwsA(isA<FormatException>()));
  });
  test('reads version 1 folder serials without a device type', () {
    final serial = FolderSerial(
      folderId: 'root',
      parentFolderId: 'root',
      folderName: 'root',
      generatedAt: generatedAt,
      aggregate: FolderSerialAggregate.empty,
      children: [
        FolderSerialEntry(
          id: 'legacy',
          namesMessageId: 'names-legacy',
          parentFolderId: 'root',
          name: 'Legacy',
          threadId: 'folder-legacy',
          type: OrganessoniumEntryType.folder,
          uploadedAt: generatedAt,
          deviceType: OrganessoniumDeviceType.phone,
        ),
      ],
    );
    final bytes = codec.encodeFolder(serial, schemaVersion: 1);

    final decoded = codec.decodeFolder(bytes);

    expect(decoded.children.single.deviceType, isNull);
    expect(decoded.children.single.encryption.isLegacy, isTrue);
  });

  test(
    'reads version 2 folder serials with device type as legacy plaintext',
    () {
      final serial = FolderSerial(
        folderId: 'root',
        parentFolderId: 'root',
        folderName: 'root',
        generatedAt: generatedAt,
        aggregate: FolderSerialAggregate.empty,
        children: [
          FolderSerialEntry(
            id: 'v2-device',
            namesMessageId: 'names-v2',
            parentFolderId: 'root',
            name: 'Phone',
            threadId: 'folder-v2',
            type: OrganessoniumEntryType.folder,
            uploadedAt: generatedAt,
            deviceType: OrganessoniumDeviceType.phone,
          ),
        ],
      );

      final decoded = codec.decodeFolder(
        codec.encodeFolder(serial, schemaVersion: 2),
      );

      expect(decoded.children.single.deviceType, OrganessoniumDeviceType.phone);
      expect(decoded.children.single.encryption.isLegacy, isTrue);
    },
  );

  test('reads version 3 serials without the version 4 size field', () {
    final serial = FolderSerial(
      folderId: 'root',
      parentFolderId: 'root',
      folderName: 'root',
      generatedAt: generatedAt,
      aggregate: FolderSerialAggregate.empty,
      children: [
        FolderSerialEntry(
          id: 'v3-file',
          namesMessageId: 'metadata-v3',
          parentFolderId: 'root',
          name: 'v3.jpg',
          threadId: 'thread-v3',
          type: OrganessoniumEntryType.file,
          uploadedAt: generatedAt,
          sizeBytes: 99,
          encryption: const EncryptionMetadata(
            version: 1,
            mode: EncryptionMode.standard,
            salt: 'AAECAwQFBgcICQoLDA0ODw',
          ),
        ),
      ],
    );

    final decoded = codec.decodeFolder(
      codec.encodeFolder(serial, schemaVersion: 3),
    );

    expect(decoded.children.single.sizeBytes, 0);
    expect(decoded.children.single.encryption.isLegacy, isFalse);
  });
}
