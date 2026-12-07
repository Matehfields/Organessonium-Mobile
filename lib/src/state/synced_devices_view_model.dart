import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/synced_device_tree.dart';
import '../services/debug_log_service.dart';
import '../services/synced_devices_service.dart';

enum SyncedDevicesViewStatus { loading, empty, loaded, error }

class SyncedDevicesViewModel extends ChangeNotifier {
  SyncedDevicesViewModel(this._service);

  final SyncedDevicesService _service;
  final Map<String, _SyncedNode> _nodes = {};
  final List<String> _navigation = [];
  List<SyncedDevice> _devices = const [];
  SyncedDevicesViewStatus _status = SyncedDevicesViewStatus.loading;
  Object? _error;
  Future<void> Function()? _retryOperation;
  bool _disposed = false;

  SyncedDevicesViewStatus get status => _status;
  Object? get error => _error;
  bool get atRoot => _navigation.isEmpty;
  List<SyncedDevice> get devices => _devices;
  List<OrganessoniumFile> get currentItems =>
      atRoot ? const [] : _nodes[_navigation.last]?.entries ?? const [];
  OrganessoniumFile? get currentFolder =>
      atRoot ? null : _nodes[_navigation.last]?.folder;
  String get currentParentId =>
      currentFolder?.id ?? organessoniumSynchronizedRootFolderId;

  SyncedDevice? deviceById(String id) {
    for (final device in _devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  Future<void> loadDevices() => _reload(preserveNavigation: false);

  Future<void> reloadCurrent() => _reload(preserveNavigation: true);

  Future<void> openDevice(SyncedDevice device) async {
    _openNode(device.id);
  }

  Future<void> openFolder(OrganessoniumFile folder) async {
    _openNode(folder.id);
  }

  Future<void> retry() async {
    final operation = _retryOperation;
    if (operation != null) await operation();
  }

  void goBack() {
    if (_status == SyncedDevicesViewStatus.error) {
      _error = null;
      _retryOperation = null;
      _status = _devices.isEmpty
          ? SyncedDevicesViewStatus.empty
          : SyncedDevicesViewStatus.loaded;
      _notify();
      return;
    }
    if (_navigation.isEmpty) return;
    _navigation.removeLast();
    _status = _devices.isEmpty
        ? SyncedDevicesViewStatus.empty
        : SyncedDevicesViewStatus.loaded;
    _notify();
  }

  Future<void> _reload({required bool preserveNavigation}) async {
    final previousNavigation = preserveNavigation
        ? List<String>.of(_navigation)
        : const <String>[];
    _setLoading();
    try {
      final devices = await _service.loadDevices();
      _devices = devices;
      _rebuildIndex(devices);
      _navigation
        ..clear()
        ..addAll(previousNavigation.takeWhile((id) => _nodes.containsKey(id)));
      _error = null;
      _retryOperation = null;
      _status = devices.isEmpty
          ? SyncedDevicesViewStatus.empty
          : SyncedDevicesViewStatus.loaded;
      debugPrint('[DevicesScreen] received ${devices.length} devices');
      _notify();
    } catch (error, stackTrace) {
      _setError(
        error,
        stackTrace,
        () => _reload(preserveNavigation: preserveNavigation),
      );
    }
  }

  void _rebuildIndex(List<SyncedDevice> devices) {
    _nodes.clear();
    for (final device in devices) {
      _nodes[device.id] = _SyncedNode(
        folder: device.rootFolder,
        entries: device.entries,
      );
      for (final folder in device.folders) {
        _indexFolder(folder);
      }
    }
  }

  void _indexFolder(SyncedFolder folder) {
    _nodes[folder.metadata.id] = _SyncedNode(
      folder: folder.metadata,
      entries: folder.entries,
    );
    for (final child in folder.childFolders) {
      _indexFolder(child);
    }
  }

  void _openNode(String id) {
    if (!_nodes.containsKey(id)) {
      final error = StateError('Pasta sincronizada não encontrada: $id.');
      _setError(error, StackTrace.current, reloadCurrent);
      return;
    }
    _navigation.add(id);
    _status = SyncedDevicesViewStatus.loaded;
    _error = null;
    _retryOperation = null;
    _notify();
  }

  void _setLoading() {
    _status = SyncedDevicesViewStatus.loading;
    _error = null;
    _notify();
  }

  void _setError(
    Object error,
    StackTrace stackTrace,
    Future<void> Function() retryOperation,
  ) {
    unawaited(
      DebugLogService.instance.log(
        'devices.catalog.error',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _error = error;
    _retryOperation = retryOperation;
    _status = SyncedDevicesViewStatus.error;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _SyncedNode {
  const _SyncedNode({required this.folder, required this.entries});

  final OrganessoniumFile folder;
  final List<OrganessoniumFile> entries;
}
