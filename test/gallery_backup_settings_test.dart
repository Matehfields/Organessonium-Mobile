import 'package:organessonium/src/models/gallery_backup_settings.dart';
import 'package:test/test.dart';

void main() {
  test('automatic gallery backup defaults are opt-in', () {
    const settings = GalleryBackupSettings();

    expect(settings.enabled, isFalse);
    expect(settings.disclosureAccepted, isFalse);
    expect(settings.backupPhotos, isFalse);
    expect(settings.backupVideos, isFalse);
    expect(settings.backgroundSync, isFalse);
    expect(settings.startOnBoot, isFalse);
    expect(settings.wifiOnly, isTrue);
    expect(settings.progressNotifications, isFalse);
    expect(
      GalleryBackupSettings.fromPreferences(const {}).progressNotifications,
      isFalse,
    );
  });

  test('gallery backup preferences round trip', () {
    final original = GalleryBackupSettings(
      enabled: true,
      disclosureAccepted: true,
      backupPhotos: true,
      backgroundSync: true,
      selectedAlbumIds: const ['camera', 'screenshots'],
      lastScanAt: DateTime.utc(2026, 6, 14, 12),
    );

    final restored = GalleryBackupSettings.fromPreferences(
      original.toPreferences(),
    );

    expect(restored.enabled, isTrue);
    expect(restored.disclosureAccepted, isTrue);
    expect(restored.backupPhotos, isTrue);
    expect(restored.backupVideos, isFalse);
    expect(restored.backgroundSync, isTrue);
    expect(restored.selectedAlbumIds, ['camera', 'screenshots']);
    expect(restored.lastScanAt, DateTime.utc(2026, 6, 14, 12));
  });

  test('disclosure acceptance survives disabling and changing settings', () {
    const accepted = GalleryBackupSettings(
      enabled: true,
      disclosureAccepted: true,
    );
    final restored = GalleryBackupSettings.fromPreferences(
      accepted.copyWith(enabled: false, wifiOnly: false).toPreferences(),
    );
    expect(restored.enabled, isFalse);
    expect(restored.disclosureAccepted, isTrue);
    expect(restored.copyWith(enabled: true).disclosureAccepted, isTrue);
    expect(
      GalleryBackupSettings.fromPreferences({
        'galleryBackupEnabled': 'true',
      }).disclosureAccepted,
      isTrue,
    );
  });
}
