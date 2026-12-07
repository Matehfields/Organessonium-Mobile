import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/repositories/device_repository.dart';
import 'package:organessonium/src/state/devices_view_model.dart';

void main() {
  group('DeviceRepository', () {
    test('discovers a typed device and its synchronized folder', () async {
      final phone = _folder(
        id: 'phone-1',
        name: 'Redmi Note 10 Pro',
        parentFolderId: organessoniumSynchronizedRootFolderId,
        path: organessoniumSynchronizedRootPath,
        deviceType: OrganessoniumDeviceType.phone,
      );
      final gallery = _folder(
        id: 'gallery-1',
        name: 'Gallery Backup',
        parentFolderId: phone.id,
        path: '/synchronized/${phone.name}',
      );
      final source = _FakeDeviceMetadataSource({
        organessoniumSynchronizedRootFolderId: [phone],
        phone.id: [gallery],
      });
      final repository = DeviceRepository(source);

      final devices = await repository.loadDevices();
      final contents = await repository.loadContents(devices.single.folder);

      expect(devices.single.id, phone.id);
      expect(devices.single.name, phone.name);
      expect(devices.single.type, OrganessoniumDeviceType.phone);
      expect(contents.folders.map((entry) => entry.id), [gallery.id]);
    });

    test('associates files with their synchronized folder', () async {
      final gallery = _folder(
        id: 'gallery-1',
        name: 'Gallery Backup',
        parentFolderId: 'phone-1',
        path: '/synchronized/Redmi Note 10 Pro',
      );
      final photo = _file(
        id: 'photo-1',
        name: 'IMG_0001.jpg',
        parentFolderId: gallery.id,
        path: '/synchronized/Redmi Note 10 Pro/Gallery Backup',
      );
      final source = _FakeDeviceMetadataSource({
        gallery.id: [photo],
      });

      final contents = await DeviceRepository(source).loadContents(gallery);

      expect(contents.files.map((entry) => entry.id), [photo.id]);
      expect(contents.entries.single.parentFolderId, gallery.id);
    });

    test('keeps a known device visible when it has no files', () async {
      final phone = _folder(
        id: 'phone-empty',
        name: 'Phone without files',
        parentFolderId: organessoniumSynchronizedRootFolderId,
        path: organessoniumSynchronizedRootPath,
        deviceType: OrganessoniumDeviceType.phone,
      );
      final repository = DeviceRepository(
        _FakeDeviceMetadataSource({
          organessoniumSynchronizedRootFolderId: [phone],
          phone.id: const [],
        }),
      );

      final devices = await repository.loadDevices();
      final contents = await repository.loadContents(devices.single.folder);

      expect(devices, hasLength(1));
      expect(contents.entries, isEmpty);
    });
  });

  test(
    'DevicesViewModel exposes ERROR instead of EMPTY on load failure',
    () async {
      final source = _FakeDeviceMetadataSource(
        const {},
        failingFolderIds: {organessoniumSynchronizedRootFolderId},
      );
      final viewModel = DevicesViewModel(DeviceRepository(source));
      addTearDown(viewModel.dispose);

      await viewModel.loadDevices();

      expect(viewModel.status, DevicesViewStatus.error);
      expect(viewModel.error, isNotNull);
      expect(viewModel.devices, isEmpty);
    },
  );

  test('DevicesViewModel refreshes only on explicit reload', () async {
    final phone = _folder(
      id: 'phone-1',
      name: 'Redmi Note 10 Pro',
      parentFolderId: organessoniumSynchronizedRootFolderId,
      path: organessoniumSynchronizedRootPath,
      deviceType: OrganessoniumDeviceType.phone,
    );
    final source = _FakeDeviceMetadataSource({
      organessoniumSynchronizedRootFolderId: [phone],
    });
    final viewModel = DevicesViewModel(DeviceRepository(source));
    addTearDown(viewModel.dispose);

    await viewModel.loadDevices();
    expect(source.refreshCalls, 0);

    await viewModel.reloadCurrent();
    expect(source.refreshCalls, 1);
  });

  test('a refresh finishing after Back keeps the other device open', () async {
    final first = _folder(
      id: 'first',
      name: 'First',
      parentFolderId: organessoniumSynchronizedRootFolderId,
      path: organessoniumSynchronizedRootPath,
    );
    final second = _folder(
      id: 'second',
      name: 'Second',
      parentFolderId: organessoniumSynchronizedRootFolderId,
      path: organessoniumSynchronizedRootPath,
    );
    final source = _FakeDeviceMetadataSource({
      organessoniumSynchronizedRootFolderId: [first, second],
    });
    final viewModel = DevicesViewModel(DeviceRepository(source));
    addTearDown(viewModel.dispose);
    await viewModel.loadDevices();
    await viewModel.openFolder(first);

    final gate = source.refreshGate = Completer<void>();
    final delayed = viewModel.reloadCurrent();
    viewModel.goBack();
    await viewModel.openFolder(second);
    gate.complete();
    await delayed;

    expect(viewModel.currentFolder?.id, second.id);
    expect(viewModel.status, DevicesViewStatus.loaded);
  });
}

class _FakeDeviceMetadataSource implements DeviceMetadataSource {
  _FakeDeviceMetadataSource(this.children, {this.failingFolderIds = const {}});

  final Map<String, List<OrganessoniumFile>> children;
  final Set<String> failingFolderIds;
  final Set<String> loadedFolderIds = {};
  int refreshCalls = 0;
  Completer<void>? refreshGate;

  @override
  Future<void> refresh() async {
    refreshCalls++;
    await refreshGate?.future;
  }

  @override
  List<OrganessoniumFile> childrenOf(String parentFolderId) {
    return List<OrganessoniumFile>.unmodifiable(
      children[parentFolderId] ?? const [],
    );
  }

  @override
  bool isFolderLoaded(String folderId) => loadedFolderIds.contains(folderId);

  @override
  Future<bool> loadFolder({
    required String folderId,
    required String folderPath,
  }) async {
    if (failingFolderIds.contains(folderId)) return false;
    loadedFolderIds.add(folderId);
    return true;
  }
}

OrganessoniumFile _folder({
  required String id,
  required String name,
  required String parentFolderId,
  required String path,
  OrganessoniumDeviceType? deviceType,
}) {
  return OrganessoniumFile(
    id: id,
    name: name,
    threadId: '',
    namesMessageId: 'message-$id',
    path: path,
    parentFolderId: parentFolderId,
    type: OrganessoniumEntryType.folder,
    sizeBytes: 0,
    uploadedAt: DateTime.utc(2026, 8, 9),
    deviceType: deviceType,
  );
}

OrganessoniumFile _file({
  required String id,
  required String name,
  required String parentFolderId,
  required String path,
}) {
  return OrganessoniumFile(
    id: id,
    name: name,
    threadId: 'thread-$id',
    namesMessageId: 'message-$id',
    path: path,
    parentFolderId: parentFolderId,
    type: OrganessoniumEntryType.file,
    sizeBytes: 1024,
    uploadedAt: DateTime.utc(2026, 8, 9),
    mimeType: 'image/jpeg',
    chunkIds: ['chunk-$id'],
  );
}
