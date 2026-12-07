import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/device_identity.dart';
import 'package:organessonium/src/models/metadata_entry.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/synchronized_device_catalog.dart';

void main() {
  const localPhone = DeviceIdentity(
    name: 'Galaxy S26 Ultra de Mateus',
    type: OrganessoniumDeviceType.phone,
  );

  OrganessoniumFile folder({
    required String id,
    required String name,
    OrganessoniumDeviceType? deviceType,
  }) {
    return OrganessoniumFile(
      id: id,
      name: name,
      threadId: 'thread-$id',
      namesMessageId: 'message-$id',
      path: organessoniumSynchronizedRootPath,
      parentFolderId: organessoniumSynchronizedRootFolderId,
      type: OrganessoniumEntryType.folder,
      sizeBytes: 0,
      uploadedAt: DateTime.utc(2026, 7, 22),
      deviceType: deviceType,
    );
  }

  test('shows only named phone and PC devices at the root', () {
    final phone = folder(
      id: 'phone',
      name: localPhone.name,
      deviceType: OrganessoniumDeviceType.phone,
    );
    final pc = folder(
      id: 'pc',
      name: 'DESKTOP-AT28059',
      deviceType: OrganessoniumDeviceType.pc,
    );
    final recent = folder(id: 'recent', name: 'Recent');

    final catalog = SynchronizedDeviceCatalog.fromRoot(
      entries: [recent, pc, phone],
      localIdentity: localPhone,
    );

    expect(catalog.devices.map((entry) => entry.name), [
      'DESKTOP-AT28059',
      'Galaxy S26 Ultra de Mateus',
    ]);
    expect(catalog.legacyPhoneFolders, [recent]);
    expect(catalog.ownsLegacyFolders(phone), isTrue);
    expect(catalog.ownsLegacyFolders(pc), isFalse);
  });

  test('keeps an untyped synchronized device folder visible', () {
    final desktop = folder(id: 'desktop', name: 'DESKTOP-AT28059');

    final catalog = SynchronizedDeviceCatalog.fromRoot(
      entries: [desktop],
      localIdentity: localPhone,
    );

    expect(catalog.devices, [desktop]);
    expect(catalog.legacyPhoneFolders, isEmpty);
  });

  test('wraps legacy phone albums in the real local device name', () {
    final recent = folder(id: 'recent', name: 'Recent');

    final catalog = SynchronizedDeviceCatalog.fromRoot(
      entries: [recent],
      localIdentity: localPhone,
    );

    expect(catalog.devices, hasLength(1));
    expect(catalog.devices.single.name, localPhone.name);
    expect(catalog.devices.single.deviceType, OrganessoniumDeviceType.phone);
    expect(catalog.devices.single.id, isNot(recent.id));
    expect(catalog.ownsLegacyFolders(catalog.devices.single), isTrue);
  });

  test('does not attach legacy phone albums to another phone', () {
    final otherPhone = folder(
      id: 'other-phone',
      name: 'Pixel de Ana',
      deviceType: OrganessoniumDeviceType.phone,
    );
    final recent = folder(id: 'recent', name: 'Recent');

    final catalog = SynchronizedDeviceCatalog.fromRoot(
      entries: [otherPhone, recent],
      localIdentity: localPhone,
    );

    expect(catalog.devices, hasLength(2));
    expect(catalog.ownsLegacyFolders(otherPhone), isFalse);
    final local = catalog.devices.singleWhere(
      (entry) => entry.name == localPhone.name,
    );
    expect(catalog.ownsLegacyFolders(local), isTrue);
  });

  test('hides an incorrectly typed Recent album from the device root', () {
    final recent = folder(
      id: 'recent',
      name: 'Recent',
      deviceType: OrganessoniumDeviceType.phone,
    );

    final catalog = SynchronizedDeviceCatalog.fromRoot(
      entries: [recent],
      localIdentity: localPhone,
    );

    expect(catalog.devices.single.name, localPhone.name);
    expect(catalog.legacyPhoneFolders, [recent]);
  });
}
