import 'encryption_metadata.dart';
import 'organessonium_file.dart';

const folderSerialSchemaVersion = 4;
const favoritesSerialId = 'favorites';

enum FolderSerialKind { folder, favorites }

class FolderSerialEntry {
  const FolderSerialEntry({
    required this.id,
    required this.namesMessageId,
    required this.parentFolderId,
    required this.name,
    required this.threadId,
    required this.type,
    required this.uploadedAt,
    this.sizeBytes = 0,
    this.mimeType = '',
    this.previewMessageId = '',
    this.encryption = const EncryptionMetadata.legacy(),
    this.folderColor = '#C4C7C5',
    this.deviceType,
    this.favorite = false,
  });

  factory FolderSerialEntry.fromFile(OrganessoniumFile file) {
    return FolderSerialEntry(
      id: file.id,
      namesMessageId: file.namesMessageId,
      parentFolderId: file.parentFolderId,
      name: file.name,
      threadId: file.threadId,
      type: file.type,
      uploadedAt: file.uploadedAt.toUtc(),
      sizeBytes: file.sizeBytes,
      mimeType: file.mimeType,
      previewMessageId: file.previewMessageId,
      encryption: file.encryption,
      folderColor: file.folderColor,
      deviceType: file.deviceType,
      favorite: file.favorite,
    );
  }

  final String id;
  final String namesMessageId;
  final String parentFolderId;
  final String name;
  final String threadId;
  final OrganessoniumEntryType type;
  final DateTime uploadedAt;
  final int sizeBytes;
  final String mimeType;
  final String previewMessageId;
  final EncryptionMetadata encryption;
  final String folderColor;
  final OrganessoniumDeviceType? deviceType;
  final bool favorite;

  bool get isFolder => type == OrganessoniumEntryType.folder;

  OrganessoniumFile toFile({required String parentPath}) {
    return OrganessoniumFile(
      id: id,
      name: name,
      threadId: threadId,
      namesMessageId: namesMessageId,
      path: parentPath,
      parentFolderId: parentFolderId,
      type: type,
      sizeBytes: sizeBytes,
      uploadedAt: uploadedAt,
      mimeType: mimeType,
      previewMessageId: previewMessageId,
      encryption: encryption,
      status: OrganessoniumFileStatus.metadataOnly,
      folderColor: folderColor,
      deviceType: deviceType,
      favorite: favorite,
    );
  }
}

class FolderSerialAggregate {
  const FolderSerialAggregate({
    required this.totalItems,
    required this.fileCount,
    required this.folderCount,
    required this.totalBytes,
    required this.imageCount,
    required this.videoCount,
    this.typeCounts = const <String, int>{},
  });

  static const empty = FolderSerialAggregate(
    totalItems: 0,
    fileCount: 0,
    folderCount: 0,
    totalBytes: 0,
    imageCount: 0,
    videoCount: 0,
  );

  final int totalItems;
  final int fileCount;
  final int folderCount;
  final int totalBytes;
  final int imageCount;
  final int videoCount;
  final Map<String, int> typeCounts;
}

class FolderSerial {
  const FolderSerial({
    required this.folderId,
    required this.parentFolderId,
    required this.folderName,
    required this.generatedAt,
    required this.aggregate,
    required this.children,
    this.kind = FolderSerialKind.folder,
  });

  final String folderId;
  final String parentFolderId;
  final String folderName;
  final DateTime generatedAt;
  final FolderSerialAggregate aggregate;
  final List<FolderSerialEntry> children;
  final FolderSerialKind kind;
}
