import 'dart:convert';

import 'encryption_metadata.dart';
import 'chunk_reference.dart';
import 'organessonium_file.dart';
import 'trash_metadata.dart';
import 'storage_layout.dart';
import 'content_checksums.dart';

const organessoniumRootFolderId = 'root';
const organessoniumSynchronizedRootFolderId = 'synchronized';
const organessoniumSynchronizedRootPath = '/@synchronized';
const organessoniumMetadataSchemaVersion = 2;

enum MetadataEntryType { file, folder }

abstract class MetadataEntry {
  const MetadataEntry({required this.entryType});

  final MetadataEntryType entryType;

  Map<String, Object?> toJson();
}

class FileMetadata extends MetadataEntry {
  const FileMetadata({
    required this.fileId,
    required this.threadId,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.uploadedAt,
    required this.batchId,
    required this.chunks,
    this.chunkRefs,
    this.storage,
    this.checksums,
    this.extensionFields = const {},
    this.parentFolderId,
    this.preview,
    this.encryption = const EncryptionMetadata.legacy(),
    this.favorite = false,
    this.previousVersions = const [],
    this.versionId = '',
    this.versionUploadedAt,
    this.modifiedAt,
    this.archivedAt,
    this.trash,
  }) : super(entryType: MetadataEntryType.file);

  final String fileId;
  final String threadId;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final DateTime uploadedAt;
  final String batchId;
  final String? parentFolderId;
  final List<String> chunks;
  final List<ChunkReference>? chunkRefs;
  final StorageLayout? storage;
  final ContentChecksums? checksums;
  final Map<String, Object?> extensionFields;
  final PreviewMetadata? preview;
  final EncryptionMetadata encryption;
  final bool favorite;
  final List<FileMetadata> previousVersions;
  final String versionId;
  final DateTime? versionUploadedAt;
  final DateTime? modifiedAt;
  final DateTime? archivedAt;
  final TrashMetadata? trash;

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      ...extensionFields,
      'fileId': fileId,
      'threadId': threadId,
      'name': name,
    };
    if (storage != null) json['storage'] = storage!.toJson();
    if (checksums != null) json['checksums'] = checksums!.toJson();
    if (mimeType.trim().isNotEmpty) {
      json['mimeType'] = mimeType;
    }
    if (sizeBytes > 0 || checksums != null) {
      json['sizeBytes'] = sizeBytes;
    }
    json['uploadedAt'] = _metadataDate(uploadedAt);
    if (versionId.isNotEmpty) json['versionId'] = versionId;
    if (versionUploadedAt != null) {
      json['versionUploadedAt'] = _metadataDate(versionUploadedAt!);
    }
    if (modifiedAt != null) json['modifiedAt'] = _metadataDate(modifiedAt!);
    if (batchId.trim().isNotEmpty) {
      json['batchId'] = batchId;
    }
    final parent = _metadataParentFolderId(parentFolderId);
    if (parent != null) {
      json['parentFolderId'] = parent;
    }
    if (chunkRefs != null) {
      json['chunkRefs'] = ChunkReference.validate(
        chunkRefs!,
        legacyMessages: chunks,
      ).map((ref) => ref.toJson()).toList();
    } else if (chunks.isNotEmpty) {
      json['chunks'] = chunks;
    }
    final previewJson = preview?.toJson();
    if (previewJson != null && previewJson.isNotEmpty) {
      json['preview'] = previewJson;
    }
    if (!encryption.isLegacy) {
      json['encryption'] = encryption.toJson();
    }
    if (favorite) {
      json['fav'] = true;
    }
    if (previousVersions.isNotEmpty) {
      final legacy = previousVersions.where((v) => v.fileId != fileId).toList();
      if (legacy.isNotEmpty) {
        json['previousVersions'] = legacy
            .map((version) {
              if (version.previousVersions.isNotEmpty) {
                throw const MetadataValidationException(
                  'File versions must not contain histories.',
                );
              }
              return version.toJson();
            })
            .toList(growable: false);
      }
      final versions = previousVersions
          .where((v) => v.fileId == fileId)
          .toList();
      if (versions.isNotEmpty) {
        json['versions'] = [
          for (final version in versions.reversed)
            {
              'versionId': version.versionId,
              'archivedAt': (version.archivedAt ?? version.uploadedAt)
                  .toUtc()
                  .toIso8601String(),
              'payload': version.toJson()
                ..remove('fav')
                ..remove('trash')
                ..remove('sync'),
            },
        ];
      }
    }
    json['schemaVersion'] = organessoniumMetadataSchemaVersion;
    json['entryType'] = 'file';
    if (trash != null) json['trash'] = trash!.toJson();
    return json;
  }

  factory FileMetadata.fromJson(Map<String, dynamic> json) {
    if (json['versionId'] != null && json['versionId'] is! String) {
      throw const MetadataValidationException('Invalid versionId.');
    }
    final checksums = ContentChecksums.read(json);
    checksums?.validate(
      _int(json['sizeBytes']),
      chunkCount:
          ChunkReference.read(json)?.length ??
          _stringList(json['chunks']).length,
    );
    return FileMetadata(
      fileId: _string(json['fileId']),
      threadId: _string(json['threadId']),
      name: _string(json['name']),
      mimeType: _string(json['mimeType']),
      sizeBytes: _int(json['sizeBytes']),
      uploadedAt: _date(json['uploadedAt']),
      versionId: _string(json['versionId']),
      versionUploadedAt: _optionalDate(json, 'versionUploadedAt'),
      modifiedAt: _optionalDate(json, 'modifiedAt'),
      batchId: _string(json['batchId']),
      parentFolderId: _nullableString(json['parentFolderId']),
      chunks: _stringList(json['chunks']),
      chunkRefs: ChunkReference.read(json),
      storage: StorageLayout.read(json),
      checksums: checksums,
      extensionFields: {
        for (final entry in json.entries)
          if (!_fileFields.contains(entry.key)) entry.key: entry.value,
      },
      preview: json['preview'] is Map
          ? PreviewMetadata.fromJson(_map(json['preview']))
          : null,
      encryption: json.containsKey('encryption')
          ? EncryptionMetadata.fromJson(json['encryption'])
          : const EncryptionMetadata.legacy(),
      favorite: json['fav'] == true,
      previousVersions: [
        ..._readVersions(json),
        ..._readPreviousVersions(json['previousVersions']),
      ],
      trash: TrashMetadata.fromJson(json['trash']),
    );
  }

  static DateTime? _optionalDate(Map<String, dynamic> json, String field) {
    if (json[field] == null) return null;
    final date = json[field] is String
        ? DateTime.tryParse(json[field] as String)
        : null;
    if (date == null) throw MetadataValidationException('Invalid $field.');
    return date;
  }

  static List<FileMetadata> _readVersions(Map<String, dynamic> json) {
    if (!json.containsKey('versions')) return const [];
    final value = json['versions'];
    if (value is! List) {
      throw const MetadataValidationException('Invalid versions.');
    }
    if (value.isNotEmpty && _string(json['versionId']).isEmpty) {
      throw const MetadataValidationException('Missing current versionId.');
    }
    final ids = <String>{_string(json['versionId'])};
    final result = <FileMetadata>[];
    for (final item in value) {
      if (item is! Map ||
          item['payload'] is! Map ||
          item['versionId'] is! String ||
          (item['versionId'] as String).trim().isEmpty ||
          !ids.add(item['versionId'] as String)) {
        throw const MetadataValidationException(
          'Invalid file version identity.',
        );
      }
      final payload = _map(item['payload']);
      if (payload['fileId'] != json['fileId'] ||
          payload['versionId'] != item['versionId'] ||
          payload.containsKey('versions') ||
          payload.containsKey('previousVersions')) {
        throw const MetadataValidationException('Invalid version payload.');
      }
      final archivedAt = _optionalDate(_map(item), 'archivedAt');
      if (archivedAt == null) {
        throw const MetadataValidationException('Missing archivedAt.');
      }
      final parsed = FileMetadata.fromJson(payload);
      result.add(
        FileMetadata(
          fileId: parsed.fileId,
          threadId: parsed.threadId,
          name: parsed.name,
          mimeType: parsed.mimeType,
          sizeBytes: parsed.sizeBytes,
          uploadedAt: parsed.uploadedAt,
          batchId: parsed.batchId,
          chunks: parsed.chunks,
          chunkRefs: parsed.chunkRefs,
          storage: parsed.storage,
          checksums: parsed.checksums,
          extensionFields: parsed.extensionFields,
          parentFolderId: parsed.parentFolderId,
          preview: parsed.preview,
          encryption: parsed.encryption,
          versionId: parsed.versionId,
          versionUploadedAt: parsed.versionUploadedAt,
          modifiedAt: parsed.modifiedAt,
          archivedAt: archivedAt,
        ),
      );
    }
    return result.reversed.toList(growable: false);
  }

  static List<FileMetadata> _readPreviousVersions(Object? value) {
    if (value == null) return const [];
    if (value is! List) {
      throw const MetadataValidationException('Invalid file versions.');
    }
    return value
        .map((item) {
          if (item is! Map) {
            throw const MetadataValidationException('Invalid file version.');
          }
          final json = _map(item);
          final nested = json['previousVersions'];
          if (nested != null && (nested is! List || nested.isNotEmpty)) {
            throw const MetadataValidationException(
              'File versions must not contain histories.',
            );
          }
          return FileMetadata.fromJson(json);
        })
        .toList(growable: false);
  }
}

class FolderMetadata extends MetadataEntry {
  const FolderMetadata({
    required this.folderId,
    required this.name,
    required this.createdAt,
    this.threadId,
    this.parentFolderId = organessoniumRootFolderId,
    this.folderColor = '#C4C7C5',
    this.deviceType,
    this.favorite = false,
    this.trash,
  }) : super(entryType: MetadataEntryType.folder);

  final String folderId;
  final String? threadId;
  final String name;
  final DateTime createdAt;
  final String? parentFolderId;
  final String folderColor;
  final OrganessoniumDeviceType? deviceType;
  final bool favorite;

  final TrashMetadata? trash;

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{'folderId': folderId};
    final cleanThreadId = threadId?.trim();
    if (cleanThreadId != null && cleanThreadId.isNotEmpty) {
      json['threadId'] = cleanThreadId;
    }
    json['name'] = name;
    json['createdAt'] = _metadataDate(createdAt);
    final parent = _metadataParentFolderId(parentFolderId);
    if (parent != null) {
      json['parentFolderId'] = parent;
    }
    if (folderColor.trim().isNotEmpty) {
      json['folderColor'] = folderColor;
    }
    if (deviceType != null) {
      json['deviceType'] = deviceType!.name;
    }
    if (favorite) {
      json['fav'] = true;
    }
    json['schemaVersion'] = organessoniumMetadataSchemaVersion;
    json['entryType'] = 'folder';
    if (trash != null) json['trash'] = trash!.toJson();
    return json;
  }

  factory FolderMetadata.fromJson(Map<String, dynamic> json) {
    return FolderMetadata(
      folderId: _string(json['folderId']),
      threadId: _nullableString(json['threadId']),
      name: _string(json['name']),
      createdAt: _date(json['createdAt']),
      parentFolderId: _nullableString(json['parentFolderId']),
      folderColor: _string(json['folderColor']).isEmpty
          ? '#C4C7C5'
          : _string(json['folderColor']),
      deviceType: parseOrganessoniumDeviceType(json['deviceType']),
      favorite: json['fav'] == true,
      trash: TrashMetadata.fromJson(json['trash']),
    );
  }
}

class PreviewMetadata {
  const PreviewMetadata({
    this.thumbnailMessageId,
    this.thumbnailRef,
    this.video480p,
  });

  final String? thumbnailMessageId;
  final AttachmentReference? thumbnailRef;
  final VideoPreviewMetadata? video480p;

  Map<String, Object?> toJson() {
    final json = <String, Object?>{};
    final thumbnail = thumbnailMessageId?.trim();
    if (thumbnailRef != null) {
      json['thumbnailRef'] = thumbnailRef!.toJson();
    } else if (thumbnail != null && thumbnail.isNotEmpty) {
      json['thumbnailMessageId'] = thumbnail;
    }
    final video = video480p?.toJson();
    if (video != null && video.isNotEmpty) {
      json['video480p'] = video;
    }
    return json;
  }

  factory PreviewMetadata.fromJson(Map<String, dynamic> json) {
    return PreviewMetadata(
      thumbnailMessageId: _nullableString(json['thumbnailMessageId']),
      thumbnailRef: AttachmentReference.read(json, 'thumbnailRef'),
      video480p: json['video480p'] is Map
          ? VideoPreviewMetadata.fromJson(_map(json['video480p']))
          : null,
    );
  }
}

class VideoPreviewMetadata {
  const VideoPreviewMetadata({
    required this.chunks,
    this.sizeBytes = 0,
    this.chunkRefs,
  });

  final int sizeBytes;
  final List<String> chunks;
  final List<ChunkReference>? chunkRefs;

  Map<String, Object?> toJson() {
    final json = <String, Object?>{};
    if (sizeBytes > 0) {
      json['sizeBytes'] = sizeBytes;
    }
    if (chunkRefs != null) {
      json['chunkRefs'] = ChunkReference.validate(
        chunkRefs!,
        legacyMessages: chunks,
      ).map((ref) => ref.toJson()).toList();
    } else if (chunks.isNotEmpty) {
      json['chunks'] = chunks;
    }
    return json;
  }

  factory VideoPreviewMetadata.fromJson(Map<String, dynamic> json) {
    return VideoPreviewMetadata(
      sizeBytes: _int(json['sizeBytes']),
      chunks: _stringList(json['chunks']),
      chunkRefs: ChunkReference.read(json),
    );
  }
}

class MetadataValidationException implements Exception {
  const MetadataValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

extension MetadataEntryFileMapping on MetadataEntry {
  OrganessoniumFile toOrganessoniumFile({String metadataMessageId = ''}) {
    final entry = this;
    if (entry is FileMetadata) {
      final videoChunks = entry.preview?.video480p?.chunks ?? const <String>[];
      final videoRefs = entry.preview?.video480p?.chunkRefs;
      final thumbnail =
          entry.preview?.thumbnailRef?.messageId ??
          entry.preview?.thumbnailMessageId ??
          '';
      final parentFolderId =
          _metadataParentFolderId(entry.parentFolderId) ??
          organessoniumRootFolderId;
      return OrganessoniumFile(
        id: entry.fileId,
        name: entry.name,
        threadId: entry.threadId,
        namesMessageId: metadataMessageId,
        path: _pathFromParentFolderId(parentFolderId),
        parentFolderId: parentFolderId,
        type: OrganessoniumEntryType.file,
        sizeBytes: entry.sizeBytes,
        uploadedAt: entry.uploadedAt,
        versionId: entry.versionId,
        versionUploadedAt: entry.versionUploadedAt,
        modifiedAt: entry.modifiedAt,
        archivedAt: entry.archivedAt,
        mimeType: entry.mimeType,
        batchId: entry.batchId,
        chunkMessageIds: entry.chunks,
        chunkRefs: entry.chunkRefs,
        storage: entry.storage,
        checksums: entry.checksums,
        metadataExtensions: entry.extensionFields,
        chunkCount: entry.chunkRefs?.length ?? entry.chunks.length,
        previewMessageId: thumbnail,
        thumbnailRef: entry.preview?.thumbnailRef,
        videoPreviewMessageId:
            videoRefs?.first.messageId ??
            (videoChunks.isEmpty ? '' : videoChunks.first),
        videoPreviewChunkMessageIds: videoChunks,
        videoPreviewChunkRefs: videoRefs,
        videoPreviewSizeBytes: entry.preview?.video480p?.sizeBytes ?? 0,
        encryption: entry.encryption,
        status: OrganessoniumFileStatus.available,
        favorite: entry.favorite,
        trash: entry.trash,
        previousVersions: [
          for (final version in entry.previousVersions)
            version.toOrganessoniumFile().copyWith(isHistoricalVersion: true),
        ],
      );
    }
    if (entry is FolderMetadata) {
      final parentFolderId =
          _metadataParentFolderId(entry.parentFolderId) ??
          organessoniumRootFolderId;
      return OrganessoniumFile(
        id: entry.folderId,
        name: entry.name,
        threadId: entry.threadId ?? entry.folderId,
        namesMessageId: metadataMessageId,
        path: _pathFromParentFolderId(parentFolderId),
        parentFolderId: parentFolderId,
        type: OrganessoniumEntryType.folder,
        sizeBytes: 0,
        uploadedAt: entry.createdAt,
        folderColor: entry.folderColor,
        deviceType: entry.deviceType,
        favorite: entry.favorite,
        trash: entry.trash,
        status: OrganessoniumFileStatus.available,
      );
    }
    throw const MetadataValidationException('Unsupported metadata entry.');
  }
}

const _fileFields = {
  'schemaVersion',
  'entryType',
  'fileId',
  'threadId',
  'name',
  'mimeType',
  'sizeBytes',
  'uploadedAt',
  'versionId',
  'versionUploadedAt',
  'modifiedAt',
  'batchId',
  'parentFolderId',
  'chunks',
  'chunkRefs',
  'storage',
  'checksums',
  'preview',
  'encryption',
  'fav',
  'trash',
  'versions',
  'previousVersions',
};

String metadataInlineJson(MetadataEntry entry) => jsonEncode(entry.toJson());

String metadataAttachmentJson(MetadataEntry entry) =>
    jsonEncode(entry.toJson());

String _metadataDate(DateTime value) {
  final utc = value.toUtc();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}-'
      '${two(utc.month)}-${two(utc.day)}T'
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}Z';
}

String? _metadataParentFolderId(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) {
    return organessoniumRootFolderId;
  }
  return text;
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return const <String, dynamic>{};
}

String _string(Object? value) => value?.toString().trim() ?? '';

String? _nullableString(Object? value) {
  final text = _string(value);
  return text.isEmpty ? null : text;
}

int _int(Object? value) {
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime _date(Object? value) {
  return DateTime.tryParse(value?.toString() ?? '')?.toUtc() ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

List<String> _stringList(Object? value) {
  if (value is! List) {
    return const <String>[];
  }
  return value
      .map((item) => item.toString().trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

String _pathFromParentFolderId(String parentFolderId) {
  if (parentFolderId == organessoniumTrashFolderId) {
    return organessoniumTrashPath;
  }
  if (parentFolderId == organessoniumSynchronizedRootFolderId) {
    return organessoniumSynchronizedRootPath;
  }
  return '/';
}
