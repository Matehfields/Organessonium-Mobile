import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'gallery_backup_settings.dart';

class AppSettings {
  static const maxPreviewLoadConcurrency = 16;

  const AppSettings({
    this.botToken = '',
    this.guildId = '',
    this.namesChannelId = '',
    this.appsForumId = '',
    this.foldersForumId = '',
    this.serialChannelId = '',
    this.namesChannelName = '',
    this.appsForumName = '',
    this.foldersForumName = '',
    this.serialChannelName = '',
    this.channelLookupMode = 'auto',
    this.language = 'system',
    this.themeMode = 'system',
    this.performanceMode = 'automatic',
    this.downloadThreads = 4,
    this.maxParallelUploads = 2,
    this.autoResumeTransfers = false,
    this.transferNotificationsEnabled = true,
    this.keepTransferHistory = true,
    this.cleanTemporaryOnCancel = true,
    this.previewEnabled = true,
    this.keepPreviewThumbnails = true,
    this.previewLoadConcurrency = 1,
    this.videoPreviewQuality = 'low',
    this.generateVideoPreviews480p = true,
    this.videoPrefetchChunks = 1,
    this.animationsEnabled = true,
    this.defaultDownloadPath = '',
    this.defaultViewMode = 'grid',
    this.fileEncryptionMode = 'standard',
    this.galleryBackup = const GalleryBackupSettings(),
  });

  final String botToken;
  final String guildId;
  final String namesChannelId;
  final String appsForumId;
  final String foldersForumId;
  final String serialChannelId;
  final String namesChannelName;
  final String appsForumName;
  final String foldersForumName;
  final String serialChannelName;
  final String channelLookupMode;
  final String language;
  final String themeMode;
  final String performanceMode;
  final int downloadThreads;
  final int maxParallelUploads;
  final bool autoResumeTransfers;
  final bool transferNotificationsEnabled;
  final bool keepTransferHistory;
  final bool cleanTemporaryOnCancel;
  final bool previewEnabled;
  final bool keepPreviewThumbnails;
  final int previewLoadConcurrency;
  final String videoPreviewQuality;
  final bool generateVideoPreviews480p;
  final int videoPrefetchChunks;
  final bool animationsEnabled;
  final String defaultDownloadPath;
  final String defaultViewMode;
  final String fileEncryptionMode;
  final GalleryBackupSettings galleryBackup;

  bool get isConfigured =>
      botToken.trim().isNotEmpty &&
      namesChannelId.trim().isNotEmpty &&
      appsForumId.trim().isNotEmpty &&
      foldersForumId.trim().isNotEmpty &&
      serialChannelId.trim().isNotEmpty;

  /// Stable, local-only namespace for transfer authority.
  String get transferStorageScope => transferScopeFor('');

  String transferScopeFor(String activeKeyId) => !isConfigured
      ? ''
      : sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  'transfer-v1',
                  botToken.trim(),
                  namesChannelId.trim(),
                  appsForumId.trim(),
                  foldersForumId.trim(),
                  serialChannelId.trim(),
                  fileEncryptionMode,
                  if (fileEncryptionMode == 'custom') activeKeyId,
                ]),
              ),
            )
            .toString();

  AppSettings copyWith({
    String? botToken,
    String? guildId,
    String? namesChannelId,
    String? appsForumId,
    String? foldersForumId,
    String? serialChannelId,
    String? namesChannelName,
    String? appsForumName,
    String? foldersForumName,
    String? serialChannelName,
    String? channelLookupMode,
    String? language,
    String? themeMode,
    String? performanceMode,
    int? downloadThreads,
    int? maxParallelUploads,
    bool? autoResumeTransfers,
    bool? transferNotificationsEnabled,
    bool? keepTransferHistory,
    bool? cleanTemporaryOnCancel,
    bool? previewEnabled,
    bool? keepPreviewThumbnails,
    int? previewLoadConcurrency,
    String? videoPreviewQuality,
    bool? generateVideoPreviews480p,
    int? videoPrefetchChunks,
    bool? animationsEnabled,
    String? defaultDownloadPath,
    String? defaultViewMode,
    String? fileEncryptionMode,
    GalleryBackupSettings? galleryBackup,
  }) {
    return AppSettings(
      botToken: botToken ?? this.botToken,
      guildId: guildId ?? this.guildId,
      namesChannelId: namesChannelId ?? this.namesChannelId,
      appsForumId: appsForumId ?? this.appsForumId,
      foldersForumId: foldersForumId ?? this.foldersForumId,
      serialChannelId: serialChannelId ?? this.serialChannelId,
      namesChannelName: namesChannelName ?? this.namesChannelName,
      appsForumName: appsForumName ?? this.appsForumName,
      foldersForumName: foldersForumName ?? this.foldersForumName,
      serialChannelName: serialChannelName ?? this.serialChannelName,
      channelLookupMode: channelLookupMode ?? this.channelLookupMode,
      language: language ?? this.language,
      themeMode: themeMode ?? this.themeMode,
      performanceMode: performanceMode ?? this.performanceMode,
      downloadThreads: downloadThreads ?? this.downloadThreads,
      maxParallelUploads: maxParallelUploads ?? this.maxParallelUploads,
      autoResumeTransfers: autoResumeTransfers ?? this.autoResumeTransfers,
      transferNotificationsEnabled:
          transferNotificationsEnabled ?? this.transferNotificationsEnabled,
      keepTransferHistory: keepTransferHistory ?? this.keepTransferHistory,
      cleanTemporaryOnCancel:
          cleanTemporaryOnCancel ?? this.cleanTemporaryOnCancel,
      previewEnabled: previewEnabled ?? this.previewEnabled,
      keepPreviewThumbnails:
          keepPreviewThumbnails ?? this.keepPreviewThumbnails,
      previewLoadConcurrency:
          previewLoadConcurrency ?? this.previewLoadConcurrency,
      videoPreviewQuality: videoPreviewQuality ?? this.videoPreviewQuality,
      generateVideoPreviews480p:
          generateVideoPreviews480p ?? this.generateVideoPreviews480p,
      videoPrefetchChunks: videoPrefetchChunks ?? this.videoPrefetchChunks,
      animationsEnabled: animationsEnabled ?? this.animationsEnabled,
      defaultDownloadPath: defaultDownloadPath ?? this.defaultDownloadPath,
      defaultViewMode: defaultViewMode ?? this.defaultViewMode,
      fileEncryptionMode: fileEncryptionMode ?? this.fileEncryptionMode,
      galleryBackup: galleryBackup ?? this.galleryBackup,
    );
  }

  Map<String, String> toPreferences() {
    return {
      'guildId': guildId,
      'namesChannelId': namesChannelId,
      'appsForumId': appsForumId,
      'foldersForumId': foldersForumId,
      'serialChannelId': serialChannelId,
      'namesChannelName': namesChannelName,
      'appsForumName': appsForumName,
      'foldersForumName': foldersForumName,
      'serialChannelName': serialChannelName,
      'channelLookupMode': channelLookupMode,
      'language': language,
      'themeMode': themeMode,
      'performanceMode': _validPerformanceMode(performanceMode),
      'downloadThreads': downloadThreads.clamp(1, 16).toString(),
      'maxParallelUploads': maxParallelUploads.clamp(1, 16).toString(),
      'autoResumeTransfers': autoResumeTransfers.toString(),
      'transferNotificationsEnabled': transferNotificationsEnabled.toString(),
      'keepTransferHistory': keepTransferHistory.toString(),
      'cleanTemporaryOnCancel': cleanTemporaryOnCancel.toString(),
      'previewEnabled': previewEnabled.toString(),
      'keepPreviewThumbnails': keepPreviewThumbnails.toString(),
      'previewLoadConcurrency': previewLoadConcurrency
          .clamp(1, maxPreviewLoadConcurrency)
          .toString(),
      'videoPreviewQuality': videoPreviewQuality,
      'generateVideoPreviews480p': generateVideoPreviews480p.toString(),
      'videoPrefetchChunks': videoPrefetchChunks.clamp(0, 6).toString(),
      'animationsEnabled': animationsEnabled.toString(),
      'defaultDownloadPath': defaultDownloadPath,
      'defaultViewMode': defaultViewMode,
      'fileEncryptionMode': fileEncryptionMode,
      ...galleryBackup.toPreferences(),
    };
  }

  static AppSettings fromPreferences(
    Map<String, String> values, {
    String botToken = '',
  }) {
    final downloadThreads = (int.tryParse(values['downloadThreads'] ?? '') ?? 4)
        .clamp(1, 16)
        .toInt();
    final maxParallelUploads =
        (int.tryParse(values['maxParallelUploads'] ?? '') ?? 2)
            .clamp(1, 16)
            .toInt();
    final previewLoadConcurrency =
        (int.tryParse(values['previewLoadConcurrency'] ?? '') ?? 1)
            .clamp(1, maxPreviewLoadConcurrency)
            .toInt();
    final previewEnabled = (values['previewEnabled'] ?? 'true') != 'false';
    final keepPreviewThumbnails =
        (values['keepPreviewThumbnails'] ?? 'true') != 'false';
    final storedPerformanceMode = values['performanceMode'];
    final performanceMode = storedPerformanceMode == null
        ? (downloadThreads != 4 ||
                  maxParallelUploads != 2 ||
                  previewLoadConcurrency != 1 ||
                  !previewEnabled
              ? 'manual'
              : 'automatic')
        : _validPerformanceMode(storedPerformanceMode);
    return AppSettings(
      botToken: botToken,
      guildId: values['guildId'] ?? '',
      namesChannelId: values['namesChannelId'] ?? '',
      appsForumId: values['appsForumId'] ?? '',
      foldersForumId: values['foldersForumId'] ?? '',
      serialChannelId: values['serialChannelId'] ?? '',
      namesChannelName: values['namesChannelName'] ?? '',
      appsForumName: values['appsForumName'] ?? '',
      foldersForumName: values['foldersForumName'] ?? '',
      serialChannelName: values['serialChannelName'] ?? '',
      channelLookupMode: _validChannelLookupMode(values['channelLookupMode']),
      language: _validLanguage(values['language']),
      themeMode: _validThemeMode(values['themeMode']),
      performanceMode: performanceMode,
      downloadThreads: downloadThreads,
      maxParallelUploads: maxParallelUploads,
      autoResumeTransfers: values['autoResumeTransfers'] == 'true',
      transferNotificationsEnabled:
          (values['transferNotificationsEnabled'] ?? 'true') != 'false',
      keepTransferHistory: (values['keepTransferHistory'] ?? 'true') != 'false',
      cleanTemporaryOnCancel:
          (values['cleanTemporaryOnCancel'] ?? 'true') != 'false',
      previewEnabled: previewEnabled,
      keepPreviewThumbnails: keepPreviewThumbnails,
      previewLoadConcurrency: previewLoadConcurrency,
      videoPreviewQuality: _validVideoPreviewQuality(
        values['videoPreviewQuality'],
      ),
      generateVideoPreviews480p: values['generateVideoPreviews480p'] == null
          ? _validVideoPreviewQuality(values['videoPreviewQuality']) !=
                'original'
          : values['generateVideoPreviews480p'] != 'false',
      videoPrefetchChunks:
          (int.tryParse(values['videoPrefetchChunks'] ?? '') ?? 1).clamp(0, 6),
      animationsEnabled: (values['animationsEnabled'] ?? 'true') != 'false',
      defaultDownloadPath: values['defaultDownloadPath'] ?? '',
      defaultViewMode: values['defaultViewMode'] ?? 'grid',
      fileEncryptionMode: _validFileEncryptionMode(
        values['fileEncryptionMode'],
      ),
      galleryBackup: GalleryBackupSettings.fromPreferences(values),
    );
  }

  static String _validLanguage(String? value) {
    final preference = value?.trim();
    return preference == null || preference.isEmpty ? 'system' : preference;
  }

  static String _validChannelLookupMode(String? value) {
    return value == 'id' || value == 'name' ? value! : 'auto';
  }

  static String _validThemeMode(String? value) {
    return switch (value) {
      'light' || 'dark' || 'system' => value!,
      _ => 'system',
    };
  }

  static String _validVideoPreviewQuality(String? value) {
    return switch (value) {
      'low' || 'original' => value!,
      _ => 'low',
    };
  }

  static String _validFileEncryptionMode(String? value) {
    return switch (value) {
      'custom' => 'custom',
      _ => 'standard',
    };
  }

  static String _validPerformanceMode(String? value) {
    return switch (value) {
      'minimum' || 'standard' || 'balanced' || 'full' || 'manual' => value!,
      _ => 'automatic',
    };
  }
}
