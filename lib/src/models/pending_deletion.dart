import '../utils/path_rules.dart';
import 'organessonium_file.dart';

class PendingDeletionEntry {
  const PendingDeletionEntry({
    required this.id,
    required this.name,
    required this.threadId,
    required this.namesMessageId,
    required this.path,
    required this.parentFolderId,
    required this.isFolder,
    this.approvedVersion = '',
    this.previousVersions = const [],
  });

  final String id;
  final String name;
  final String threadId;
  final String namesMessageId;
  final String path;
  final String parentFolderId;
  final bool isFolder;
  final String approvedVersion;
  final List<OrganessoniumFile> previousVersions;

  factory PendingDeletionEntry.fromFile(OrganessoniumFile file) {
    return PendingDeletionEntry(
      id: file.id,
      name: file.name,
      threadId: file.threadId,
      namesMessageId: file.namesMessageId,
      path: PathRules.normalize(file.path),
      parentFolderId: file.parentFolderId,
      isFolder: file.isFolder,
      approvedVersion:
          file.isFile && (file.versionId.isNotEmpty || file.hasPayloadChunks)
          ? file.versionIdentity
          : '',
      previousVersions: file.previousVersions,
    );
  }

  OrganessoniumFile toFile() {
    return OrganessoniumFile(
      id: id,
      name: name,
      threadId: threadId,
      namesMessageId: namesMessageId,
      path: path,
      parentFolderId: parentFolderId,
      type: isFolder
          ? OrganessoniumEntryType.folder
          : OrganessoniumEntryType.file,
      sizeBytes: 0,
      uploadedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      status: OrganessoniumFileStatus.metadataOnly,
      versionId: approvedVersion,
      previousVersions: previousVersions,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      if (threadId.isNotEmpty) 'threadId': threadId,
      if (namesMessageId.isNotEmpty) 'namesMessageId': namesMessageId,
      'path': path,
      'parentFolderId': parentFolderId,
      if (isFolder) 'folder': true,
      if (approvedVersion.isNotEmpty) 'approvedVersion': approvedVersion,
      if (previousVersions.isNotEmpty)
        'previousVersions': [
          for (final version in previousVersions)
            version.copyWith(namesMessageId: '').toMap(),
        ],
    };
  }

  factory PendingDeletionEntry.fromJson(Map<String, dynamic> json) {
    return PendingDeletionEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      threadId: json['threadId']?.toString() ?? '',
      namesMessageId: json['namesMessageId']?.toString() ?? '',
      path: PathRules.normalize(json['path']?.toString()),
      parentFolderId: json['parentFolderId']?.toString() ?? 'root',
      isFolder: json['folder'] == true,
      approvedVersion: json['approvedVersion']?.toString() ?? '',
      previousVersions: [
        for (final version in json['previousVersions'] as List? ?? const [])
          OrganessoniumFile.fromMap(Map<String, Object?>.from(version as Map)),
      ],
    );
  }
}

class PendingDeletionBatch {
  const PendingDeletionBatch({
    required this.transferId,
    required this.title,
    required this.createdAt,
    required this.entries,
    this.completedIds = const {},
    this.lastError = '',
    this.hiddenFromHistory = false,
    this.needsConfirmation = false,
  });

  final String transferId;
  final String title;
  final DateTime createdAt;
  final List<PendingDeletionEntry> entries;
  final Set<String> completedIds;
  final String lastError;
  final bool hiddenFromHistory;
  final bool needsConfirmation;

  int get completedCount => completedIds.length;
  bool get isComplete => completedIds.length >= entries.length;

  PendingDeletionBatch copyWith({
    Set<String>? completedIds,
    String? lastError,
    bool? hiddenFromHistory,
    bool? needsConfirmation,
  }) {
    return PendingDeletionBatch(
      transferId: transferId,
      title: title,
      createdAt: createdAt,
      entries: entries,
      completedIds: completedIds ?? this.completedIds,
      lastError: lastError ?? this.lastError,
      hiddenFromHistory: hiddenFromHistory ?? this.hiddenFromHistory,
      needsConfirmation: needsConfirmation ?? this.needsConfirmation,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'transferId': transferId,
      'title': title,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'entries': entries.map((entry) => entry.toJson()).toList(),
      if (completedIds.isNotEmpty)
        'completedIds': completedIds.toList()..sort(),
      if (lastError.isNotEmpty) 'lastError': lastError,
      if (hiddenFromHistory) 'hiddenFromHistory': true,
      if (needsConfirmation) 'needsConfirmation': true,
    };
  }

  factory PendingDeletionBatch.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'];
    final rawCompleted = json['completedIds'];
    return PendingDeletionBatch(
      transferId: json['transferId']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      entries: rawEntries is List
          ? rawEntries
                .whereType<Map>()
                .map(
                  (entry) => PendingDeletionEntry.fromJson(
                    entry.map((key, value) => MapEntry(key.toString(), value)),
                  ),
                )
                .where((entry) => entry.id.isNotEmpty)
                .toList(growable: false)
          : const [],
      completedIds: rawCompleted is List
          ? rawCompleted.map((value) => value.toString()).toSet()
          : const {},
      lastError: json['lastError']?.toString() ?? '',
      hiddenFromHistory: json['hiddenFromHistory'] == true,
      needsConfirmation: json['needsConfirmation'] == true,
    );
  }
}
