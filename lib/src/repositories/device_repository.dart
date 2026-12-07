import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/synchronized_device.dart';
import '../services/debug_log_service.dart';
import '../state/app_state.dart';
import '../utils/path_rules.dart';

abstract interface class DeviceMetadataSource {
  Future<void> refresh();

  Future<bool> loadFolder({
    required String folderId,
    required String folderPath,
  });

  bool isFolderLoaded(String folderId);

  List<OrganessoniumFile> childrenOf(String parentFolderId);
}

class AppStateDeviceMetadataSource implements DeviceMetadataSource {
  const AppStateDeviceMetadataSource(this.state);

  final AppState state;

  @override
  Future<void> refresh() => state.refreshFiles();

  @override
  List<OrganessoniumFile> childrenOf(String parentFolderId) {
    return state.synchronizedItems(parentFolderId);
  }

  @override
  bool isFolderLoaded(String folderId) => state.isFolderLoaded(folderId);

  @override
  Future<bool> loadFolder({
    required String folderId,
    required String folderPath,
  }) {
    if (state.isFolderLoaded(folderId)) {
      return Future.value(true);
    }
    return state.loadFolderContents(folderId: folderId, folderPath: folderPath);
  }
}

class DeviceRepository {
  DeviceRepository(this._source);

  final DeviceMetadataSource _source;

  Future<List<SynchronizedDevice>> refreshDevices() async {
    await _source.refresh();
    return loadDevices();
  }

  Future<DeviceFolderContents> refreshContents(OrganessoniumFile parent) async {
    await _source.refresh();
    return loadContents(parent);
  }

  Future<List<SynchronizedDevice>> loadDevices() async {
    final loaded = await _source.loadFolder(
      folderId: organessoniumSynchronizedRootFolderId,
      folderPath: organessoniumSynchronizedRootPath,
    );
    final rootEntries = _source.childrenOf(
      organessoniumSynchronizedRootFolderId,
    );
    _throwWhenFolderCouldNotBeLoaded(
      folderId: organessoniumSynchronizedRootFolderId,
      loaded: loaded,
      knownChildren: rootEntries,
    );

    final devices =
        rootEntries
            .where((entry) => entry.isFolder)
            .map((entry) => SynchronizedDevice(folder: entry))
            .toList(growable: false)
          ..sort(_compareDevices);

    _log('devices.loaded', {
      'count': devices.length,
      'rootEntries': rootEntries.length,
    });
    for (final device in devices) {
      _log('devices.device', {
        'deviceId': device.id,
        'deviceName': device.name,
        'deviceType': device.type?.name ?? 'unknown',
      });
    }
    return List.unmodifiable(devices);
  }

  Future<DeviceFolderContents> loadContents(OrganessoniumFile parent) async {
    if (!parent.isFolder) {
      throw ArgumentError.value(parent.id, 'parent', 'Must be a folder.');
    }
    final folderPath = PathRules.childPath(
      parentPath: parent.path,
      childName: parent.name,
    );
    final loaded = await _source.loadFolder(
      folderId: parent.id,
      folderPath: folderPath,
    );
    final children = _source.childrenOf(parent.id);
    _throwWhenFolderCouldNotBeLoaded(
      folderId: parent.id,
      loaded: loaded,
      knownChildren: children,
    );

    final folders = children.where((entry) => entry.isFolder).toList();
    final files = children.where((entry) => entry.isFile).toList();
    folders.sort(_compareEntries);
    files.sort(_compareEntries);

    _log('devices.folder', {
      'folderId': parent.id,
      'folderName': parent.name,
      'parentFolderId': parent.parentFolderId,
      'folders': folders.length,
      'files': files.length,
      'entries': children.length,
    });
    return DeviceFolderContents(parent: parent, folders: folders, files: files);
  }

  void _throwWhenFolderCouldNotBeLoaded({
    required String folderId,
    required bool loaded,
    required List<OrganessoniumFile> knownChildren,
  }) {
    if (loaded ||
        _source.isFolderLoaded(folderId) ||
        knownChildren.isNotEmpty) {
      return;
    }
    throw StateError('Could not load synchronized folder $folderId.');
  }

  int _compareDevices(SynchronizedDevice left, SynchronizedDevice right) {
    return _compareEntries(left.folder, right.folder);
  }

  int _compareEntries(OrganessoniumFile left, OrganessoniumFile right) {
    return left.name.toLowerCase().compareTo(right.name.toLowerCase());
  }

  void _log(String event, Map<String, Object?> fields) {
    if (!kDebugMode) {
      return;
    }
    unawaited(
      DebugLogService.instance.writeBatch([
        {
          'ts': DateTime.now().toUtc().toIso8601String(),
          'event': event,
          ...fields,
        },
      ]),
    );
  }
}
