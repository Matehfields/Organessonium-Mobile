import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../models/folder_serial.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/shared_storage_record.dart';
import '../models/trash_metadata.dart';
import '../utils/path_rules.dart';

typedef LibrarySearchResult = ({
  List<OrganessoniumFile> entries,
  bool complete,
});

/// Search projection of the authenticated, folder-sharded index on disk.
class LibrarySearchCatalog {
  static const excludedFolders = {
    organessoniumTrashFolderId,
    organessoniumSynchronizedRootFolderId,
    favoritesSerialId,
    storageJournalFolderId,
  };
  final _folders = <String, _SearchFolder>{};

  FolderSerial? serial(String folderId) => _folders[folderId]?.serial;

  OrganessoniumFile? findFile(String id, {required Set<String> hiddenIds}) {
    final pending = [organessoniumRootFolderId];
    final visited = <String>{};
    while (pending.isNotEmpty) {
      final folderId = pending.removeLast();
      if (!visited.add(folderId)) continue;
      final children = _folders[folderId]?.serial.children ?? const [];
      for (final entry in children) {
        if (entry.parentFolderId != folderId ||
            excludedFolders.contains(entry.id) ||
            hiddenIds.contains(entry.id)) {
          continue;
        }
        if (entry.isFolder) {
          pending.add(entry.id);
          continue;
        }
        if (entry.id == id || entry.namesMessageId == id) {
          return entry.toFile(parentPath: '/');
        }
      }
    }
    return null;
  }

  void remember(FolderSerial serial) {
    _folders.putIfAbsent(serial.folderId, () => _SearchFolder(serial));
  }

  void update(String folderId, FolderSerial? serial) {
    if (serial == null) {
      _folders.remove(folderId);
    } else if (!excludedFolders.contains(folderId)) {
      _folders[folderId] = _SearchFolder(serial);
    }
  }

  void clear() => _folders.clear();

  LibrarySearchResult search(
    LibrarySearchQuery query, {
    required Set<String> hiddenIds,
  }) {
    final pending = [(id: organessoniumRootFolderId, path: '/')];
    final visited = <String>{};
    final matches = <String, OrganessoniumFile>{};
    var complete = true;
    for (var i = 0; i < pending.length; i++) {
      final location = pending[i];
      if (!visited.add(location.id)) continue;
      final folder = _folders[location.id];
      if (folder == null) {
        complete = false;
        continue;
      }
      final path = LibrarySearchQuery.normalize(location.path);
      for (final row in folder.rows) {
        final entry = row.entry;
        if (entry.parentFolderId != location.id ||
            excludedFolders.contains(entry.id) ||
            hiddenIds.contains(entry.id)) {
          continue;
        }
        if (query.matches(row.name, path, row.extension, row.type)) {
          matches.putIfAbsent(
            entry.id,
            () => entry.toFile(parentPath: location.path),
          );
        }
        if (entry.isFolder) {
          pending.add((
            id: entry.id,
            path: PathRules.childPath(
              parentPath: location.path,
              childName: entry.name,
            ),
          ));
        }
      }
    }
    return (
      entries: matches.values.toList(growable: false),
      complete: complete,
    );
  }
}

/// Matches names and paths and recognizes ext:, type: and path: filters.
class LibrarySearchQuery {
  LibrarySearchQuery(String raw) {
    final name = <String>[];
    for (final word in normalize(raw.trim()).split(_space)) {
      if (word.startsWith('ext:') && word.length > 4) {
        _extension = word.substring(4).replaceFirst(_dot, '');
      } else if (word.startsWith('type:') && word.length > 5) {
        _type = word.substring(5);
      } else if (word.startsWith('path:') && word.length > 5) {
        _path = word.substring(5);
      } else {
        name.add(word);
      }
    }
    _text = name.join(' ');
  }

  static final _space = RegExp(r'\s+');
  static final _dot = RegExp(r'^\.');
  static final _nonAscii = RegExp(r'[^\x00-\x7F]');

  static String normalize(String value) {
    final lower = value.toLowerCase();
    return _nonAscii.hasMatch(lower) ? unicode.nfc(lower) : lower;
  }

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  late final String _text;
  String? _extension;
  String? _type;
  String? _path;

  bool matches(String name, String path, String extension, String type) =>
      (_text.isEmpty || name.contains(_text) || path.contains(_text)) &&
      (_extension == null || _extension == extension) &&
      (_type == null || type == _type || type.startsWith('$_type/')) &&
      (_path == null || path.contains(_path!));

  bool matchesFile(OrganessoniumFile file) => matches(
    normalize(file.name),
    normalize(file.path),
    file.extension.toLowerCase(),
    file.isFolder ? 'folder' : file.mimeType.toLowerCase(),
  );
}

class _SearchFolder {
  _SearchFolder(this.serial)
    : rows = [
        for (final entry in serial.children)
          (
            entry: entry,
            name: LibrarySearchQuery.normalize(entry.name),
            extension: LibrarySearchQuery.extensionOf(entry.name),
            type: entry.isFolder ? 'folder' : entry.mimeType.toLowerCase(),
          ),
      ];

  final FolderSerial serial;
  final List<
    ({FolderSerialEntry entry, String name, String extension, String type})
  >
  rows;
}
