import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'encryption_metadata.dart';
import 'chunk_reference.dart';
import 'trash_metadata.dart';
import 'storage_layout.dart';
import 'content_checksums.dart';
import '../utils/path_rules.dart';

enum OrganessoniumEntryType { file, folder }

enum OrganessoniumDeviceType { phone, pc }

OrganessoniumDeviceType? parseOrganessoniumDeviceType(Object? value) {
  final name = value?.toString().trim().toLowerCase();
  for (final type in OrganessoniumDeviceType.values) {
    if (type.name == name) return type;
  }
  return null;
}

enum OrganessoniumFileStatus {
  available,
  downloading,
  uploading,
  error,
  metadataOnly,
}

class OrganessoniumFile {
  const OrganessoniumFile({
    required this.id,
    required this.name,
    required this.threadId,
    required this.namesMessageId,
    required this.path,
    this.parentFolderId = 'root',
    required this.type,
    required this.sizeBytes,
    required this.uploadedAt,
    this.mimeType = '',
    this.checksum = '',
    this.chunkIds = const [],
    this.chunkMessageIds = const [],
    this.chunkRefs,
    this.storage,
    this.checksums,
    this.thumbnailRef,
    this.metadataExtensions = const {},
    this.chunkCount = 0,
    this.batchId = '',
    this.previewMessageId = '',
    this.videoPreviewMessageId = '',
    this.videoPreviewChunkMessageIds = const [],
    this.videoPreviewChunkRefs,
    this.videoPreviewSizeBytes = 0,
    this.encryption = const EncryptionMetadata.legacy(),
    this.cacheLocalPath = '',
    this.thumbnailPath = '',
    this.status = OrganessoniumFileStatus.available,
    this.folderColor = '#C4C7C5',
    this.deviceType,
    this.favorite = false,
    this.availableOffline = false,
    this.previousVersions = const [],
    this.versionId = '',
    this.versionUploadedAt,
    this.modifiedAt,
    this.archivedAt,
    this.isHistoricalVersion = false,
    this.trash,
  });

  final String id;
  final String name;
  final String threadId;
  final String namesMessageId;
  final String path;
  final String parentFolderId;
  final OrganessoniumEntryType type;
  final int sizeBytes;
  final DateTime uploadedAt;
  final String mimeType;
  final String checksum;
  final List<String> chunkIds;
  final List<String> chunkMessageIds;
  final List<ChunkReference>? chunkRefs;
  final StorageLayout? storage;
  final ContentChecksums? checksums;
  final AttachmentReference? thumbnailRef;
  final Map<String, Object?> metadataExtensions;
  final int chunkCount;
  final String batchId;
  final String previewMessageId;
  final String videoPreviewMessageId;
  final List<String> videoPreviewChunkMessageIds;
  final List<ChunkReference>? videoPreviewChunkRefs;
  final int videoPreviewSizeBytes;
  final EncryptionMetadata encryption;
  final String cacheLocalPath;
  final String thumbnailPath;
  final OrganessoniumFileStatus status;
  final String folderColor;
  final OrganessoniumDeviceType? deviceType;
  final bool favorite;
  final bool availableOffline;
  final List<OrganessoniumFile> previousVersions;
  final String versionId;
  final DateTime? versionUploadedAt;
  final DateTime? modifiedAt;
  final DateTime? archivedAt;
  final bool isHistoricalVersion;
  final TrashMetadata? trash;

  bool get isFolder => type == OrganessoniumEntryType.folder;
  bool get isFile => type == OrganessoniumEntryType.file;
  bool get hasPayloadChunks => chunkRefs != null || chunkMessageIds.isNotEmpty;
  bool get hasVideoPreview =>
      videoPreviewChunkRefs != null ||
      videoPreviewChunkMessageIds.isNotEmpty ||
      videoPreviewMessageId.isNotEmpty;

  String get contentIdentity => jsonEncode([
    id,
    threadId,
    batchId,
    sizeBytes,
    encryption.toJson(),
    chunkRefs?.map((r) => r.toJson()).toList() ?? chunkMessageIds,
    previewMessageId,
    thumbnailRef?.toJson(),
    storage?.toJson(),
    if (checksums != null) checksums!.toJson(),
    videoPreviewChunkRefs?.map((r) => r.toJson()).toList() ??
        videoPreviewChunkMessageIds,
  ]);
  String get versionIdentity => versionId.isNotEmpty
      ? versionId
      : 'legacy-${sha256.convert(utf8.encode(contentIdentity))}';
  DateTime get contentUploadedAt => versionUploadedAt ?? uploadedAt;
  String get payloadCacheKey {
    if (storage != null || thumbnailRef != null || checksums != null) {
      return 'v2_${sha256.convert(utf8.encode(jsonEncode([id, versionId, contentIdentity])))}';
    }
    final prefix = threadId.isNotEmpty ? threadId : id;
    return versionId.isEmpty
        ? prefix
        : '${prefix}_${sha256.convert(utf8.encode(versionId)).toString().substring(0, 16)}';
  }

  int get storedSizeBytes =>
      sizeBytes +
      previousVersions.fold<int>(
        0,
        (total, version) => total + version.sizeBytes,
      );
  bool canReusePayloadDetails(OrganessoniumFile summary) =>
      id == summary.id &&
      threadId == summary.threadId &&
      (summary.storage == null || storage == summary.storage) &&
      (summary.checksums == null || checksums == summary.checksums) &&
      (summary.thumbnailRef == null || thumbnailRef == summary.thumbnailRef) &&
      encryption == summary.encryption &&
      (summary.versionId.isEmpty || versionId == summary.versionId) &&
      (summary.previewMessageId.isEmpty ||
          previewMessageId == summary.previewMessageId);

  OrganessoniumFile archivedSnapshot(DateTime at) => copyWith(
    versionId: versionIdentity,
    versionUploadedAt: contentUploadedAt,
    archivedAt: at,
    namesMessageId: '',
    previousVersions: const [],
    favorite: false,
    clearTrash: true,
    isHistoricalVersion: true,
    metadataExtensions: Map<String, Object?>.of(metadataExtensions)
      ..remove('sync'),
  );

  String get extension {
    final index = name.lastIndexOf('.');
    if (index < 0 || index == name.length - 1) {
      return '';
    }
    return name.substring(index + 1).toLowerCase();
  }

  OrganessoniumFile copyWith({
    String? id,
    String? name,
    String? threadId,
    String? namesMessageId,
    String? path,
    String? parentFolderId,
    OrganessoniumEntryType? type,
    int? sizeBytes,
    DateTime? uploadedAt,
    String? mimeType,
    String? checksum,
    List<String>? chunkIds,
    List<String>? chunkMessageIds,
    List<ChunkReference>? chunkRefs,
    StorageLayout? storage,
    ContentChecksums? checksums,
    bool clearChecksums = false,
    bool clearStorage = false,
    AttachmentReference? thumbnailRef,
    bool clearThumbnailRef = false,
    Map<String, Object?>? metadataExtensions,
    bool clearChunkRefs = false,
    int? chunkCount,
    String? batchId,
    String? previewMessageId,
    String? videoPreviewMessageId,
    List<String>? videoPreviewChunkMessageIds,
    List<ChunkReference>? videoPreviewChunkRefs,
    bool clearVideoPreviewChunkRefs = false,
    int? videoPreviewSizeBytes,
    EncryptionMetadata? encryption,
    String? cacheLocalPath,
    String? thumbnailPath,
    OrganessoniumFileStatus? status,
    String? folderColor,
    OrganessoniumDeviceType? deviceType,
    bool? favorite,
    bool? availableOffline,
    List<OrganessoniumFile>? previousVersions,
    String? versionId,
    DateTime? versionUploadedAt,
    DateTime? modifiedAt,
    DateTime? archivedAt,
    bool? isHistoricalVersion,
    TrashMetadata? trash,
    bool clearTrash = false,
  }) {
    return OrganessoniumFile(
      id: id ?? this.id,
      name: name ?? this.name,
      threadId: threadId ?? this.threadId,
      namesMessageId: namesMessageId ?? this.namesMessageId,
      path: path == null ? this.path : PathRules.normalize(path),
      parentFolderId: parentFolderId ?? this.parentFolderId,
      type: type ?? this.type,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      uploadedAt: uploadedAt ?? this.uploadedAt,
      mimeType: mimeType ?? this.mimeType,
      checksum: checksum ?? this.checksum,
      chunkIds: chunkIds ?? this.chunkIds,
      chunkMessageIds: chunkMessageIds ?? this.chunkMessageIds,
      chunkRefs: clearChunkRefs ? null : chunkRefs ?? this.chunkRefs,
      storage: clearStorage ? null : storage ?? this.storage,
      checksums: clearChecksums ? null : checksums ?? this.checksums,
      thumbnailRef: clearThumbnailRef
          ? null
          : thumbnailRef ?? this.thumbnailRef,
      metadataExtensions: metadataExtensions ?? this.metadataExtensions,
      chunkCount: chunkCount ?? this.chunkCount,
      batchId: batchId ?? this.batchId,
      previewMessageId: previewMessageId ?? this.previewMessageId,
      videoPreviewMessageId:
          videoPreviewMessageId ?? this.videoPreviewMessageId,
      videoPreviewChunkMessageIds:
          videoPreviewChunkMessageIds ?? this.videoPreviewChunkMessageIds,
      videoPreviewChunkRefs: clearVideoPreviewChunkRefs
          ? null
          : videoPreviewChunkRefs ?? this.videoPreviewChunkRefs,
      videoPreviewSizeBytes:
          videoPreviewSizeBytes ?? this.videoPreviewSizeBytes,
      encryption: encryption ?? this.encryption,
      cacheLocalPath: cacheLocalPath ?? this.cacheLocalPath,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      status: status ?? this.status,
      folderColor: folderColor ?? this.folderColor,
      deviceType: deviceType ?? this.deviceType,
      favorite: favorite ?? this.favorite,
      availableOffline: availableOffline ?? this.availableOffline,
      previousVersions: previousVersions ?? this.previousVersions,
      versionId: versionId ?? this.versionId,
      versionUploadedAt: versionUploadedAt ?? this.versionUploadedAt,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      archivedAt: archivedAt ?? this.archivedAt,
      isHistoricalVersion: isHistoricalVersion ?? this.isHistoricalVersion,
      trash: clearTrash ? null : trash ?? this.trash,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'name': name,
      'thread_id': threadId,
      'names_message_id': namesMessageId,
      'logical_path': PathRules.normalize(path),
      'parent_folder_id': parentFolderId,
      'type': isFolder ? 'folder' : 'file',
      'size_bytes': sizeBytes,
      'mime_type': mimeType,
      'uploaded_at': uploadedAt.toIso8601String(),
      'version_id': versionId,
      'version_uploaded_at': versionUploadedAt?.toIso8601String(),
      'modified_at': modifiedAt?.toIso8601String(),
      'checksum': checksum,
      'chunk_ids': jsonEncode(chunkIds),
      'chunk_message_ids': jsonEncode(chunkMessageIds),
      'chunk_refs_json': chunkRefs == null
          ? null
          : jsonEncode(
              ChunkReference.validate(
                chunkRefs!,
                legacyMessages: chunkMessageIds,
              ).map((ref) => ref.toJson()).toList(),
            ),
      'chunk_count': chunkCount,
      'storage_json': storage == null ? null : jsonEncode(storage!.toJson()),
      'checksums_json': checksums == null
          ? null
          : jsonEncode(checksums!.toJson()),
      'thumbnail_ref_json': thumbnailRef == null
          ? null
          : jsonEncode(thumbnailRef!.toJson()),
      'metadata_extensions_json': jsonEncode(metadataExtensions),
      'batch_id': batchId,
      'preview_message_id': previewMessageId,
      'video_preview_message_id': videoPreviewMessageId,
      'video_preview_chunk_message_ids': jsonEncode(
        videoPreviewChunkMessageIds,
      ),
      'video_preview_chunk_refs_json': videoPreviewChunkRefs == null
          ? null
          : jsonEncode(
              ChunkReference.validate(
                videoPreviewChunkRefs!,
                legacyMessages: videoPreviewChunkMessageIds,
              ).map((ref) => ref.toJson()).toList(),
            ),
      'video_preview_size_bytes': videoPreviewSizeBytes,
      'encryption_metadata': encryption.isLegacy
          ? ''
          : jsonEncode(encryption.toJson()),
      'cache_local_path': cacheLocalPath,
      'thumbnail_path': thumbnailPath,
      'status': status.name,
      'folder_color': folderColor,
      'device_type': deviceType?.name ?? '',
      'favorite': favorite ? 1 : 0,
      'available_offline': availableOffline ? 1 : 0,
      'previous_versions': jsonEncode([
        for (final version in previousVersions) _versionMap(version),
      ]),
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  static OrganessoniumFile fromMap(Map<String, Object?> map) {
    final extensions =
        map['metadata_extensions_json'] == null ||
            map['metadata_extensions_json'] == ''
        ? <String, Object?>{}
        : Map<String, Object?>.from(
            jsonDecode(map['metadata_extensions_json'] as String) as Map,
          );
    final checksums =
        map['checksums_json'] == null || map['checksums_json'] == ''
        ? ContentChecksums.read(extensions)
        : ContentChecksums.fromJson(
            jsonDecode(map['checksums_json'] as String),
          );
    extensions.remove('checksums');
    checksums?.validate((map['size_bytes'] as int?) ?? 0);
    return OrganessoniumFile(
      id: map['id'] as String,
      name: map['name'] as String,
      threadId: (map['thread_id'] as String?) ?? '',
      namesMessageId: (map['names_message_id'] as String?) ?? '',
      path: PathRules.normalize(map['logical_path'] as String?),
      parentFolderId: (map['parent_folder_id'] as String?) ?? 'root',
      type: (map['type'] as String?) == 'folder'
          ? OrganessoniumEntryType.folder
          : OrganessoniumEntryType.file,
      sizeBytes: (map['size_bytes'] as int?) ?? 0,
      mimeType: (map['mime_type'] as String?) ?? '',
      uploadedAt: _parseDate(map['uploaded_at']),
      versionId: (map['version_id'] as String?) ?? '',
      versionUploadedAt: DateTime.tryParse(
        map['version_uploaded_at']?.toString() ?? '',
      ),
      modifiedAt: DateTime.tryParse(map['modified_at']?.toString() ?? ''),
      archivedAt: DateTime.tryParse(map['archived_at']?.toString() ?? ''),
      checksum: (map['checksum'] as String?) ?? '',
      chunkIds: _decodeList(map['chunk_ids'] as String?),
      chunkMessageIds: _decodeList(map['chunk_message_ids'] as String?),
      chunkRefs: _decodeRefs(map['chunk_refs_json']),
      storage: map['storage_json'] == null || map['storage_json'] == ''
          ? null
          : StorageLayout.fromJson(jsonDecode(map['storage_json'] as String)),
      checksums: checksums,
      thumbnailRef:
          map['thumbnail_ref_json'] == null || map['thumbnail_ref_json'] == ''
          ? null
          : AttachmentReference.fromJson(
              jsonDecode(map['thumbnail_ref_json'] as String),
            ),
      metadataExtensions: extensions,
      chunkCount: (map['chunk_count'] as int?) ?? 0,
      batchId: (map['batch_id'] as String?) ?? '',
      previewMessageId: (map['preview_message_id'] as String?) ?? '',
      videoPreviewMessageId: (map['video_preview_message_id'] as String?) ?? '',
      videoPreviewChunkMessageIds: _decodeList(
        map['video_preview_chunk_message_ids'] as String?,
      ),
      videoPreviewChunkRefs: _decodeRefs(map['video_preview_chunk_refs_json']),
      videoPreviewSizeBytes: (map['video_preview_size_bytes'] as int?) ?? 0,
      encryption: _decodeEncryption(map['encryption_metadata']),
      cacheLocalPath: (map['cache_local_path'] as String?) ?? '',
      thumbnailPath: (map['thumbnail_path'] as String?) ?? '',
      status: OrganessoniumFileStatus.values.firstWhere(
        (value) => value.name == map['status'],
        orElse: () => OrganessoniumFileStatus.available,
      ),
      folderColor: (map['folder_color'] as String?) ?? '#C4C7C5',
      deviceType: parseOrganessoniumDeviceType(map['device_type']),
      favorite: (map['favorite'] as int?) == 1,
      availableOffline: (map['available_offline'] as int?) == 1,
      previousVersions: _decodeVersions(map['previous_versions']),
    );
  }

  static OrganessoniumFile folder(
    String name,
    String parentPath, {
    String parentFolderId = 'root',
  }) {
    final safeName = PathRules.cleanFileName(name);
    final id = 'folder_${DateTime.now().microsecondsSinceEpoch}';
    return OrganessoniumFile(
      id: id,
      name: safeName,
      threadId: id,
      namesMessageId: '',
      path: PathRules.normalize(parentPath),
      parentFolderId: parentFolderId,
      type: OrganessoniumEntryType.folder,
      sizeBytes: 0,
      uploadedAt: DateTime.now(),
      folderColor: '#C4C7C5',
    );
  }

  static DateTime _parseDate(Object? value) {
    if (value is DateTime) {
      return value;
    }
    final text = value?.toString() ?? '';
    return DateTime.tryParse(text) ??
        DateTime.tryParse(text.replaceFirst(' ', 'T')) ??
        DateTime.now();
  }

  static List<String> _decodeList(String? value) {
    if (value == null || value.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.map((item) => item.toString()).toList();
      }
    } catch (_) {
      return const [];
    }
    return const [];
  }

  static EncryptionMetadata _decodeEncryption(Object? value) {
    final encoded = value?.toString().trim() ?? '';
    if (encoded.isEmpty) {
      return const EncryptionMetadata.legacy();
    }
    return EncryptionMetadata.fromJson(jsonDecode(encoded));
  }

  static List<ChunkReference>? _decodeRefs(Object? value) {
    if (value == null || value == '') return null;
    return ChunkReference.read({'chunkRefs': jsonDecode(value as String)});
  }

  static Map<String, Object?> _versionMap(OrganessoniumFile version) {
    if (version.previousVersions.isNotEmpty) {
      throw const FormatException('File versions must not contain histories.');
    }
    return version.copyWith(namesMessageId: '').toMap()
      ..['archived_at'] = version.archivedAt?.toIso8601String();
  }

  static List<OrganessoniumFile> _decodeVersions(Object? value) {
    final encoded = value?.toString().trim() ?? '';
    if (encoded.isEmpty) return const [];
    final decoded = jsonDecode(encoded);
    if (decoded is! List) {
      throw const FormatException('Invalid file versions.');
    }
    return decoded
        .map((item) {
          if (item is! Map) {
            throw const FormatException('Invalid file version.');
          }
          final map = Map<String, Object?>.from(item);
          final nested = map['previous_versions']?.toString().trim() ?? '';
          if (nested.isNotEmpty && nested != '[]') {
            throw const FormatException(
              'File versions must not contain histories.',
            );
          }
          return fromMap(
            map,
          ).copyWith(namesMessageId: '', isHistoricalVersion: true);
        })
        .toList(growable: false);
  }
}
