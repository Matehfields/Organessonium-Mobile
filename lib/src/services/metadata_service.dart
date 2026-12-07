import 'dart:convert';

import '../config/discord_limits.dart';
import '../models/metadata_entry.dart';
import '../models/chunk_reference.dart';
import '../models/folder_index.dart';
import '../models/serial_message_envelope.dart';
import '../models/organessonium_file.dart';
import 'crypto/metadata_codec.dart';

class MetadataAttachmentReference {
  const MetadataAttachmentReference({
    required this.fileName,
    required this.url,
    this.proxyUrl = '',
    this.sizeBytes,
  });

  final String fileName;
  final String url;
  final String proxyUrl;
  final int? sizeBytes;
}

typedef MetadataAttachmentLoader =
    Future<String?> Function(MetadataAttachmentReference attachment);

class MetadataSendPayload {
  const MetadataSendPayload.inline(this.content)
    : attachmentFileName = '',
      attachmentBody = '',
      usesAttachment = false;

  const MetadataSendPayload.attachment({
    required this.content,
    required this.attachmentFileName,
    required this.attachmentBody,
  }) : usesAttachment = true;

  final bool usesAttachment;
  final String content;
  final String attachmentFileName;
  final String attachmentBody;
}

class MetadataService {
  const MetadataService({
    this.inlineLimit = DiscordLimits.messageContentCharacters,
    MetadataCodec? codec,
  }) : _metadataCodec = codec;

  final int inlineLimit;
  final MetadataCodec? _metadataCodec;
  static final _standardCodec = MetadataCodec();
  MetadataCodec get codec => _metadataCodec ?? _standardCodec;

  FileMetadata fileMetadataFromFile(OrganessoniumFile file) {
    final videoChunks = file.videoPreviewChunkMessageIds.isNotEmpty
        ? file.videoPreviewChunkMessageIds
        : file.videoPreviewMessageId.isEmpty
        ? const <String>[]
        : <String>[file.videoPreviewMessageId];
    return FileMetadata(
      fileId: file.id,
      threadId: file.threadId,
      name: file.name,
      mimeType: file.mimeType.isEmpty
          ? 'application/octet-stream'
          : file.mimeType,
      sizeBytes: file.sizeBytes,
      uploadedAt: file.uploadedAt,
      versionId: file.versionId,
      versionUploadedAt: file.versionUploadedAt,
      modifiedAt: file.modifiedAt,
      archivedAt: file.archivedAt,
      batchId: file.batchId,
      parentFolderId: file.parentFolderId,
      chunks: file.chunkMessageIds,
      chunkRefs: file.chunkRefs,
      storage: file.storage,
      checksums: file.checksums,
      extensionFields: file.metadataExtensions,
      favorite: file.favorite,
      trash: file.trash,
      preview: PreviewMetadata(
        thumbnailRef: file.thumbnailRef,
        thumbnailMessageId: file.previewMessageId.ifEmptyNull(),
        video480p: videoChunks.isEmpty && file.videoPreviewChunkRefs == null
            ? null
            : VideoPreviewMetadata(
                chunks: file.videoPreviewChunkRefs == null
                    ? videoChunks
                    : const [],
                chunkRefs: file.videoPreviewChunkRefs,
                sizeBytes: file.videoPreviewSizeBytes,
              ),
      ),
      encryption: file.encryption,
      previousVersions: [
        for (final version in file.previousVersions)
          fileMetadataFromFile(version),
      ],
    );
  }

  MetadataEntry folderMetadataFromFile(OrganessoniumFile folder) {
    return FolderMetadata(
      folderId: folder.id,
      threadId: folder.threadId.startsWith('folder_') ? null : folder.threadId,
      name: folder.name,
      createdAt: folder.uploadedAt,
      parentFolderId: folder.parentFolderId,
      folderColor: folder.folderColor,
      deviceType: folder.deviceType,
      favorite: folder.favorite,
      trash: folder.trash,
    );
  }

  MetadataEntry metadataFromFile(OrganessoniumFile file) {
    return file.isFolder
        ? folderMetadataFromFile(file)
        : fileMetadataFromFile(file);
  }

  /// Preserve desktop extension fields when an existing record is saved.
  Map<String, dynamic> mergeEntryJson(
    Map<String, dynamic> original,
    MetadataEntry entry,
  ) {
    validate(entry);
    final updated = entry.toJson();
    final merged = Map<String, dynamic>.of(original)..addAll(updated);
    if (entry is FileMetadata) {
      for (final field in entry.extensionFields.keys) {
        if (original.containsKey(field)) merged[field] = original[field];
      }
    }
    if (entry is FileMetadata) {
      merged.remove(entry.chunkRefs == null ? 'chunkRefs' : 'chunks');
    }
    for (final field in [
      'fav',
      'trash',
      'preview',
      'encryption',
      'storage',
      'checksums',
      'previousVersions',
      'versions',
      'folderColor',
      'deviceType',
    ]) {
      if (!updated.containsKey(field)) merged.remove(field);
    }
    final samePayload =
        entry is! FileMetadata ||
        (original['fileId'] == entry.fileId &&
            original['threadId'] == entry.threadId &&
            original['batchId'] == entry.batchId);
    for (final field in ['preview', 'encryption']) {
      if (!samePayload) continue;
      if (original[field] is Map && updated[field] is Map) {
        final nested = Map<String, dynamic>.from(original[field] as Map)
          ..addAll(Map<String, dynamic>.from(updated[field] as Map));
        final optional = field == 'preview'
            ? ['thumbnailMessageId', 'thumbnailRef', 'messageId', 'video480p']
            : ['keyId'];
        for (final key in optional) {
          if (!(updated[field] as Map).containsKey(key)) nested.remove(key);
        }
        if (field == 'preview' &&
            (original[field] as Map)['video480p'] is Map &&
            (updated[field] as Map)['video480p'] is Map) {
          nested['video480p'] = {
            ...(original[field] as Map)['video480p'] as Map,
            ...(updated[field] as Map)['video480p'] as Map,
          };
          final video = nested['video480p'] as Map;
          video.remove(
            (updated[field] as Map)['video480p'].containsKey('chunkRefs')
                ? 'chunks'
                : 'chunkRefs',
          );
        }
        merged[field] = nested;
      }
    }
    if (entry is FileMetadata && entry.previousVersions.isNotEmpty) {
      final documents = <String, Map<String, dynamic>>{
        if (original['fileId'] is String)
          original['fileId'] as String: original,
        for (final old
            in (original['previousVersions'] as List? ?? const [])
                .whereType<Map>())
          if (old['fileId'] is String)
            old['fileId'] as String: Map<String, dynamic>.from(old),
      };
      final legacy = entry.previousVersions.where(
        (v) => v.fileId != entry.fileId,
      );
      if (legacy.isNotEmpty) {
        merged['previousVersions'] = [
          for (final version in legacy)
            mergeEntryJson(documents[version.fileId] ?? {}, version),
        ];
      }
      final oldVersions = <String, Map<String, dynamic>>{
        if (original['versionId'] is String)
          original['versionId'] as String: original,
        if ((original['versionId'] == null || original['versionId'] == '') &&
            original['fileId'] is String)
          FileMetadata.fromJson(original).toOrganessoniumFile().versionIdentity:
              original,
        for (final wrapper
            in (original['versions'] as List? ?? const []).whereType<Map>())
          if (wrapper['versionId'] is String && wrapper['payload'] is Map)
            wrapper['versionId'] as String: Map<String, dynamic>.from(
              wrapper['payload'] as Map,
            ),
      };
      final canonical = entry.previousVersions
          .where((v) => v.fileId == entry.fileId)
          .toList();
      if (canonical.isNotEmpty) {
        merged['versions'] = [
          for (final version in canonical.reversed)
            {
              'versionId': version.versionId,
              'archivedAt': (version.archivedAt ?? version.uploadedAt)
                  .toUtc()
                  .toIso8601String(),
              'payload':
                  mergeEntryJson(oldVersions[version.versionId] ?? {}, version)
                    ..remove('versions')
                    ..remove('previousVersions')
                    ..remove('sync')
                    ..remove('trash')
                    ..remove('fav'),
            },
        ];
      }
    }
    return merged;
  }

  Future<MetadataSendPayload> serializeForDiscord(MetadataEntry entry) async {
    validate(entry);
    return serializeJsonForDiscord(entry.toJson());
  }

  Future<MetadataSendPayload> serializeJsonForDiscord(
    Map<String, Object?> json,
  ) async {
    final inline = await codec.encode(jsonEncode(json));
    if (inline.length <= inlineLimit) {
      return MetadataSendPayload.inline(inline);
    }
    return MetadataSendPayload.attachment(
      content: 'metadata',
      attachmentFileName: 'metadata.json',
      attachmentBody: inline,
    );
  }

  Future<String> toInlineJson(MetadataEntry entry) async {
    validate(entry);
    return codec.encode(metadataInlineJson(entry));
  }

  Future<String> toAttachmentJson(MetadataEntry entry) async {
    validate(entry);
    return codec.encode(metadataAttachmentJson(entry));
  }

  MetadataEntry? tryParseInline(String content) {
    final json = tryParseJson(content);
    if (json == null) return null;
    try {
      return parseMap(json);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? tryParseJson(String content) {
    final text = content.trim();
    if (text.isEmpty || !text.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      return null;
    }
  }

  Future<MetadataEntry?> readMessage({
    required String content,
    required List<MetadataAttachmentReference> attachments,
    required MetadataAttachmentLoader loadAttachment,
  }) async {
    final json = await readJsonMessage(
      content: content,
      attachments: attachments,
      loadAttachment: loadAttachment,
    );
    if (json == null || !{'file', 'folder'}.contains(json['entryType'])) {
      return null;
    }
    return parseMap(json);
  }

  Future<Map<String, dynamic>?> readJsonMessage({
    required String content,
    required List<MetadataAttachmentReference> attachments,
    required MetadataAttachmentLoader loadAttachment,
  }) async {
    final inline = await readJsonContent(content);
    if (inline != null) return inline;
    final attachment = attachments.where(_isMetadataAttachment).firstOrNull;
    if (attachment == null) return null;
    final body = await loadAttachment(attachment);
    if (body == null) return null;
    MetadataCodec.parseObject(body);
    return readJsonContent(body);
  }

  Future<Map<String, dynamic>?> readJsonContent(String content) async {
    if (!content.trimLeft().startsWith('{')) return null;
    final encrypted = codec.isEncrypted(content);
    final json = MetadataCodec.parseObject(await codec.decode(content));
    if (encrypted) {
      try {
        switch (json['entryType']) {
          case 'file' || 'folder':
            if (json['schemaVersion'] != organessoniumMetadataSchemaVersion) {
              throw const FormatException();
            }
            parseMap(json);
          case folderIndexEntryType:
            if (json['schemaVersion'] ==
                legacyFolderIndexManifestSchemaVersion) {
              FolderIndexManifest.fromJson(json);
            } else {
              FolderIndexEntry.fromMappingJson(
                json,
                namesMessageId: 'validation',
              );
            }
          case folderIndexHeaderEntryType:
            if (json['schemaVersion'] != folderIndexSchemaVersion ||
                json['folderId'] is! String ||
                (json['folderId'] as String).isEmpty ||
                json['parentFolderId'] is! String ||
                (json['parentFolderId'] as String).isEmpty ||
                json['name'] is! String) {
              throw const FormatException();
            }
          case SerialMessageEnvelope.entryType:
            if (SerialMessageEnvelope.tryParse(jsonEncode(json)) == null) {
              throw const FormatException();
            }
          case 'payloadReference':
            if (json['schemaVersion'] != 1 || json['content'] is! String) {
              throw const FormatException();
            }
        }
      } catch (_) {
        throw const MetadataCodecException(MetadataError.invalidPlaintextJson);
      }
    }
    return json;
  }

  MetadataEntry parseMap(Map<String, dynamic> json) {
    final entryType = json['entryType']?.toString();
    final entry = switch (entryType) {
      'file' => FileMetadata.fromJson(json),
      'folder' => FolderMetadata.fromJson(json),
      _ => throw const MetadataValidationException(
        'Metadata missing entryType.',
      ),
    };
    validate(entry);
    return entry;
  }

  void validate(MetadataEntry entry) {
    if (entry is FileMetadata) {
      _require(entry.fileId, 'fileId');
      _require(entry.threadId, 'threadId');
      _require(entry.name, 'name');
      _require(entry.batchId, 'batchId');
      if (entry.sizeBytes < 0) {
        throw const MetadataValidationException('Invalid sizeBytes.');
      }
      entry.storage?.validate();
      entry.checksums?.validate(
        entry.sizeBytes,
        chunkCount: entry.chunkRefs?.length ?? entry.chunks.length,
      );
      entry.preview?.thumbnailRef?.validate();
      if (entry.storage?.isShared == true &&
          (entry.chunkRefs == null ||
              entry.encryption.isLegacy ||
              entry.versionId.isEmpty)) {
        throw const MetadataValidationException(
          'Incomplete shared file metadata.',
        );
      }
      if (entry.chunkRefs != null) {
        ChunkReference.validate(entry.chunkRefs!, legacyMessages: entry.chunks);
      } else if (entry.chunks.isEmpty) {
        throw const MetadataValidationException('File metadata needs chunks.');
      }
      final video = entry.preview?.video480p;
      if (video?.chunkRefs != null) {
        ChunkReference.validate(
          video!.chunkRefs!,
          legacyMessages: video.chunks,
        );
      } else if (video != null && video.chunks.isEmpty) {
        throw const MetadataValidationException('480p preview needs chunks.');
      }
      if (!entry.encryption.isValid) {
        throw const MetadataValidationException('Invalid encryption metadata.');
      }
      final versionIds = {
        entry.versionId.isEmpty ? entry.fileId : entry.versionId,
      };
      for (final version in entry.previousVersions) {
        if (version.previousVersions.isNotEmpty ||
            !versionIds.add(
              version.versionId.isEmpty ? version.fileId : version.versionId,
            ) ||
            (version.fileId == entry.fileId &&
                (entry.versionId.isEmpty ||
                    version.versionId.isEmpty ||
                    version.archivedAt == null))) {
          throw const MetadataValidationException(
            'Invalid file version history.',
          );
        }
        validate(version);
      }
      return;
    }
    if (entry is FolderMetadata) {
      _require(entry.folderId, 'folderId');
      _require(entry.name, 'name');
      return;
    }
    throw const MetadataValidationException('Unknown metadata entry.');
  }

  bool _isMetadataAttachment(MetadataAttachmentReference attachment) {
    return attachment.fileName.trim().toLowerCase() == 'metadata.json';
  }

  void _require(String value, String field) {
    if (value.trim().isEmpty) {
      throw MetadataValidationException('Metadata field $field is required.');
    }
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

extension _EmptyString on String {
  String? ifEmptyNull() => isEmpty ? null : this;
}
