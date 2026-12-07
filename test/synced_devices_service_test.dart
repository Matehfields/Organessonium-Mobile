import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/synced_devices_service.dart';
import 'package:organessonium/src/state/synced_devices_view_model.dart';

void main() {
  group('SyncedDevicesService', () {
    test(
      'builds an existing untyped device with one folder and one file',
      () async {
        final device = _folder(
          id: 'device-1',
          name: 'Redmi Note 10 Pro',
          parentId: organessoniumSynchronizedRootFolderId,
        );
        final gallery = _folder(
          id: 'gallery-1',
          name: 'Gallery Backup',
          parentId: device.id,
        );
        final image = _file(
          id: 'file-1',
          name: 'image.png',
          parentId: gallery.id,
        );

        final devices = await SyncedDevicesService(
          _MetadataSource([device, gallery, image]),
        ).loadDevices();

        expect(devices, hasLength(1));
        expect(devices.single.name, 'Redmi Note 10 Pro');
        expect(devices.single.type, isNull);
        expect(devices.single.folders, hasLength(1));
        expect(devices.single.folders.single.files, [image]);
      },
    );

    test('preserves nested folder hierarchy', () async {
      final device = _folder(
        id: 'device-1',
        name: 'Redmi Note 10 Pro',
        parentId: organessoniumSynchronizedRootFolderId,
        deviceType: OrganessoniumDeviceType.phone,
      );
      final gallery = _folder(
        id: 'gallery-1',
        name: 'Gallery Backup',
        parentId: device.id,
      );
      final screenshots = _folder(
        id: 'screenshots-1',
        name: 'Screenshots',
        parentId: gallery.id,
      );
      final image = _file(
        id: 'file-1',
        name: 'image.png',
        parentId: screenshots.id,
      );

      final devices = await SyncedDevicesService(
        _MetadataSource([device, gallery, screenshots, image]),
      ).loadDevices();

      final galleryNode = devices.single.folders.single;
      final screenshotsNode = galleryNode.childFolders.single;
      expect(galleryNode.metadata.name, 'Gallery Backup');
      expect(screenshotsNode.metadata.name, 'Screenshots');
      expect(screenshotsNode.files, [image]);
    });
  });

  test('read failure produces error state instead of empty state', () async {
    final viewModel = SyncedDevicesViewModel(
      SyncedDevicesService(_FailingMetadataSource()),
    );
    addTearDown(viewModel.dispose);

    await viewModel.loadDevices();

    expect(viewModel.status, SyncedDevicesViewStatus.error);
    expect(viewModel.error, isA<StateError>());
    expect(viewModel.devices, isEmpty);
  });
}

class _MetadataSource implements SyncedDevicesMetadataSource {
  const _MetadataSource(this.entries);

  final List<OrganessoniumFile> entries;

  @override
  Future<List<OrganessoniumFile>> loadMetadata() async => entries;
}

class _FailingMetadataSource implements SyncedDevicesMetadataSource {
  @override
  Future<List<OrganessoniumFile>> loadMetadata() {
    throw StateError('registry unavailable');
  }
}

OrganessoniumFile _folder({
  required String id,
  required String name,
  required String parentId,
  OrganessoniumDeviceType? deviceType,
}) {
  return OrganessoniumFile(
    id: id,
    name: name,
    threadId: '',
    namesMessageId: 'message-$id',
    path: '/$name',
    parentFolderId: parentId,
    type: OrganessoniumEntryType.folder,
    sizeBytes: 0,
    uploadedAt: DateTime.utc(2026),
    deviceType: deviceType,
  );
}

OrganessoniumFile _file({
  required String id,
  required String name,
  required String parentId,
}) {
  return OrganessoniumFile(
    id: id,
    name: name,
    threadId: 'thread-$id',
    namesMessageId: 'message-$id',
    path: '/$name',
    parentFolderId: parentId,
    type: OrganessoniumEntryType.file,
    sizeBytes: 200,
    uploadedAt: DateTime.utc(2026),
    mimeType: 'image/png',
  );
}
