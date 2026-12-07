import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';

void main() {
  test('folders forum and serial channel are required and persisted', () {
    const incomplete = AppSettings(
      botToken: 'token',
      namesChannelId: 'names-id',
      appsForumId: 'files-id',
    );
    expect(incomplete.isConfigured, isFalse);

    final configured = incomplete.copyWith(
      foldersForumId: 'folders-id',
      serialChannelId: 'serial-id',
      namesChannelName: 'metadata',
      appsForumName: 'files',
      foldersForumName: 'folders',
      serialChannelName: 'serial-index',
      channelLookupMode: 'name',
    );
    expect(configured.isConfigured, isTrue);

    final restored = AppSettings.fromPreferences(
      configured.toPreferences(),
      botToken: configured.botToken,
    );
    expect(restored.serialChannelId, 'serial-id');
    expect(restored.namesChannelName, 'metadata');
    expect(restored.appsForumName, 'files');
    expect(restored.foldersForumId, 'folders-id');
    expect(restored.foldersForumName, 'folders');
    expect(restored.serialChannelName, 'serial-index');
    expect(restored.channelLookupMode, 'name');
    expect(restored.isConfigured, isTrue);
  });

  test(
    'new installations use automatic performance and legacy values stay manual',
    () {
      expect(
        AppSettings.fromPreferences(const {}, botToken: '').performanceMode,
        'automatic',
      );
      expect(
        AppSettings.fromPreferences(const {
          'downloadThreads': '3',
        }, botToken: '').performanceMode,
        'manual',
      );

      const settings = AppSettings(performanceMode: 'full');
      final restored = AppSettings.fromPreferences(
        settings.toPreferences(),
        botToken: '',
      );
      expect(restored.performanceMode, 'full');

      const thumbnailsReleased = AppSettings(keepPreviewThumbnails: false);
      final thumbnailsRestored = AppSettings.fromPreferences(
        thumbnailsReleased.toPreferences(),
        botToken: '',
      );
      expect(thumbnailsRestored.keepPreviewThumbnails, isFalse);
    },
  );
}
