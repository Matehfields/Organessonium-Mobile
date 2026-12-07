import 'package:flutter/services.dart';

import '../models/app_failure.dart';
import '../services/crypto/custom_encryption_key_manager.dart';
import 'app_strings.dart';

/// Resolves application failures without changing diagnostic exception text.
String localizedError(Object? error, AppLocalizations strings) {
  if (error is InvalidEncryptionRecoveryFileException) {
    return error.reason == 'OEK2 authentication failed'
        ? strings.invalidRecoveryPassword
        : strings.invalidRecoveryFile;
  }
  if (error is PlatformException) {
    final message = switch (error.code) {
      'missing_source' => strings.nativeSourceMissing,
      'missing_paths' => strings.nativeVideoPathsMissing,
      'picker_busy' => strings.nativePickerBusy,
      'missing_uri' => strings.nativePickerUriMissing,
      'save_busy' => strings.nativeSaveBusy,
      'storage_permission_denied' => strings.nativeStoragePermissionDenied,
      'video_not_found' => strings.nativeSourceVideoNotFound,
      _ => null,
    };
    if (message != null) return message;
  }
  if (error is! LocalizableFailure || error.failure == null) {
    return error.toString();
  }
  final failure = error.failure!;
  final arguments = failure.arguments;
  return switch (failure.code) {
    AppFailureCode.discordAllChannelIdsRequired =>
      strings.discordAllChannelIdsRequired,
    AppFailureCode.discordBotHasNoServer => strings.discordBotHasNoServer,
    AppFailureCode.discordDefaultChannelsAmbiguous =>
      strings.discordDefaultChannelsAmbiguous,
    AppFailureCode.discordDefaultChannelsMissing =>
      strings.discordDefaultChannelsMissing,
    AppFailureCode.discordBotServersAmbiguous =>
      strings.discordBotServersAmbiguous,
    AppFailureCode.discordConfigurationIncomplete =>
      strings.discordConfigurationIncomplete,
    AppFailureCode.discordAllChannelNamesRequired =>
      strings.discordAllChannelNamesRequired,
    AppFailureCode.discordNamedChannelsAmbiguous =>
      strings.discordNamedChannelsAmbiguous,
    AppFailureCode.discordNamedChannelsMissing =>
      strings.discordNamedChannelsMissing,
    AppFailureCode.discordConfigurationRequired =>
      strings.discordConfigurationRequired,
    AppFailureCode.discordDuplicateFolderIndex =>
      strings.discordDuplicateFolderIndex,
    AppFailureCode.discordFolderIndexMissing =>
      strings.discordFolderIndexMissing,
    AppFailureCode.discordFolderIndexRootMissing =>
      strings.discordFolderIndexRootMissing,
    AppFailureCode.discordFolderThreadMissing =>
      strings.discordFolderThreadMissing(arguments[0] as String),
    AppFailureCode.discordMetadataMessageIdMissing =>
      strings.discordMetadataMessageIdMissing,
    AppFailureCode.discordMetadataAuthorMismatch =>
      strings.discordMetadataAuthorMismatch,
    AppFailureCode.discordMetadataInvalid => strings.discordMetadataInvalid,
    AppFailureCode.discordFolderSerialMissing =>
      strings.discordFolderSerialMissing(arguments[0] as String),
    AppFailureCode.discordIndexSerialMessageInvalid =>
      strings.discordIndexSerialMessageInvalid,
    AppFailureCode.discordSerialChecksumMismatch =>
      strings.discordSerialChecksumMismatch,
    AppFailureCode.discordSerialBinaryMissing =>
      strings.discordSerialBinaryMissing,
    AppFailureCode.discordSerialCorrupt => strings.discordSerialCorrupt,
    AppFailureCode.discordSerialChannelMissing =>
      strings.discordSerialChannelMissing,
    AppFailureCode.discordSerialIdMismatch => strings.discordSerialIdMismatch,
    AppFailureCode.discordSerialMappingMissing =>
      strings.discordSerialMappingMissing(arguments[0] as String),
    AppFailureCode.discordSerialMappingRemoved =>
      strings.discordSerialMappingRemoved,
    AppFailureCode.uploadSourceNotFound => strings.uploadSourceNotFound,
    AppFailureCode.discordFileThreadMissing => strings.discordFileThreadMissing,
    AppFailureCode.discordAttachmentEmpty => strings.discordAttachmentEmpty(
      arguments[0] as int,
      arguments[1] as int,
    ),
    AppFailureCode.discordAttachmentLengthMismatch =>
      strings.discordAttachmentLengthMismatch(
        arguments[0] as int,
        arguments[1] as int,
        arguments[2] as int,
        arguments[3] as int,
      ),
    AppFailureCode.discordRebuiltFileEmpty => strings.discordRebuiltFileEmpty,
    AppFailureCode.discordItemReplacedBeforeDeletion =>
      strings.discordItemReplacedBeforeDeletion,
    AppFailureCode.discordRegistryRevisionConflict =>
      strings.discordRegistryRevisionConflict,
    AppFailureCode.discordFolderRouteMismatch =>
      strings.discordFolderRouteMismatch,
    AppFailureCode.discordFolderIndexRevisionConflict =>
      strings.discordFolderIndexRevisionConflict,
    AppFailureCode.discordNamesChannelType => strings.discordNamesChannelType,
    AppFailureCode.discordFilesChannelType => strings.discordFilesChannelType,
    AppFailureCode.discordFoldersChannelType =>
      strings.discordFoldersChannelType,
    AppFailureCode.discordSerialChannelType => strings.discordSerialChannelType,
    AppFailureCode.discordChannelsDifferentServers =>
      strings.discordChannelsDifferentServers,
    AppFailureCode.discordVirtualFolderDeletion =>
      strings.discordVirtualFolderDeletion,
    AppFailureCode.discordFolderNotEmpty => strings.discordFolderNotEmpty,
    AppFailureCode.discordFolderDeletionUnverified =>
      strings.discordFolderDeletionUnverified,
    AppFailureCode.discordFolderCreationPending =>
      strings.discordFolderCreationPending,
    AppFailureCode.discordFolderCreationConflict =>
      strings.discordFolderCreationConflict,
    AppFailureCode.trashRelocationPending => strings.trashRelocationPending,
    AppFailureCode.trashRelocationConflict => strings.trashRelocationConflict,
    AppFailureCode.trashAlreadyPresent => strings.alreadyInTrash,
    AppFailureCode.trashRestoreParentFirst => strings.trashRestoreParentFirst,
    AppFailureCode.trashRestoreInformationMissing =>
      strings.trashRestoreInformationMissing,
    AppFailureCode.trashDestinationNameConflict =>
      strings.trashDestinationNameConflict,
    AppFailureCode.trashFolderCycle => strings.trashFolderCycle,
    AppFailureCode.trashDestinationUnavailable =>
      strings.trashDestinationUnavailable,
    AppFailureCode.trashSourceUnavailable => strings.trashSourceUnavailable,
    AppFailureCode.trashChildUnavailable => strings.trashChildUnavailable,
    AppFailureCode.discordAttachmentUrlMissing =>
      strings.discordAttachmentUrlMissing,
    AppFailureCode.downloadCustomKeyAuthenticationFailed =>
      strings.downloadCustomKeyAuthenticationFailed,
    AppFailureCode.downloadAuthenticationFailed =>
      strings.downloadAuthenticationFailed,
    AppFailureCode.downloadEncryptedValidationFailed =>
      strings.downloadEncryptedValidationFailed,
    AppFailureCode.downloadCustomKeyRequired =>
      strings.downloadCustomKeyRequired,
    AppFailureCode.discordInvalidToken => strings.discordInvalidToken,
    AppFailureCode.discordTemporarilyRateLimited =>
      strings.discordTemporarilyRateLimited,
    AppFailureCode.discordHttpFailure => strings.discordHttpFailure(
      arguments.first.toString(),
    ),
    AppFailureCode.discordNetworkFailure => strings.discordNetworkFailure(
      arguments.single as String,
    ),
    AppFailureCode.discordAttachmentRetriesLength =>
      strings.discordAttachmentRetriesLength(
        arguments[0] as int,
        arguments[1] as int,
      ),
    AppFailureCode.discordAttachmentRetriesEmpty =>
      strings.discordAttachmentRetriesEmpty,
  };
}
