import 'dart:convert';

class GalleryBackupSettings {
  const GalleryBackupSettings({
    this.enabled = false,
    this.disclosureAccepted = false,
    this.backupPhotos = false,
    this.backupVideos = false,
    this.wifiOnly = true,
    this.chargingOnly = false,
    this.backgroundSync = false,
    this.startOnBoot = false,
    this.progressNotifications = false,
    this.paused = false,
    this.videoPreview480p = false,
    this.selectedAlbumIds = const [],
    this.lastScanAt,
  });

  final bool enabled;
  final bool disclosureAccepted;
  final bool backupPhotos;
  final bool backupVideos;
  final bool wifiOnly;
  final bool chargingOnly;
  final bool backgroundSync;
  final bool startOnBoot;
  final bool progressNotifications;
  final bool paused;
  final bool videoPreview480p;
  final List<String> selectedAlbumIds;
  final DateTime? lastScanAt;

  bool get hasMediaTypes => backupPhotos || backupVideos;

  GalleryBackupSettings copyWith({
    bool? enabled,
    bool? disclosureAccepted,
    bool? backupPhotos,
    bool? backupVideos,
    bool? wifiOnly,
    bool? chargingOnly,
    bool? backgroundSync,
    bool? startOnBoot,
    bool? progressNotifications,
    bool? paused,
    bool? videoPreview480p,
    List<String>? selectedAlbumIds,
    DateTime? lastScanAt,
    bool clearLastScanAt = false,
  }) {
    return GalleryBackupSettings(
      enabled: enabled ?? this.enabled,
      disclosureAccepted: disclosureAccepted ?? this.disclosureAccepted,
      backupPhotos: backupPhotos ?? this.backupPhotos,
      backupVideos: backupVideos ?? this.backupVideos,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      chargingOnly: chargingOnly ?? this.chargingOnly,
      backgroundSync: backgroundSync ?? this.backgroundSync,
      startOnBoot: startOnBoot ?? this.startOnBoot,
      progressNotifications:
          progressNotifications ?? this.progressNotifications,
      paused: paused ?? this.paused,
      videoPreview480p: videoPreview480p ?? this.videoPreview480p,
      selectedAlbumIds: selectedAlbumIds ?? this.selectedAlbumIds,
      lastScanAt: clearLastScanAt ? null : lastScanAt ?? this.lastScanAt,
    );
  }

  Map<String, String> toPreferences() {
    return {
      'galleryBackupEnabled': enabled.toString(),
      'galleryBackupDisclosureAccepted': disclosureAccepted.toString(),
      'galleryBackupPhotos': backupPhotos.toString(),
      'galleryBackupVideos': backupVideos.toString(),
      'galleryBackupWifiOnly': wifiOnly.toString(),
      'galleryBackupChargingOnly': chargingOnly.toString(),
      'galleryBackupBackgroundSync': backgroundSync.toString(),
      'galleryBackupStartOnBoot': startOnBoot.toString(),
      'galleryBackupProgressNotifications': progressNotifications.toString(),
      'galleryBackupPaused': paused.toString(),
      'galleryBackupVideoPreview480p': videoPreview480p.toString(),
      'galleryBackupSelectedAlbumIds': jsonEncode(selectedAlbumIds),
      'galleryBackupLastScanAt': lastScanAt?.toIso8601String() ?? '',
    };
  }

  static GalleryBackupSettings fromPreferences(Map<String, String> values) {
    return GalleryBackupSettings(
      enabled: _bool(values['galleryBackupEnabled']),
      disclosureAccepted: _bool(
        values['galleryBackupDisclosureAccepted'],
        fallback: _bool(values['galleryBackupEnabled']),
      ),
      backupPhotos: _bool(values['galleryBackupPhotos']),
      backupVideos: _bool(values['galleryBackupVideos']),
      wifiOnly: _bool(values['galleryBackupWifiOnly'], fallback: true),
      chargingOnly: _bool(values['galleryBackupChargingOnly']),
      backgroundSync: _bool(values['galleryBackupBackgroundSync']),
      startOnBoot: _bool(values['galleryBackupStartOnBoot']),
      progressNotifications: _bool(
        values['galleryBackupProgressNotifications'],
      ),
      paused: _bool(values['galleryBackupPaused']),
      videoPreview480p: _bool(values['galleryBackupVideoPreview480p']),
      selectedAlbumIds: _stringList(values['galleryBackupSelectedAlbumIds']),
      lastScanAt: DateTime.tryParse(values['galleryBackupLastScanAt'] ?? ''),
    );
  }

  static bool _bool(String? value, {bool fallback = false}) {
    if (value == null) {
      return fallback;
    }
    return value == 'true';
  }

  static List<String> _stringList(String? value) {
    if (value == null || value.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.map((item) => item.toString()).toList();
      }
    } catch (_) {
      return const [];
    }
    return const [];
  }
}
