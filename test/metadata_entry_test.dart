import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/encryption_metadata.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/metadata_service.dart';

void main() {
  group('FileMetadata', () {
    FileMetadata metadata({
      bool favorite = false,
      PreviewMetadata? preview,
      EncryptionMetadata encryption = const EncryptionMetadata.legacy(),
    }) {
      return FileMetadata(
        fileId: 'file-1',
        threadId: 'thread-1',
        name: 'photo.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 123,
        uploadedAt: DateTime.utc(2026, 7, 17, 12, 34, 56),
        batchId: 'batch-1',
        parentFolderId: 'root',
        chunks: const ['message-1'],
        preview: preview,
        encryption: encryption,
        favorite: favorite,
      );
    }

    test('omits fav and empty preview data', () {
      final json = metadata(preview: const PreviewMetadata()).toJson();

      expect(json.containsKey('fav'), isFalse);
      expect(json.containsKey('preview'), isFalse);
      expect(json['uploadedAt'], '2026-07-17T12:34:56Z');
      expect(json.keys.toList(), [
        'fileId',
        'threadId',
        'name',
        'mimeType',
        'sizeBytes',
        'uploadedAt',
        'batchId',
        'parentFolderId',
        'chunks',
        'schemaVersion',
        'entryType',
      ]);
    });

    test('writes only real preview fields and fav true', () {
      final json = metadata(
        favorite: true,
        preview: const PreviewMetadata(thumbnailMessageId: 'thumb-1'),
      ).toJson();

      expect(json['fav'], isTrue);
      expect(json['preview'], {'thumbnailMessageId': 'thumb-1'});
      expect(json.keys.toList(), [
        'fileId',
        'threadId',
        'name',
        'mimeType',
        'sizeBytes',
        'uploadedAt',
        'batchId',
        'parentFolderId',
        'chunks',
        'preview',
        'fav',
        'schemaVersion',
        'entryType',
      ]);
    });

    test('writes and reads standard and custom encryption metadata', () {
      const standard = EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.standard,
        salt: 'AAECAwQFBgcICQoLDA0ODw',
      );
      final standardJson = metadata(encryption: standard).toJson();

      expect(standardJson['encryption'], {
        'version': 1,
        'mode': 'standard',
        'salt': 'AAECAwQFBgcICQoLDA0ODw',
      });
      expect(
        (standardJson['encryption']! as Map).containsKey('keyId'),
        isFalse,
      );
      expect(FileMetadata.fromJson(standardJson).encryption, standard);

      const custom = EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.custom,
        salt: 'EBESExQVFhcYGRobHB0eHw',
        keyId: 'key-1',
      );
      final customJson = metadata(encryption: custom).toJson();

      expect(customJson['encryption'], {
        'version': 1,
        'mode': 'custom',
        'salt': 'EBESExQVFhcYGRobHB0eHw',
        'keyId': 'key-1',
      });
      expect(FileMetadata.fromJson(customJson).encryption, custom);
      expect(
        metadata(
          encryption: custom,
        ).toOrganessoniumFile(metadataMessageId: 'names-1').encryption,
        custom,
      );
    });

    test('treats absent encryption as legacy', () {
      expect(
        FileMetadata.fromJson(metadata().toJson()).encryption.isLegacy,
        isTrue,
      );
    });

    test('rejects invalid encrypted metadata invariants', () {
      expect(
        () => EncryptionMetadata.fromJson(null),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EncryptionMetadata.fromJson('not-an-object'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EncryptionMetadata.fromJson(<String, Object?>{}),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EncryptionMetadata.fromJson({
          'version': 0,
          'mode': 'custom',
          'salt': 'invalid',
          'keyId': 'ignored',
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EncryptionMetadata.fromJson({
          'version': 2,
          'mode': 'standard',
          'salt': 'AAECAwQFBgcICQoLDA0ODw',
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EncryptionMetadata.fromJson({
          'version': 1,
          'mode': 'standard',
          'salt': 'too-short',
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        EncryptionMetadata.fromJson({
          'version': 1,
          'mode': 'custom',
          'salt': 'AAECAwQFBgcICQoLDA0ODw',
        }).keyId,
        isNull,
      );
      expect(
        () => const MetadataService().toInlineJson(
          metadata(
            encryption: const EncryptionMetadata(
              version: 1,
              mode: EncryptionMode.standard,
              salt: 'AAECAwQFBgcICQoLDA0ODw',
              keyId: 'must-not-be-present',
            ),
          ),
        ),
        throwsA(isA<MetadataValidationException>()),
      );
    });

    test('persists encryption locally and fails closed on invalid data', () {
      const custom = EncryptionMetadata(
        version: 1,
        mode: EncryptionMode.custom,
        salt: 'EBESExQVFhcYGRobHB0eHw',
        keyId: 'key-1',
      );
      final map = metadata(encryption: custom).toOrganessoniumFile().toMap();

      expect(OrganessoniumFile.fromMap(map).encryption, custom);
      expect(
        OrganessoniumFile.fromMap({
          ...map,
          'encryption_metadata': '',
        }).encryption.isLegacy,
        isTrue,
      );
      expect(
        () => OrganessoniumFile.fromMap({
          ...map,
          'encryption_metadata':
              '{"version":1,"mode":"standard","salt":"invalid"}',
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });
  group('FolderMetadata', () {
    FolderMetadata metadata({OrganessoniumDeviceType? deviceType}) {
      return FolderMetadata(
        folderId: 'folder-1',
        name: 'Galaxy S26 Ultra de Mateus',
        createdAt: DateTime.utc(2026, 7, 22, 12),
        parentFolderId: organessoniumSynchronizedRootFolderId,
        deviceType: deviceType,
      );
    }

    test('omits deviceType from a regular folder', () {
      final json = metadata().toJson();

      expect(json.containsKey('deviceType'), isFalse);
      expect(json.keys.toList(), [
        'folderId',
        'name',
        'createdAt',
        'parentFolderId',
        'folderColor',
        'schemaVersion',
        'entryType',
      ]);
    });

    test('writes and reads deviceType only for a device folder', () {
      final json = metadata(deviceType: OrganessoniumDeviceType.phone).toJson();
      final decoded = FolderMetadata.fromJson(json);

      expect(json['deviceType'], 'phone');
      expect(decoded.deviceType, OrganessoniumDeviceType.phone);
      expect(json.keys.toList(), [
        'folderId',
        'name',
        'createdAt',
        'parentFolderId',
        'folderColor',
        'deviceType',
        'schemaVersion',
        'entryType',
      ]);
    });
  });
}
