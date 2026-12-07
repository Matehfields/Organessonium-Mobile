part of 'discord_rest_storage_service.dart';

enum _FolderReadIssue {
  mappingChanged,
  historyUnconfirmed,
  unreadableMessage,
  childPresent,
  remoteUnavailable,
}

typedef _FolderDeletionRead = ({
  List<OrganessoniumFile> entries,
  bool complete,
  _FolderReadIssue? reason,
  String? revision,
  Set<String> unclassified,
});

typedef _TrashDocument = ({
  OrganessoniumFile entry,
  Map<String, dynamic> json,
  String channelId,
});

class _MutationTrace {
  _MutationTrace(this.log)
    : sequence = ++_sequence,
      clock = Stopwatch()..start();

  static int _sequence = 0;
  final DebugLogService log;
  final int sequence;
  final Stopwatch clock;
  int pageReads = 0;
  int messageReads = 0;
  int attachmentReads = 0;
  int posts = 0;
  int deletes = 0;

  void record(String event, {int? statusCode}) {
    log.recordStorageMutation(event, {
      'operationSequence': sequence,
      'elapsedMs': clock.elapsedMilliseconds,
      'statusCode': ?statusCode,
      'pageReads': pageReads,
      'messageReads': messageReads,
      'attachmentReads': attachmentReads,
      'posts': posts,
      'deletes': deletes,
    });
  }
}

extension _DiscordTrashVerification on DiscordRestStorageService {
  Future<Map<String, dynamic>?> _readMutationJson(
    DiscordMessageDto message,
    _MutationTrace trace,
  ) => _metadataService.readJsonMessage(
    content: message.content,
    attachments: _metadataAttachments(message),
    loadAttachment: (attachment) {
      trace.attachmentReads++;
      return _downloadMetadataAttachment(attachment);
    },
  );

  Future<DiscordMessageDto?> _readMutationMessage(
    String channelId,
    String messageId,
    _MutationTrace trace,
  ) async {
    trace.messageReads++;
    try {
      final message = await _getMessage(
        channelId,
        messageId,
        decodeContent: false,
      );
      if (message.id != messageId) {
        throw const FormatException('Unexpected Discord message identity.');
      }
      return message;
    } on DiscordRestException catch (error) {
      final data = error.responseData;
      if (error.statusCode == 404 && data is Map && data['code'] == 10008) {
        return null;
      }
      rethrow;
    }
  }

  Future<_TrashDocument?> _readExactTrashDocument(
    String channelId,
    String messageId,
    _MutationTrace trace,
  ) async {
    final message = await _readMutationMessage(channelId, messageId, trace);
    if (message == null) return null;
    final json = message.authorIsBot
        ? await _readMutationJson(message, trace)
        : null;
    if (json == null) {
      throw const FormatException('Unreadable mutation metadata.');
    }
    final entry = _metadataService
        .parseMap(json)
        .toOrganessoniumFile(metadataMessageId: message.id);
    return (entry: entry, json: json, channelId: channelId);
  }

  Future<bool> _matchesFolderMapping(
    FolderIndexEntry mapping,
    _MutationTrace trace, {
    bool matchSerial = true,
  }) async {
    final legacyId = _legacyFolderIndexMessageId;
    final messageId = legacyId ?? mapping.namesMessageId;
    if (messageId.isEmpty) return false;
    final message = await _readMutationMessage(
      settings.namesChannelId.trim(),
      messageId,
      trace,
    );
    if (message == null || !message.authorIsBot) return false;
    final json = await _readMutationJson(message, trace);
    if (json == null) return false;
    final current = legacyId != null
        ? FolderIndexManifest.fromJson(json)[mapping.folderId]
        : FolderIndexEntry.fromMappingJson(json, namesMessageId: messageId);
    return current?.folderId == mapping.folderId &&
        current?.threadId == mapping.threadId &&
        (!matchSerial ||
            (current?.serialMessageId == mapping.serialMessageId &&
                current?.serialSha256 == mapping.serialSha256));
  }

  Future<_FolderDeletionRead> _readFolderForDeletion(
    FolderIndexEntry mapping,
    _MutationTrace trace,
  ) async {
    _FolderDeletionRead result({
      _FolderReadIssue? reason,
      Iterable<OrganessoniumFile> entries = const [],
      String? revision,
      Set<String> unclassified = const {},
    }) => (
      entries: List.unmodifiable(entries),
      complete: reason == null,
      reason: reason,
      revision: revision,
      unclassified: Set.unmodifiable(unclassified),
    );

    late final List<DiscordMessageDto> batch;
    try {
      if (!await _matchesFolderMapping(mapping, trace)) {
        return result(reason: _FolderReadIssue.mappingChanged);
      }
      trace.pageReads++;
      batch = await _getMessagePage(
        mapping.threadId,
        decodeContent: false,
        requireCompletePage: true,
        retryRateLimit: false,
        limit: 2,
      );
    } on DiscordRestException catch (error) {
      trace.record(
        'trash.folder_delete.remote_unavailable',
        statusCode: error.statusCode,
      );
      return result(reason: _FolderReadIssue.remoteUnavailable);
    } on FormatException {
      return result(reason: _FolderReadIssue.unreadableMessage);
    }
    // An empty page can also mean READ_MESSAGE_HISTORY is missing. A complete
    // empty-folder proof must include its validated forum starter message.
    if (batch.isEmpty) {
      return result(reason: _FolderReadIssue.historyUnconfirmed);
    }
    if (batch.length == 2 && batch.first.id == batch.last.id) {
      return result(
        reason: _FolderReadIssue.unreadableMessage,
        unclassified: {batch.first.id},
      );
    }
    var foundHeader = false;
    final unclassified = <String>{};
    final entries = <OrganessoniumFile>[];
    for (final message in batch) {
      try {
        final json = message.authorIsBot
            ? await _readMutationJson(message, trace)
            : null;
        if (json != null) {
          if (message.id == mapping.threadId &&
              json['entryType'] == folderIndexHeaderEntryType &&
              json['schemaVersion'] == folderIndexSchemaVersion &&
              json['folderId'] == mapping.folderId &&
              json['parentFolderId'] is String &&
              (json['parentFolderId'] as String).isNotEmpty &&
              json['name'] is String) {
            foundHeader = true;
            continue;
          }
          final child = _metadataService
              .parseMap(json)
              .toOrganessoniumFile(metadataMessageId: message.id);
          if (child.parentFolderId == mapping.folderId) {
            entries.add(child);
            continue;
          }
        }
      } catch (error) {
        trace.record(
          'trash.folder_delete.unreadable',
          statusCode: error is DiscordRestException ? error.statusCode : null,
        );
      }
      unclassified.add(message.id);
    }
    final reason = switch ((
      unclassified.isNotEmpty,
      entries.isNotEmpty,
      foundHeader,
    )) {
      (true, _, _) => _FolderReadIssue.unreadableMessage,
      (_, true, _) => _FolderReadIssue.childPresent,
      (_, _, false) => _FolderReadIssue.historyUnconfirmed,
      _ => null,
    };
    return result(
      reason: reason,
      revision: batch.first.id,
      entries: entries,
      unclassified: unclassified,
    );
  }

  Future<void> _deleteEmptyFolder(OrganessoniumFile file) async {
    final trace = _MutationTrace(_debugLog);
    trace.record('trash.folder_delete.started');
    final unverifiable = LocalizedStateError(
      const AppFailure(AppFailureCode.discordFolderDeletionUnverified),
    );
    try {
      final index = await loadFolderIndex();
      final folder = index[file.id];
      final parent = index[file.parentFolderId];
      if (folder == null ||
          parent == null ||
          folder.threadId == parent.threadId ||
          file.namesMessageId.trim().isEmpty ||
          (file.threadId.isNotEmpty && file.threadId != folder.threadId) ||
          !await _matchesFolderMapping(parent, trace)) {
        throw unverifiable;
      }
      final source = await _readExactTrashDocument(
        parent.threadId,
        file.namesMessageId,
        trace,
      );
      if (source == null) {
        // The parent locator was already removed in an earlier attempt.
        trace.record('trash.folder_delete.already_unlinked');
        return;
      }
      if (!source.entry.isFolder ||
          source.entry.id != file.id ||
          source.entry.parentFolderId != file.parentFolderId ||
          (source.json['threadId'] != null &&
              source.json['threadId'] != folder.threadId)) {
        throw unverifiable;
      }
      final observed = await _readFolderForDeletion(folder, trace);
      if (observed.entries.isNotEmpty) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.discordFolderNotEmpty),
        );
      }
      if (!observed.complete) {
        trace.record(
          'trash.folder_delete.${observed.reason!.name.toLowerCase()}',
        );
        throw unverifiable;
      }
      if (!await _matchesFolderMapping(parent, trace)) throw unverifiable;
      // Discord has no cross-client fence for folder writers. Keep the thread,
      // serial and mapping recoverable even if a writer races this final check.
      await _shared.withThread(parent.threadId, () async {
        final finalParent = await _readExactTrashDocument(
          parent.threadId,
          file.namesMessageId,
          trace,
        );
        if (finalParent == null ||
            _trashDocumentHash(finalParent.json) !=
                _trashDocumentHash(source.json)) {
          throw unverifiable;
        }
        final rechecked = await _readFolderForDeletion(folder, trace);
        if (!rechecked.complete || rechecked.revision != observed.revision) {
          throw unverifiable;
        }
        trace.deletes++;
        await _deleteMessage(
          parent.threadId,
          file.namesMessageId,
          verifyMissing: true,
        );
      });
      trace.record('trash.folder_delete.unlinked');
    } catch (error) {
      trace.record(
        'trash.folder_delete.blocked',
        statusCode: error is DiscordRestException ? error.statusCode : null,
      );
      if (error is LocalizedStateError) rethrow;
      throw unverifiable;
    }
  }
}

String _trashDocumentHash(Map<String, dynamic> json) {
  Object? ordered(Object? value) => switch (value) {
    Map<String, dynamic>() => {
      for (final key in value.keys.toList()..sort()) key: ordered(value[key]),
    },
    List() => value.map(ordered).toList(),
    _ => value,
  };
  return sha256.convert(utf8.encode(jsonEncode(ordered(json)))).toString();
}

enum _TrashMovePhase {
  prepared,
  destinationPending,
  destinationConfirmed,
  sourceIndeterminate,
  sourceRemoved,
  completed,
  conflict,
}

class _TrashMoveIntent {
  _TrashMoveIntent(this.data);

  final Map<String, dynamic> data;

  _TrashMovePhase get phase =>
      _TrashMovePhase.values.byName(data['phase'] as String);
  set phase(_TrashMovePhase value) => data['phase'] = value.name;

  String get id => data['id'] as String;
  String get version => data['version'] as String;
  String get destinationVersion =>
      data['destinationVersion'] as String? ?? version;
  String get entryType => data['entryType'] as String;
  bool get restore => data['restore'] as bool;
  String? get registryDraft => data['registryDraft'] as String?;
  String? get requestHash => data['requestHash'] as String?;
  String get sourceFolder => data['sourceFolder'] as String;
  String get sourceChannel => data['sourceChannel'] as String;
  String get sourceMessage => data['sourceMessage'] as String;
  String get sourceHash => data['sourceHash'] as String;
  String get destinationFolder => data['destinationFolder'] as String;
  String get destinationChannel => data['destinationChannel'] as String;
  String get destinationHash => data['destinationHash'] as String;
  String? get destinationMessage => data['destinationMessage'] as String?;

  bool matches(_TrashDocument doc, {required bool destination}) {
    final file = doc.entry;
    return file.id == id &&
        file.type.name == entryType &&
        _trashMutationVersion(file) ==
            (destination ? destinationVersion : version) &&
        file.parentFolderId ==
            (destination ? destinationFolder : sourceFolder) &&
        _trashDocumentHash(doc.json) ==
            (destination ? destinationHash : sourceHash);
  }

  Map<String, dynamic> destinationJson(Map<String, dynamic> source) {
    final json = Map<String, dynamic>.of(source)
      ..['parentFolderId'] = destinationFolder;
    if (restore) {
      json.remove('trash');
    } else {
      json['trash'] = TrashMetadata(
        originalParentFolderId: sourceFolder,
        deletedAt: DateTime.parse(data['deletedAt'] as String),
      ).toJson();
    }
    return json;
  }
}

const _trashMovePrefix = 'trash_move_';
const _registryMovePrefix = 'registry_move_';

String _trashMutationVersion(OrganessoniumFile file) => file.isFolder
    ? file.uploadedAt.toUtc().toIso8601String()
    : file.versionIdentity;

extension _DiscordTrashMoves on DiscordRestStorageService {
  // The local writer lock is shared with other mutations. Bind intent lookup
  // separately to the resolved server and bot without storing the token.
  String _computeTrashMoveScope() => _trashDocumentHash({
    'guild': settings.guildId.trim(),
    'names': settings.namesChannelId.trim(),
    'files': settings.appsForumId.trim(),
    'folders': settings.foldersForumId.trim(),
    'serial': settings.serialChannelId.trim(),
    'credential': settings.botToken.trim(),
    'mode': settings.fileEncryptionMode,
  });

  String _moveItemPrefix(OrganessoniumFile entry, String prefix) =>
      '$prefix${_trashDocumentHash({'id': entry.id, 'type': entry.type.name})}_';

  String _trashMoveKey(OrganessoniumFile entry, bool restore) =>
      '${_moveItemPrefix(entry, _trashMovePrefix)}${_trashDocumentHash({'parent': entry.parentFolderId, 'message': entry.namesMessageId, 'restore': restore})}';

  String _registryMoveKey(OrganessoniumFile entry) =>
      '${_moveItemPrefix(entry, _registryMovePrefix)}${_trashDocumentHash({'parent': entry.parentFolderId, 'message': entry.namesMessageId})}';

  Future<void> _saveTrashIntent(
    String key,
    _TrashMoveIntent intent,
    _TrashMovePhase phase,
    _MutationTrace trace,
  ) async {
    intent.phase = phase;
    await _shared.local.write(_trashMoveScope, key, intent.data);
    trace.record('trash.move.${phase.name.toLowerCase()}');
  }

  Future<_TrashMoveIntent?> _loadTrashIntent(String key) async {
    final data = await _shared.local.read(_trashMoveScope, key);
    if (data == null) return null;
    if (data['schemaVersion'] != 1 || data['scope'] != _trashMoveScope) {
      throw const FormatException('Unsupported Trash move intent.');
    }
    return _TrashMoveIntent(data);
  }

  Future<void> _confirmNoOtherMove(OrganessoniumFile file, String key) async {
    for (final prefix in [_trashMovePrefix, _registryMovePrefix]) {
      final intents = await _shared.local.intents(
        _trashMoveScope,
        prefix: _moveItemPrefix(file, prefix),
      );
      if (intents.entries.any(
        (entry) =>
            entry.key != key &&
            entry.value['phase'] != _TrashMovePhase.completed.name,
      )) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashRelocationConflict),
        );
      }
    }
  }

  Future<OrganessoniumFile> _runRelocation(
    OrganessoniumFile entry, {
    required String destinationFolderId,
    required String destinationPath,
    bool restore = false,
    OrganessoniumFile? replacement,
    CancelToken? cancelToken,
    _DiscordRetryWait? onRetryWait,
  }) {
    final key = replacement == null
        ? _trashMoveKey(entry, restore)
        : _registryMoveKey(entry);
    final requestHash = replacement == null
        ? null
        : _trashDocumentHash(
            _metadataService.metadataFromFile(replacement).toJson(),
          );
    return _shared.locked(() async {
      _throwIfCancelled(cancelToken);
      final trace = _MutationTrace(_debugLog)..record('trash.move.started');
      _TrashDocument? preparedSource;
      var intent = await _loadTrashIntent(key);
      if (intent != null &&
          (intent.destinationFolder != destinationFolderId ||
              intent.requestHash != requestHash)) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashRelocationConflict),
        );
      }
      if (intent == null) {
        await _confirmNoOtherMove(entry, key);
        if (entry.isFolder &&
            const {
              organessoniumRootFolderId,
              organessoniumSynchronizedRootFolderId,
              organessoniumTrashFolderId,
              favoritesSerialId,
              storageJournalFolderId,
            }.contains(entry.id)) {
          throw LocalizedStateError(
            const AppFailure(AppFailureCode.discordVirtualFolderDeletion),
          );
        }
        final source = await _readTrashMetadata(entry, trace: trace);
        preparedSource = source;
        if (entry.isFile &&
            entry.versionId.isNotEmpty &&
            entry.versionId != source.entry.versionId) {
          throw LocalizedStateError(
            const AppFailure(AppFailureCode.trashRelocationConflict),
          );
        }
        if (replacement != null
            ? source.entry.trash != null ||
                  source.entry.parentFolderId == organessoniumTrashFolderId ||
                  destinationFolderId == organessoniumTrashFolderId ||
                  replacement.id != entry.id ||
                  replacement.type != entry.type
            : restore
            ? source.entry.parentFolderId != organessoniumTrashFolderId ||
                  source.entry.trash == null ||
                  destinationFolderId == organessoniumTrashFolderId
            : destinationFolderId != organessoniumTrashFolderId ||
                  source.entry.trash != null) {
          throw StateError(
            'Movimentação inválida. Atualize a lista antes de continuar.',
          );
        }
        final index = await loadFolderIndex();
        final destination = index[destinationFolderId];
        if (destination == null || source.channelId == destination.threadId) {
          throw LocalizedStateError(
            const AppFailure(AppFailureCode.trashRelocationConflict),
          );
        }
        final data = <String, dynamic>{
          'schemaVersion': 1,
          'scope': _trashMoveScope,
          'id': source.entry.id,
          'version': _trashMutationVersion(source.entry),
          'entryType': source.entry.type.name,
          'restore': restore,
          'sourceFolder': source.entry.parentFolderId,
          'sourceChannel': source.channelId,
          'sourceMessage': source.entry.namesMessageId,
          'sourceHash': _trashDocumentHash(source.json),
          'destinationFolder': destinationFolderId,
          'destinationChannel': destination.threadId,
          if (!restore && replacement == null)
            'deletedAt': DateTime.now().toUtc().toIso8601String(),
        };
        intent = _TrashMoveIntent(data);
        final Map<String, dynamic> json;
        if (replacement == null) {
          json = intent.destinationJson(source.json);
          _metadataService.parseMap(json);
        } else {
          final edited = _applyLatestOrganizationChange(
            entry,
            replacement,
            source.entry,
          );
          json = _metadataService.mergeEntryJson(
            source.json,
            _metadataService.metadataFromFile(edited),
          );
          if (source.entry.isFolder) {
            data['renameThread'] = source.entry.name != edited.name;
          }
          data['requestHash'] = requestHash;
          data['destinationVersion'] = _trashMutationVersion(
            _metadataService.parseMap(json).toOrganessoniumFile(),
          );
          data['registryDraft'] = await _metadataService.codec.encode(
            jsonEncode(json),
          );
        }
        data['destinationHash'] = _trashDocumentHash(json);
        await _saveTrashIntent(key, intent, _TrashMovePhase.prepared, trace);
      }
      final saved = await _advanceTrashMove(
        key,
        intent,
        trace,
        preparedSource: preparedSource,
        cancelToken: cancelToken,
        onRetryWait: onRetryWait,
      );
      final local = replacement ?? entry;
      final keepCache =
          replacement == null || saved.canReusePayloadDetails(local);
      return saved.copyWith(
        path: destinationPath,
        cacheLocalPath: keepCache ? local.cacheLocalPath : '',
        thumbnailPath: keepCache ? local.thumbnailPath : '',
        availableOffline: keepCache && local.availableOffline,
      );
    });
  }

  Future<OrganessoniumFile?> _resumeTrashMove(
    OrganessoniumFile entry, {
    required bool restore,
  }) async {
    final key = _trashMoveKey(entry, restore);
    if (await _loadTrashIntent(key) == null) return null;
    return _shared.locked(() async {
      final intent = await _loadTrashIntent(key);
      if (intent == null) return null;
      final trace = _MutationTrace(_debugLog)..record('trash.move.resumed');
      return _advanceTrashMove(key, intent, trace);
    });
  }

  Future<void> _recoverRelocations() async {
    final Map<String, Map<String, dynamic>> intents;
    try {
      intents = {
        for (final prefix in [_trashMovePrefix, _registryMovePrefix])
          ...await _shared.local.intents(_trashMoveScope, prefix: prefix),
      };
    } catch (error, stackTrace) {
      await _debugLog.log(
        'trash.move.intent_unreadable',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    for (final entry in intents.entries) {
      if (entry.value['scope'] != _trashMoveScope ||
          entry.value['phase'] == _TrashMovePhase.conflict.name ||
          entry.value['phase'] == _TrashMovePhase.completed.name) {
        continue;
      }
      try {
        await _shared.locked(() async {
          final intent = await _loadTrashIntent(entry.key);
          if (intent == null || intent.phase == _TrashMovePhase.completed) {
            return;
          }
          final trace = _MutationTrace(_debugLog)
            ..record('trash.move.recovered');
          await _advanceTrashMove(entry.key, intent, trace);
        });
      } catch (error, stackTrace) {
        if (error is DioException && CancelToken.isCancel(error)) rethrow;
        await _debugLog.log(
          'trash.move.recovery_pending',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  Future<Never> _recordTrashConflict(
    String key,
    _TrashMoveIntent intent,
    _MutationTrace trace,
  ) async {
    await _saveTrashIntent(key, intent, _TrashMovePhase.conflict, trace);
    throw LocalizedStateError(
      const AppFailure(AppFailureCode.trashRelocationConflict),
    );
  }

  Future<OrganessoniumFile> _advanceTrashMove(
    String key,
    _TrashMoveIntent intent,
    _MutationTrace trace, {
    _TrashDocument? preparedSource,
    CancelToken? cancelToken,
    _DiscordRetryWait? onRetryWait,
  }) async {
    final pending = LocalizedStateError(
      const AppFailure(AppFailureCode.trashRelocationPending),
    );
    Future<_TrashDocument?> readSource() => _readExactTrashDocument(
      intent.sourceChannel,
      intent.sourceMessage,
      trace,
    );

    _StorageClaim? claim;
    try {
      if (intent.phase == _TrashMovePhase.conflict) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashRelocationConflict),
        );
      }
      final index = await loadFolderIndex();
      final destinationMapping = index[intent.destinationFolder];
      final sourceMapping = index[intent.sourceFolder];
      final sourceUsesNames =
          intent.sourceChannel == settings.namesChannelId.trim();
      if (destinationMapping == null ||
          destinationMapping.threadId != intent.destinationChannel ||
          (!sourceUsesNames &&
              sourceMapping?.threadId != intent.sourceChannel) ||
          (intent.phase != _TrashMovePhase.prepared &&
              !await _matchesFolderMapping(
                destinationMapping,
                trace,
                matchSerial: false,
              )) ||
          (!sourceUsesNames &&
              !await _matchesFolderMapping(
                sourceMapping!,
                trace,
                matchSerial: false,
              ))) {
        return _recordTrashConflict(key, intent, trace);
      }
      final source = preparedSource ?? await readSource();
      if (source != null && !intent.matches(source, destination: false)) {
        return _recordTrashConflict(key, intent, trace);
      }
      if (intent.phase == _TrashMovePhase.prepared) {
        if (source == null) return _recordTrashConflict(key, intent, trace);
        if (intent.restore && source.entry.isFolder) {
          final sourceName = source.entry.name.toLowerCase();
          final siblings = await loadFolderEntries(
            folderId: intent.destinationFolder,
          );
          if (siblings.any(
            (file) =>
                file.isFolder &&
                file.id != intent.id &&
                file.name.toLowerCase() == sourceName,
          )) {
            throw LocalizedStateError(
              const AppFailure(AppFailureCode.trashDestinationNameConflict),
            );
          }
        }
        final draft = intent.registryDraft;
        final json = draft == null
            ? intent.destinationJson(source.json)
            : MetadataCodec.parseObject(
                await _metadataService.codec.decode(
                  draft,
                  requireEncrypted: true,
                ),
              );
        if (_trashDocumentHash(json) != intent.destinationHash) {
          return _recordTrashConflict(key, intent, trace);
        }
        await _verifyFolderWrite(
          intent.destinationFolder,
          intent.destinationChannel,
          json,
        );
        final payload = await _metadataService.serializeJsonForDiscord(json);
        claim = await _shared.claim(source.entry);
        _throwIfCancelled(cancelToken);
        await _saveTrashIntent(
          key,
          intent,
          _TrashMovePhase.destinationPending,
          trace,
        );
        try {
          trace.posts++;
          final created = await _createMetadataMessageUnleased(
            intent.destinationChannel,
            payload,
            cancelToken: cancelToken,
            onRetryWait: onRetryWait,
            retryTransient: false,
          );
          if (created.id.isEmpty) throw pending;
          intent.data['destinationMessage'] = created.id;
          await _saveTrashIntent(
            key,
            intent,
            _TrashMovePhase.destinationPending,
            trace,
          );
        } on DiscordRestException catch (error) {
          // Explicit rejections do not commit the POST. A network/5xx result
          // could have committed, so only recovery by observation may follow.
          if (const {400, 401, 403, 429}.contains(error.statusCode)) {
            await _saveTrashIntent(
              key,
              intent,
              _TrashMovePhase.prepared,
              trace,
            );
          }
          rethrow;
        }
      }
      final destinationId = intent.destinationMessage;
      final destination = destinationId == null
          ? await _findPostedTrashDocument(key, intent, trace)
          : await _readExactTrashDocument(
              intent.destinationChannel,
              destinationId,
              trace,
            );
      if (destination == null) {
        if (destinationId != null) {
          return _recordTrashConflict(key, intent, trace);
        }
        throw pending;
      }
      if (!intent.matches(destination, destination: true)) {
        return _recordTrashConflict(key, intent, trace);
      }
      if (source == null &&
          intent.phase != _TrashMovePhase.sourceIndeterminate &&
          intent.phase != _TrashMovePhase.sourceRemoved &&
          intent.phase != _TrashMovePhase.completed) {
        return _recordTrashConflict(key, intent, trace);
      }
      if (intent.phase == _TrashMovePhase.destinationPending) {
        intent.data['destinationMessage'] = destination.entry.namesMessageId;
        await _saveTrashIntent(
          key,
          intent,
          _TrashMovePhase.destinationConfirmed,
          trace,
        );
      }
      if (intent.phase == _TrashMovePhase.completed ||
          intent.phase == _TrashMovePhase.sourceRemoved) {
        if (source != null) return _recordTrashConflict(key, intent, trace);
      } else {
        claim ??= await _shared.claim(destination.entry);
        Future<void> removeSource() async {
          final current = await readSource();
          if (current != null && !intent.matches(current, destination: false)) {
            await _recordTrashConflict(key, intent, trace);
          }
          final confirmed = await _readExactTrashDocument(
            intent.destinationChannel,
            destination.entry.namesMessageId,
            trace,
          );
          if (confirmed == null ||
              !intent.matches(confirmed, destination: true)) {
            await _recordTrashConflict(key, intent, trace);
          }
          if (current == null) {
            if (intent.phase != _TrashMovePhase.sourceIndeterminate) {
              await _recordTrashConflict(key, intent, trace);
            }
            return;
          }
          await _saveTrashIntent(
            key,
            intent,
            _TrashMovePhase.sourceIndeterminate,
            trace,
          );
          try {
            trace.deletes++;
            await _deleteMessage(
              intent.sourceChannel,
              intent.sourceMessage,
              verifyMissing: true,
            );
          } on DiscordRestException {
            // A lost response may follow a committed DELETE. Resolve it by
            // exact read; an authorization error can never stand for absence.
            if (await readSource() != null) rethrow;
          }
        }

        if (source == null) {
          await removeSource();
        } else {
          await _shared.withThread(intent.sourceChannel, removeSource);
        }
        await _saveTrashIntent(
          key,
          intent,
          _TrashMovePhase.sourceRemoved,
          trace,
        );
      }

      final saved = destination.entry.copyWith(
        threadId: destination.entry.isFolder
            ? index[destination.entry.id]?.threadId
            : null,
        status: OrganessoniumFileStatus.available,
      );
      if (intent.phase != _TrashMovePhase.completed) {
        if (intent.registryDraft != null &&
            saved.isFolder &&
            (intent.data['renameThread'] as bool? ??
                source?.entry.name != saved.name)) {
          final mapping = await _mappedFolderForRename(saved.id);
          await _setFolderThreadTitle(mapping, saved.name);
        }
        await _shared.publishFile(saved);
        await _saveTrashIntent(key, intent, _TrashMovePhase.completed, trace);
      }
      return saved;
    } catch (error, stackTrace) {
      if (error is DioException && CancelToken.isCancel(error)) rethrow;
      trace.record(
        'trash.move.pending',
        statusCode: error is DiscordRestException ? error.statusCode : null,
      );
      await _debugLog.log(
        'trash.move.failure',
        error: error,
        stackTrace: stackTrace,
      );
      if (error is LocalizedStateError) rethrow;
      throw pending;
    } finally {
      if (claim != null) {
        try {
          await claim.close();
        } catch (error, stackTrace) {
          await _debugLog.log(
            'trash.move.claim_pending',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    }
  }

  Future<_TrashDocument?> _findPostedTrashDocument(
    String key,
    _TrashMoveIntent intent,
    _MutationTrace trace,
  ) async {
    final seen = <String>{};
    _TrashDocument? match;
    String? before;
    while (true) {
      trace.pageReads++;
      final page = await _getMessagePage(
        intent.destinationChannel,
        before: before,
        decodeContent: false,
        requireCompletePage: true,
      );
      for (final message in page) {
        if (!seen.add(message.id)) {
          throw const FormatException(
            'Trash recovery pagination did not advance.',
          );
        }
        if (!message.authorIsBot) continue;
        final json = await _readMutationJson(message, trace);
        if (json?['entryType'] != intent.entryType ||
            json?[intent.entryType == 'file' ? 'fileId' : 'folderId'] !=
                intent.id) {
          continue;
        }
        final candidate = (
          entry: _metadataService
              .parseMap(json!)
              .toOrganessoniumFile(metadataMessageId: message.id),
          json: json,
          channelId: intent.destinationChannel,
        );
        if (match != null || !intent.matches(candidate, destination: true)) {
          return _recordTrashConflict(key, intent, trace);
        }
        match = candidate;
      }
      if (page.length < DiscordLimits.messagesPerPage) break;
      before = page.last.id;
    }
    // The page identifies a candidate. Only an exact read confirms it.
    return match == null
        ? null
        : _readExactTrashDocument(
            intent.destinationChannel,
            match.entry.namesMessageId,
            trace,
          );
  }
}
