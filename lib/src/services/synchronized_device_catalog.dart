import '../models/device_identity.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';

class SynchronizedDeviceCatalog {
  SynchronizedDeviceCatalog._({
    required List<OrganessoniumFile> devices,
    required List<OrganessoniumFile> legacyPhoneFolders,
    required this.localPhoneDeviceId,
  }) : devices = List.unmodifiable(devices),
       legacyPhoneFolders = List.unmodifiable(legacyPhoneFolders);

  static const legacyPhoneDeviceId = 'legacy-synchronized-phone';

  final List<OrganessoniumFile> devices;
  final List<OrganessoniumFile> legacyPhoneFolders;
  final String? localPhoneDeviceId;

  factory SynchronizedDeviceCatalog.fromRoot({
    required Iterable<OrganessoniumFile> entries,
    required DeviceIdentity localIdentity,
  }) {
    final rootFolders = entries.where((entry) => entry.isFolder);
    final legacyFolders = rootFolders
        .where(_isLegacyPhoneFolder)
        .toList(growable: false);
    final devices = rootFolders
        .where((entry) => !_isLegacyPhoneFolder(entry))
        .toList(growable: true);

    String? localPhoneDeviceId;
    if (localIdentity.type == OrganessoniumDeviceType.phone) {
      final localName = _normalizedName(localIdentity.name);
      for (final device in devices) {
        if (device.deviceType == OrganessoniumDeviceType.phone &&
            _normalizedName(device.name) == localName) {
          localPhoneDeviceId = device.id;
          break;
        }
      }

      if (legacyFolders.isNotEmpty && localPhoneDeviceId == null) {
        final virtualDevice = _legacyPhoneDevice(localIdentity);
        devices.add(virtualDevice);
        localPhoneDeviceId = virtualDevice.id;
      }
    }

    devices.sort(
      (left, right) =>
          left.name.toLowerCase().compareTo(right.name.toLowerCase()),
    );
    return SynchronizedDeviceCatalog._(
      devices: devices,
      legacyPhoneFolders: legacyFolders,
      localPhoneDeviceId: localPhoneDeviceId,
    );
  }

  bool ownsLegacyFolders(OrganessoniumFile device) {
    return localPhoneDeviceId != null && device.id == localPhoneDeviceId;
  }

  static bool _isLegacyPhoneFolder(OrganessoniumFile entry) {
    if (!entry.isFolder) return false;
    final legacyName = const {
      'recent',
      'recents',
      'recentes',
    }.contains(_normalizedName(entry.name));
    if (!legacyName) return false;

    // Older builds did not type synchronized folders. Only the known gallery
    // album names are legacy; every other untyped folder remains visible.
    return entry.deviceType == null ||
        entry.deviceType == OrganessoniumDeviceType.phone;
  }

  static OrganessoniumFile _legacyPhoneDevice(DeviceIdentity identity) {
    return OrganessoniumFile(
      id: legacyPhoneDeviceId,
      name: identity.name,
      threadId: '',
      namesMessageId: '',
      path: organessoniumSynchronizedRootPath,
      parentFolderId: organessoniumSynchronizedRootFolderId,
      type: OrganessoniumEntryType.folder,
      sizeBytes: 0,
      uploadedAt: DateTime.fromMillisecondsSinceEpoch(0),
      deviceType: OrganessoniumDeviceType.phone,
    );
  }

  static String _normalizedName(String value) => value.trim().toLowerCase();
}
