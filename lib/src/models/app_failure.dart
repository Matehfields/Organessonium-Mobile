import 'dart:io';

/// Stable failures reported by services for localization at presentation.
enum AppFailureCode {
  discordAllChannelIdsRequired,
  discordBotHasNoServer,
  discordDefaultChannelsAmbiguous,
  discordDefaultChannelsMissing,
  discordBotServersAmbiguous,
  discordConfigurationIncomplete,
  discordAllChannelNamesRequired,
  discordNamedChannelsAmbiguous,
  discordNamedChannelsMissing,
  discordConfigurationRequired,
  discordDuplicateFolderIndex,
  discordFolderIndexMissing,
  discordFolderIndexRootMissing,
  discordFolderThreadMissing,
  discordMetadataMessageIdMissing,
  discordMetadataAuthorMismatch,
  discordMetadataInvalid,
  discordFolderSerialMissing,
  discordIndexSerialMessageInvalid,
  discordSerialChecksumMismatch,
  discordSerialBinaryMissing,
  discordSerialCorrupt,
  discordSerialChannelMissing,
  discordSerialIdMismatch,
  discordSerialMappingMissing,
  discordSerialMappingRemoved,
  uploadSourceNotFound,
  discordFileThreadMissing,
  discordAttachmentEmpty,
  discordAttachmentLengthMismatch,
  discordRebuiltFileEmpty,
  discordItemReplacedBeforeDeletion,
  discordRegistryRevisionConflict,
  discordFolderRouteMismatch,
  discordFolderIndexRevisionConflict,
  discordNamesChannelType,
  discordFilesChannelType,
  discordFoldersChannelType,
  discordSerialChannelType,
  discordChannelsDifferentServers,
  discordVirtualFolderDeletion,
  discordFolderNotEmpty,
  discordFolderDeletionUnverified,
  discordFolderCreationPending,
  discordFolderCreationConflict,
  trashRelocationPending,
  trashRelocationConflict,
  trashAlreadyPresent,
  trashRestoreParentFirst,
  trashRestoreInformationMissing,
  trashDestinationNameConflict,
  trashFolderCycle,
  trashDestinationUnavailable,
  trashSourceUnavailable,
  trashChildUnavailable,
  discordAttachmentUrlMissing,
  downloadCustomKeyAuthenticationFailed,
  downloadAuthenticationFailed,
  downloadEncryptedValidationFailed,
  downloadCustomKeyRequired,
  discordInvalidToken,
  discordTemporarilyRateLimited,
  discordNetworkFailure,
  discordHttpFailure,
  discordAttachmentRetriesLength,
  discordAttachmentRetriesEmpty,
}

/// A failure code and its display arguments. Diagnostic messages stay separate.
class AppFailure {
  const AppFailure(this.code, [this.arguments = const []]);

  final AppFailureCode code;
  final List<Object> arguments;
}

abstract interface class LocalizableFailure {
  AppFailure? get failure;
}

class LocalizedStateError extends StateError implements LocalizableFailure {
  LocalizedStateError(this.failure) : super(failure.code.name);

  @override
  final AppFailure failure;
}

class LocalizedFileSystemException extends FileSystemException
    implements LocalizableFailure {
  LocalizedFileSystemException(this.failure, [String? path])
    : super(failure.code.name, path);

  @override
  final AppFailure failure;
}
