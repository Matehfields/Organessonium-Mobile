import 'package:flutter/foundation.dart';

import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/synced_device_tree.dart';
import '../state/app_state.dart';

abstract interface class SyncedDevicesMetadataSource {
  Future<List<OrganessoniumFile>> loadMetadata();
}

class AppStateSyncedDevicesMetadataSource
    implements SyncedDevicesMetadataSource {
  AppStateSyncedDevicesMetadataSource(this._state);

  final AppState _state;

  @override
  Future<List<OrganessoniumFile>> loadMetadata() {
    return _state.loadSynchronizedMetadataFromDiscord();
  }
}

class SyncedDevicesService {
  SyncedDevicesService(this._source);

  final SyncedDevicesMetadataSource _source;

  Future<List<SyncedDevice>> loadDevices() async {
    final metadata = await _source.loadMetadata();
    return buildTree(metadata);
  }

  @visibleForTesting
  List<SyncedDevice> buildTree(Iterable<OrganessoniumFile> metadata) {
    final entriesById = <String, OrganessoniumFile>{};
    for (final entry in metadata) {
      entriesById[entry.id] = entry;
    }

    final folders = entriesById.values
        .where((entry) => entry.isFolder)
        .toList(growable: false);
    final files = entriesById.values
        .where((entry) => entry.isFile)
        .toList(growable: false);

    final foldersByParent = <String, List<OrganessoniumFile>>{};
    for (final folder in folders) {
      foldersByParent.putIfAbsent(folder.parentFolderId, () => []).add(folder);
    }

    final filesByParent = <String, List<OrganessoniumFile>>{};
    for (final file in files) {
      filesByParent.putIfAbsent(file.parentFolderId, () => []).add(file);
    }

    final deviceRoots = folders.where(
      (entry) => entry.parentFolderId == organessoniumSynchronizedRootFolderId,
    );

    final devices =
        deviceRoots
            .map((root) {
              final visiting = <String>{};
              final childFolders = _buildFolders(
                root.id,
                foldersByParent,
                filesByParent,
                visiting,
              );
              final directFiles = _sorted(filesByParent[root.id] ?? const []);
              return SyncedDevice(
                rootFolder: root,
                folders: childFolders,
                files: directFiles,
              );
            })
            .toList(growable: false)
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );

    debugPrint('[SyncedDevices] devices=${devices.length}');
    return List.unmodifiable(devices);
  }

  List<SyncedFolder> _buildFolders(
    String parentId,
    Map<String, List<OrganessoniumFile>> foldersByParent,
    Map<String, List<OrganessoniumFile>> filesByParent,
    Set<String> visiting,
  ) {
    final children = _sorted(foldersByParent[parentId] ?? const []);
    return children
        .map((folder) {
          if (!visiting.add(folder.id)) {
            throw StateError('Ciclo de pastas sincronizadas em ${folder.id}.');
          }
          final result = SyncedFolder(
            metadata: folder,
            childFolders: _buildFolders(
              folder.id,
              foldersByParent,
              filesByParent,
              visiting,
            ),
            files: _sorted(filesByParent[folder.id] ?? const []),
          );
          visiting.remove(folder.id);
          return result;
        })
        .toList(growable: false);
  }

  List<OrganessoniumFile> _sorted(List<OrganessoniumFile> entries) {
    final sorted = List<OrganessoniumFile>.of(entries);
    sorted.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return sorted;
  }
}
