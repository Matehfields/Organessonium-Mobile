import '../models/folder_index.dart';
import '../models/organessonium_file.dart';

class MaintenanceIndexAudit {
  const MaintenanceIndexAudit({
    required this.completedAt,
    required this.folders,
    required this.files,
    required this.filesWithPayload,
    required this.duplicateRecords,
    required this.wrongDestinations,
    required this.orphanRecords,
    required this.serialDifferences,
    required this.unverified,
    required this.pendingOperations,
    required this.journalMessages,
  });

  final DateTime completedAt;
  final int folders, files, filesWithPayload;
  final int duplicateRecords, wrongDestinations, orphanRecords;
  final int serialDifferences, unverified, pendingOperations;
  final int? journalMessages;
}

/// Compact references from complete reads in the current maintenance pass.
/// These observations are for the audit only and never authorize deletion.
class MaintenanceMetadataSnapshot {
  final _folders =
      <String, ({String threadId, MaintenanceMetadataReferences references})>{};

  void record(
    String folderId,
    String threadId,
    List<OrganessoniumFile> entries,
  ) {
    final references = MaintenanceMetadataReferences();
    for (final entry in entries) {
      references.add(entry);
    }
    _folders[folderId] = (threadId: threadId, references: references);
  }

  MaintenanceMetadataReferences? forMapping(FolderIndexEntry mapping) {
    final observed = _folders[mapping.folderId];
    return observed?.threadId == mapping.threadId ? observed?.references : null;
  }
}

class MaintenanceMetadataReferences {
  final folderIds = <String>{};
  final folders = <String, OrganessoniumFile>{};
  final entries = <String, String>{};
  final files =
      <
        String,
        ({
          String threadId,
          List<String> messages,
          Map<String, Set<String>> attachments,
        })
      >{};
  final messages = <String, Set<String>>{};
  final attachments = <String, Map<String, Set<String>>>{};

  void add(OrganessoniumFile entry) {
    entries.putIfAbsent(entry.id, () => entry.namesMessageId);
    if (entry.isFolder) {
      folderIds.add(entry.id);
      folders.putIfAbsent(entry.id, () => entry);
      return;
    }
    final chunks = <String, Set<String>>{};
    for (final ref in entry.chunkRefs ?? const []) {
      chunks.putIfAbsent(ref.messageId, () => {}).add(ref.attachmentId);
    }
    files.putIfAbsent(
      entry.id,
      () => (
        threadId: entry.threadId,
        messages: entry.chunkRefs == null ? entry.chunkMessageIds : const [],
        attachments: chunks,
      ),
    );
    for (final version in [entry, ...entry.previousVersions]) {
      if (version.threadId.isEmpty) continue;
      messages.putIfAbsent(version.threadId, () => {}).addAll([
        ...version.chunkMessageIds,
        if (version.previewMessageId.isNotEmpty) version.previewMessageId,
        if (version.videoPreviewMessageId.isNotEmpty)
          version.videoPreviewMessageId,
        ...version.videoPreviewChunkMessageIds,
      ]);
      final byMessage = attachments.putIfAbsent(version.threadId, () => {});
      for (final ref in [
        ...?version.chunkRefs,
        ...?version.videoPreviewChunkRefs,
      ]) {
        byMessage.putIfAbsent(ref.messageId, () => {}).add(ref.attachmentId);
      }
      if (version.thumbnailRef case final thumbnail?) {
        byMessage
            .putIfAbsent(thumbnail.messageId, () => {})
            .add(thumbnail.attachmentId);
      }
    }
  }

  void merge(MaintenanceMetadataReferences other) {
    folderIds.addAll(other.folderIds);
    folders.addAll(other.folders);
    files.addAll(other.files);
    for (final entry in other.messages.entries) {
      messages.putIfAbsent(entry.key, () => {}).addAll(entry.value);
    }
    for (final thread in other.attachments.entries) {
      final byMessage = attachments.putIfAbsent(thread.key, () => {});
      for (final message in thread.value.entries) {
        byMessage.putIfAbsent(message.key, () => {}).addAll(message.value);
      }
    }
  }
}
