import 'dart:collection';

import 'folder_serial.dart';

/// The cross-client mapping message format used by the current desktop and
/// mobile storage implementations.
const int folderIndexSchemaVersion = 2;

/// The aggregate manifest written by early Flutter builds. It remains readable
/// so existing mobile-only repositories are not made inaccessible.
const int legacyFolderIndexManifestSchemaVersion = 1;
const String folderIndexEntryType = 'folderIndex';
const String folderIndexHeaderEntryType = 'folderIndexHeader';

class FolderIndexEntry {
  const FolderIndexEntry({
    required this.folderId,
    required this.threadId,
    this.serialMessageId = '',
    this.serialSha256 = '',
    this.namesMessageId = '',
  });

  final String folderId;
  final String threadId;
  final String serialMessageId;
  final String serialSha256;

  /// Discord message that owns this mapping. This is local lookup state and is
  /// intentionally not serialized into the public metadata JSON.
  final String namesMessageId;

  bool get isFavorites => folderId == favoritesSerialId;

  FolderIndexEntry copyWith({
    String? threadId,
    String? serialMessageId,
    String? serialSha256,
    String? namesMessageId,
  }) {
    return FolderIndexEntry(
      folderId: folderId,
      threadId: threadId ?? this.threadId,
      serialMessageId: serialMessageId ?? this.serialMessageId,
      serialSha256: serialSha256 ?? this.serialSha256,
      namesMessageId: namesMessageId ?? this.namesMessageId,
    );
  }

  Map<String, Object?> toJson() => {
    'folderId': folderId,
    if (threadId.isNotEmpty) 'threadId': threadId,
    if (serialMessageId.isNotEmpty) 'serialMessageId': serialMessageId,
    if (serialSha256.isNotEmpty) 'serialSha256': serialSha256,
  };

  /// Serializes one current `folderIndex` message in the `names` channel.
  Map<String, Object?> toMappingJson() => {
    'schemaVersion': folderIndexSchemaVersion,
    'entryType': folderIndexEntryType,
    ...toJson(),
  };

  factory FolderIndexEntry.fromJson(Map<String, dynamic> json) {
    final entry = FolderIndexEntry(
      folderId: _required(json['folderId'], 'folderId'),
      threadId: _optional(json['threadId']),
      serialMessageId: _optional(json['serialMessageId']),
      serialSha256: _optional(json['serialSha256']).toLowerCase(),
    );
    entry._validate();
    return entry;
  }

  factory FolderIndexEntry.fromMappingJson(
    Map<String, dynamic> json, {
    required String namesMessageId,
  }) {
    if (json['entryType']?.toString() != folderIndexEntryType ||
        _schemaVersion(json['schemaVersion']) != folderIndexSchemaVersion) {
      throw const FolderIndexValidationException(
        'Invalid folder index mapping.',
      );
    }
    final entry = FolderIndexEntry(
      folderId: _required(json['folderId'], 'folderId'),
      threadId: _optional(json['threadId']),
      serialMessageId: _optional(json['serialMessageId']),
      serialSha256: _optional(json['serialSha256']).toLowerCase(),
      namesMessageId: _required(namesMessageId, 'namesMessageId'),
    );
    entry._validate();
    return entry;
  }

  void _validate() {
    if (folderId.trim().isEmpty) {
      throw const FolderIndexValidationException(
        'Folder index entry requires folderId.',
      );
    }
    if (!isFavorites && threadId.isEmpty) {
      throw const FolderIndexValidationException(
        'Folder index entry requires threadId.',
      );
    }
    if (serialSha256.isNotEmpty &&
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(serialSha256)) {
      throw const FolderIndexValidationException('Invalid serial SHA-256.');
    }
    if ((serialMessageId.isEmpty) != (serialSha256.isEmpty)) {
      throw const FolderIndexValidationException(
        'Folder serial message and SHA-256 must be stored together.',
      );
    }
  }
}

class FolderIndexManifest {
  FolderIndexManifest(Iterable<FolderIndexEntry> entries)
    : _entries = Map.unmodifiable(_validatedEntries(entries));

  final Map<String, FolderIndexEntry> _entries;

  UnmodifiableMapView<String, FolderIndexEntry> get entries =>
      UnmodifiableMapView(_entries);

  FolderIndexEntry? operator [](String folderId) => _entries[folderId.trim()];

  FolderIndexManifest upsert(FolderIndexEntry entry) {
    final next = Map<String, FolderIndexEntry>.of(_entries)
      ..[entry.folderId] = entry;
    return FolderIndexManifest(next.values);
  }

  FolderIndexManifest remove(String folderId) {
    final next = Map<String, FolderIndexEntry>.of(_entries)
      ..remove(folderId.trim());
    return FolderIndexManifest(next.values);
  }

  Map<String, Object?> toJson() {
    final values = _entries.values.toList(growable: false)
      ..sort((left, right) => left.folderId.compareTo(right.folderId));
    return {
      'schemaVersion': legacyFolderIndexManifestSchemaVersion,
      'entryType': folderIndexEntryType,
      'folders': values.map((entry) => entry.toJson()).toList(growable: false),
    };
  }

  factory FolderIndexManifest.fromJson(Map<String, dynamic> json) {
    if (json['entryType']?.toString() != folderIndexEntryType ||
        _schemaVersion(json['schemaVersion']) !=
            legacyFolderIndexManifestSchemaVersion) {
      throw const FolderIndexValidationException(
        'Invalid folder index manifest.',
      );
    }
    final rawEntries = json['folders'];
    if (rawEntries is! List) {
      throw const FolderIndexValidationException(
        'Folder index entries are missing.',
      );
    }
    return FolderIndexManifest(
      rawEntries.map((value) {
        if (value is! Map) {
          throw const FolderIndexValidationException(
            'Invalid folder index entry.',
          );
        }
        return FolderIndexEntry.fromJson(
          value.map((key, item) => MapEntry(key.toString(), item)),
        );
      }),
    );
  }

  static Map<String, FolderIndexEntry> _validatedEntries(
    Iterable<FolderIndexEntry> entries,
  ) {
    final result = <String, FolderIndexEntry>{};
    for (final entry in entries) {
      entry._validate();
      if (result.containsKey(entry.folderId)) {
        throw FolderIndexValidationException(
          'Duplicate folder index entry: ${entry.folderId}.',
        );
      }
      result[entry.folderId] = entry;
    }
    return result;
  }
}

class FolderIndexValidationException implements Exception {
  const FolderIndexValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

String _required(Object? value, String field) {
  final text = _optional(value);
  if (text.isEmpty) {
    throw FolderIndexValidationException(
      'Folder index field $field is required.',
    );
  }
  return text;
}

String _optional(Object? value) => value?.toString().trim() ?? '';

int? _schemaVersion(Object? value) {
  if (value is int) return value;
  return int.tryParse(value?.toString().trim() ?? '');
}
