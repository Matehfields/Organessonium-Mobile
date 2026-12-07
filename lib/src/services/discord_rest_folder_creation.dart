part of 'discord_rest_storage_service.dart';

Map<String, dynamic> _folderHeaderDocument(
  String folderId,
  String parentFolderId,
  String name,
) => {
  'entryType': folderIndexHeaderEntryType,
  'schemaVersion': folderIndexSchemaVersion,
  'folderId': folderId,
  'parentFolderId': parentFolderId.trim().isEmpty
      ? organessoniumRootFolderId
      : parentFolderId.trim(),
  'name': name.trim().isEmpty ? folderId : name.trim(),
};

const _folderCreationPrefix = 'folder_create_';

enum _FolderCreationStep { thread, serial, mapping, parent }

class _FolderCreation {
  _FolderCreation(this.key, this.draft, this.data);

  final String key;
  final OrganessoniumFile draft;
  final Map<String, dynamic> data;

  String get parentThread => data['parentThread'] as String;
  String get postTitle => data['postTitle'] as String;
  String? get legacyMessageId => data['legacyMessageId'] as String?;
  String? get attempted => data['attempted'] as String?;
  bool get publishSerial => data['publishSerial'] as bool;
  String? confirmed(_FolderCreationStep step) => data[step.name] as String?;
}

typedef _LegacyCreationIndex = ({
  FolderIndexManifest manifest,
  Map<String, dynamic> document,
});

class _FolderCreationYield implements Exception {
  const _FolderCreationYield();
}

extension _DiscordFolderCreations on DiscordRestStorageService {
  String _folderRequestPrefix(OrganessoniumFile folder) =>
      '$_folderCreationPrefix${_trashDocumentHash({'parent': folder.parentFolderId, 'name': folder.name, 'device': folder.deviceType?.name})}_';

  LocalizedStateError _folderCreationPending() => LocalizedStateError(
    const AppFailure(AppFailureCode.discordFolderCreationPending),
  );

  LocalizedStateError _folderCreationConflict() => LocalizedStateError(
    const AppFailure(AppFailureCode.discordFolderCreationConflict),
  );

  Future<_FolderCreation> _decodeFolderCreation(
    String key,
    Map<String, dynamic> data,
  ) async {
    if (data['schemaVersion'] != 1 || data['scope'] != _trashMoveScope) {
      throw _folderCreationConflict();
    }
    final json = MetadataCodec.parseObject(
      await _metadataService.codec.decode(
        data['draft'] as String,
        requireEncrypted: true,
      ),
    );
    final draft = _metadataService.parseMap(json).toOrganessoniumFile();
    if (!draft.isFolder || key != _folderCreationKey(draft)) {
      throw _folderCreationConflict();
    }
    return _FolderCreation(key, draft, data);
  }

  String _folderCreationKey(OrganessoniumFile draft) =>
      '${_folderRequestPrefix(draft)}${_trashDocumentHash({'id': draft.id})}';

  Future<OrganessoniumFile> _createFolderWithIntent(
    OrganessoniumFile folder, {
    required bool publishSerial,
  }) async {
    final draft = folder.copyWith(
      parentFolderId: folder.parentFolderId.trim().isEmpty
          ? organessoniumRootFolderId
          : folder.parentFolderId.trim(),
    );
    if (!draft.isFolder ||
        draft.id.trim().isEmpty ||
        draft.id == draft.parentFolderId) {
      throw _folderCreationConflict();
    }
    await ensureFolderIndex();
    return _shared.locked(() async {
      final trace = _MutationTrace(_debugLog)..record('folder.create.started');
      final active = await _shared.local.intents(
        _trashMoveScope,
        prefix: _folderRequestPrefix(draft),
      );
      if (active.length > 1) throw _folderCreationConflict();
      final _FolderCreation intent;
      if (active.isNotEmpty) {
        final saved = active.entries.single;
        intent = await _decodeFolderCreation(saved.key, saved.value);
      } else {
        final index = await loadFolderIndex();
        final parent = index[draft.parentFolderId];
        if (parent == null ||
            !await _matchesFolderMapping(parent, trace, matchSerial: false)) {
          throw _folderCreationConflict();
        }
        // A caller retrying the same logical ID after local completion may
        // still hold the draft. Confirm the existing entry instead of creating.
        final existing = index[draft.id];
        if (existing != null) {
          final entry = await _readPreviouslyCreatedFolder(
            draft,
            existing,
            parent,
            trace,
          );
          return entry.copyWith(path: folder.path);
        }
        final metadata = _metadataService.metadataFromFile(
          draft.copyWith(threadId: ''),
        );
        _metadataService.validate(metadata);
        intent = _FolderCreation(_folderCreationKey(draft), draft, {
          'schemaVersion': 1,
          'scope': _trashMoveScope,
          'draft': await _metadataService.codec.encode(
            jsonEncode(metadata.toJson()),
          ),
          'parentThread': parent.threadId,
          'parentMappingId':
              _legacyFolderIndexMessageId ?? parent.namesMessageId,
          if (_legacyFolderIndexMessageId != null)
            'legacyMessageId': _legacyFolderIndexMessageId,
          'postTitle': _folderThreadTitle(draft.id, draft.name),
          'publishSerial': publishSerial,
        });
        await _saveFolderCreation(intent);
      }
      final saved = await _advanceFolderCreation(intent, trace, () => false);
      return saved.copyWith(path: folder.path);
    });
  }

  Future<void> _recoverFolderCreations(bool Function() shouldYield) async {
    try {
      if (shouldYield()) return;
      final jobs = await _shared.local.intents(
        _trashMoveScope,
        prefix: _folderCreationPrefix,
      );
      for (final key in jobs.keys) {
        if (shouldYield()) return;
        try {
          await _shared.locked(() async {
            if (shouldYield()) return;
            final data = await _shared.local.read(_trashMoveScope, key);
            if (data == null) return;
            final intent = await _decodeFolderCreation(key, data);
            final trace = _MutationTrace(_debugLog)
              ..record('folder.create.recovered');
            await _advanceFolderCreation(intent, trace, shouldYield);
          });
        } on _FolderCreationYield {
          return;
        } catch (error, stackTrace) {
          await _debugLog.log(
            'folder.create.recovery_pending',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    } catch (error, stackTrace) {
      await _debugLog.log(
        'folder.create.intent_unreadable',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _saveFolderCreation(_FolderCreation job) =>
      _shared.local.write(_trashMoveScope, job.key, job.data);

  Future<String> _confirmCreationStep(
    _FolderCreation job,
    _FolderCreationStep step,
    _MutationTrace trace,
    void Function() checkActive, {
    required Future<String> Function() send,
    required Future<String?> Function() find,
    required Future<void> Function(String id) verify,
    Future<void> Function()? beforeSend,
    bool isPost = true,
  }) async {
    checkActive();
    final saved = job.confirmed(step);
    if (saved != null) {
      await verify(saved);
      return saved;
    }
    final attempted = job.attempted;
    final String? id;
    if (attempted == step.name) {
      id = job.data['receipt'] as String? ?? await find();
    } else {
      if (attempted != null) throw _folderCreationConflict();
      await beforeSend?.call();
      checkActive();
      job.data['attempted'] = step.name;
      await _saveFolderCreation(job);
      trace.record('folder.create.${step.name}.attempt');
      try {
        checkActive();
        if (isPost) trace.posts++;
        id = await send();
        if (id.isNotEmpty) {
          job.data['receipt'] = id;
          await _saveFolderCreation(job);
        }
      } on _FolderCreationYield {
        job.data.remove('attempted');
        await _saveFolderCreation(job);
        rethrow;
      } on DiscordRestException catch (error) {
        if (const {400, 401, 403, 429}.contains(error.statusCode)) {
          job.data.remove('attempted');
          await _saveFolderCreation(job);
        }
        rethrow;
      }
    }
    if (id == null || id.isEmpty) throw _folderCreationPending();
    await verify(id);
    job.data[step.name] = id;
    job.data.remove('attempted');
    job.data.remove('receipt');
    await _saveFolderCreation(job);
    trace.record('folder.create.${step.name}.confirmed');
    return id;
  }

  Future<OrganessoniumFile> _advanceFolderCreation(
    _FolderCreation job,
    _MutationTrace trace,
    bool Function() shouldYield,
  ) async {
    void checkActive() {
      if (shouldYield()) throw const _FolderCreationYield();
    }

    try {
      final folder = job.draft;
      final index = await loadFolderIndex();
      final parent = index[folder.parentFolderId];
      if (parent == null ||
          parent.threadId != job.parentThread ||
          _legacyFolderIndexMessageId != job.legacyMessageId ||
          (_legacyFolderIndexMessageId ?? parent.namesMessageId) !=
              job.data['parentMappingId'] ||
          !await _matchesFolderMapping(parent, trace, matchSerial: false)) {
        throw _folderCreationConflict();
      }
      final knownMapping = index[folder.id];
      if (knownMapping != null &&
          (knownMapping.threadId != job.confirmed(_FolderCreationStep.thread) ||
              (job.confirmed(_FolderCreationStep.mapping) == null &&
                  job.attempted != _FolderCreationStep.mapping.name))) {
        throw _folderCreationConflict();
      }
      final thread = await _confirmCreationStep(
        job,
        _FolderCreationStep.thread,
        trace,
        checkActive,
        send: () async => (await _createFolderIndexThread(
          folderId: folder.id,
          parentFolderId: folder.parentFolderId,
          title: folder.name,
          opaqueTitle: job.postTitle,
          retryTransient: false,
        )).threadId,
        find: () => _findCreatedFolderThread(job.postTitle, checkActive),
        verify: (id) => _verifyCreatedFolderThread(folder, id, trace),
      );
      var mapping = FolderIndexEntry(folderId: folder.id, threadId: thread);
      if (job.publishSerial) {
        mapping = await _confirmInitialFolderSerial(
          job,
          mapping,
          trace,
          checkActive,
        );
      }
      await _commitCreatedFolderMapping(job, mapping, trace, checkActive);
      final entry = folder.copyWith(
        threadId: thread,
        status: OrganessoniumFileStatus.available,
      );
      final json = Map<String, dynamic>.from(
        _metadataService.metadataFromFile(entry).toJson(),
      );
      final channel = parent.threadId;
      await _verifyFolderWrite(folder.parentFolderId, channel, json);
      final messageId = await _confirmCreationStep(
        job,
        _FolderCreationStep.parent,
        trace,
        checkActive,
        beforeSend: () async {
          if (!await _matchesFolderMapping(parent, trace, matchSerial: false)) {
            throw _folderCreationConflict();
          }
        },
        send: () async => (await _postFolderCreationJson(channel, json)).id,
        find: () => _findFolderCreationMessage(
          channel,
          trace,
          checkActive,
          matches: (doc) =>
              doc['entryType'] == 'folder' && doc['folderId'] == folder.id,
        ),
        verify: (id) => _verifyFolderCreationMessage(channel, id, json, trace),
      );
      if (job.postTitle != _folderThreadTitle(folder.id, folder.name)) {
        await _setFolderThreadTitle(mapping, folder.name);
      }
      await _shared.local.remove(_trashMoveScope, job.key);
      trace.record('folder.create.completed');
      return entry.copyWith(namesMessageId: messageId);
    } on DiscordRestException catch (error) {
      trace.record('folder.create.pending', statusCode: error.statusCode);
      if (error.statusCode == 401) rethrow;
      throw _folderCreationPending();
    }
  }

  Future<FolderIndexEntry> _confirmInitialFolderSerial(
    _FolderCreation job,
    FolderIndexEntry mapping,
    _MutationTrace trace,
    void Function() checkActive,
  ) async {
    final folder = job.draft;
    final stored = job.data['serialBytes'] as String?;
    final bytes = stored == null
        ? await _serialTransport.encode(
            const FolderSerialCodec().encodeFolder(
              FolderSerial(
                folderId: folder.id,
                parentFolderId: folder.parentFolderId,
                folderName: folder.name,
                generatedAt: folder.uploadedAt.toUtc(),
                aggregate: FolderSerialAggregate.empty,
                children: const [],
              ),
              schemaVersion: 3,
            ),
          )
        : base64Decode(stored);
    job.data['serialBytes'] ??= base64Encode(bytes);
    final hash = sha256.convert(bytes).toString();
    final caption = SerialMessageEnvelope.named(
      folderId: folder.id,
      folderName: folder.name,
      sha256: hash,
    );
    final channel = settings.serialChannelId.trim();
    final id = await _confirmCreationStep(
      job,
      _FolderCreationStep.serial,
      trace,
      checkActive,
      send: () async => (await _sendBinaryAttachmentMessage(
        channelId: channel,
        content: caption.encode(),
        fileName: _serialFileName(folder.id),
        bytes: bytes,
        retryTransient: false,
      )).id,
      find: () => _findFolderCreationMessage(
        channel,
        trace,
        checkActive,
        matches: (doc) =>
            doc['entryType'] == SerialMessageEnvelope.entryType &&
            doc['folderId'] == folder.id,
      ),
      verify: (id) async {
        final message = await _readMutationMessage(channel, id, trace);
        final json = message == null || !message.authorIsBot
            ? null
            : await _readMutationJson(message, trace);
        final observed = json == null
            ? null
            : SerialMessageEnvelope.tryParse(jsonEncode(json));
        if (observed?.folderId != caption.folderId ||
            observed?.sha256 != caption.sha256) {
          throw _folderCreationConflict();
        }
        final attachment = message!.attachments.singleOrNull;
        if (attachment == null ||
            attachment.fileName != _serialFileName(folder.id) ||
            attachment.size != bytes.length) {
          throw _folderCreationConflict();
        }
        trace.attachmentReads++;
        final received = await _downloadAttachmentBytes(
          attachment.url,
          fallbackUrl: attachment.proxyUrl,
        );
        if (received.length != bytes.length ||
            sha256.convert(received).toString() != hash) {
          throw _folderCreationConflict();
        }
      },
    );
    return mapping.copyWith(serialMessageId: id, serialSha256: hash);
  }

  Future<void> _commitCreatedFolderMapping(
    _FolderCreation job,
    FolderIndexEntry mapping,
    _MutationTrace trace,
    void Function() checkActive,
  ) => _queueFolderIndexWrite(() async {
    var current = await loadFolderIndex();
    final legacyId = _legacyFolderIndexMessageId;
    if (legacyId != job.legacyMessageId) throw _folderCreationConflict();
    if (legacyId != null) {
      late final MetadataSendPayload payload;
      await _confirmCreationStep(
        job,
        _FolderCreationStep.mapping,
        trace,
        checkActive,
        isPost: false,
        beforeSend: () async {
          final live = await _readLegacyCreationIndex(legacyId, trace);
          if (live.manifest[mapping.folderId] != null ||
              live.manifest[job.draft.parentFolderId]?.threadId !=
                  job.parentThread) {
            throw _folderCreationConflict();
          }
          final document = Map<String, dynamic>.of(live.document)
            ..['folders'] = [
              ...(live.document['folders'] as List),
              mapping.toJson(),
            ];
          payload = await _metadataService.serializeJsonForDiscord(document);
        },
        send: () async => (await _replaceMetadataMessage(
          channelId: settings.namesChannelId.trim(),
          messageId: legacyId,
          payload: payload,
          retryTransient: false,
        )).id,
        find: () async => legacyId,
        verify: (id) async {
          if (id != legacyId) throw _folderCreationConflict();
          current = (await _readLegacyCreationIndex(id, trace)).manifest;
          final found = current[mapping.folderId];
          if (found == null || !_sameFolderIndexMapping(found, mapping)) {
            throw _folderCreationConflict();
          }
        },
      );
      await _readFolderIndex();
      return;
    }

    final channel = settings.namesChannelId.trim();
    final json = Map<String, dynamic>.from(mapping.toMappingJson());
    final id = await _confirmCreationStep(
      job,
      _FolderCreationStep.mapping,
      trace,
      checkActive,
      send: () async => (await _postFolderCreationJson(channel, json)).id,
      find: () => _findFolderCreationMessage(
        channel,
        trace,
        checkActive,
        matches: (doc) =>
            doc['entryType'] == folderIndexEntryType &&
            doc['folderId'] == mapping.folderId,
      ),
      verify: (id) => _verifyFolderCreationMessage(channel, id, json, trace),
    );
    final confirmed = mapping.copyWith(namesMessageId: id);
    _folderIndexDocuments[mapping.folderId] = json;
    _folderIndex = (_folderIndex ?? current).upsert(confirmed);
  });

  Future<_LegacyCreationIndex> _readLegacyCreationIndex(
    String id,
    _MutationTrace trace,
  ) async {
    final message = await _readMutationMessage(
      settings.namesChannelId.trim(),
      id,
      trace,
    );
    if (message == null || !message.authorIsBot) {
      throw _folderCreationConflict();
    }
    final json = await _readMutationJson(message, trace);
    if (json == null) throw _folderCreationConflict();
    return (manifest: FolderIndexManifest.fromJson(json), document: json);
  }

  Future<DiscordMessageDto> _postFolderCreationJson(
    String channel,
    Map<String, dynamic> json,
  ) async => _createMetadataMessage(
    channel,
    await _metadataService.serializeJsonForDiscord(json),
    retryTransient: false,
  );

  Future<void> _verifyFolderCreationMessage(
    String channel,
    String id,
    Map<String, dynamic> expected,
    _MutationTrace trace,
  ) async {
    final message = await _readMutationMessage(channel, id, trace);
    final json = message == null || !message.authorIsBot
        ? null
        : await _readMutationJson(message, trace);
    if (json == null ||
        _trashDocumentHash(json) != _trashDocumentHash(expected)) {
      throw _folderCreationConflict();
    }
  }

  Future<void> _verifyCreatedFolderThread(
    OrganessoniumFile folder,
    String thread,
    _MutationTrace trace,
  ) => _verifyFolderCreationMessage(
    thread,
    thread,
    _folderHeaderDocument(folder.id, folder.parentFolderId, folder.name),
    trace,
  );

  Future<OrganessoniumFile> _readPreviouslyCreatedFolder(
    OrganessoniumFile draft,
    FolderIndexEntry existing,
    FolderIndexEntry parent,
    _MutationTrace trace,
  ) async {
    if (!await _matchesFolderMapping(existing, trace)) {
      throw _folderCreationConflict();
    }
    final id = await _findFolderCreationMessage(
      parent.threadId,
      trace,
      () {},
      matches: (doc) =>
          doc['entryType'] == 'folder' && doc['folderId'] == draft.id,
    );
    if (id == null) throw _folderCreationConflict();
    final doc = await _readExactTrashDocument(parent.threadId, id, trace);
    if (doc == null ||
        doc.entry.parentFolderId != draft.parentFolderId ||
        doc.entry.id != draft.id ||
        !doc.entry.isFolder ||
        doc.entry.name != draft.name ||
        doc.entry.uploadedAt.millisecondsSinceEpoch ~/ 1000 !=
            draft.uploadedAt.millisecondsSinceEpoch ~/ 1000 ||
        doc.entry.deviceType != draft.deviceType ||
        doc.entry.threadId != existing.threadId) {
      throw _folderCreationConflict();
    }
    await _verifyCreatedFolderThread(draft, existing.threadId, trace);
    return doc.entry;
  }

  Future<String?> _findFolderCreationMessage(
    String channel,
    _MutationTrace trace,
    void Function() checkActive, {
    required bool Function(Map<String, dynamic>) matches,
  }) async {
    String? found;
    String? before;
    final seen = <String>{};
    while (true) {
      checkActive();
      trace.pageReads++;
      final page = await _getMessagePage(
        channel,
        before: before,
        decodeContent: false,
        requireCompletePage: true,
      );
      for (final message in page) {
        if (!seen.add(message.id)) throw _folderCreationPending();
        if (!message.authorIsBot) continue;
        final doc = await _readMutationJson(message, trace);
        if (doc == null || !matches(doc)) continue;
        if (found != null) throw _folderCreationConflict();
        found = message.id;
      }
      if (page.length < DiscordLimits.messagesPerPage) return found;
      before = page.last.id;
    }
  }

  Future<String?> _findCreatedFolderThread(
    String title,
    void Function() checkActive, {
    String? forumId,
    DateTime? earliestArchive,
  }) async {
    final forum = forumId ?? settings.foldersForumId.trim();
    final guild = settings.guildId.trim().isEmpty
        ? (await _getChannel(forum)).guildId
        : settings.guildId.trim();
    if (guild.isEmpty) throw _folderCreationPending();
    final found = <String>{};
    List<Map> threads(Map<String, dynamic>? body) {
      final rows = body?['threads'];
      if (rows is! List || rows.any((row) => row is! Map)) {
        throw _folderCreationPending();
      }
      final values = rows.cast<Map>();
      for (final row in values) {
        if (row['name'] == title && row['parent_id'] == forum) {
          final id = row['id'];
          if (id is! String || id.isEmpty) throw _folderCreationPending();
          found.add(id);
        }
      }
      return values;
    }

    final active = await _request(
      () => _dio.get<Map<String, dynamic>>('guilds/$guild/threads/active'),
    );
    threads(active.data);
    String? before;
    while (true) {
      checkActive();
      final archived = await _request(
        () => _dio.get<Map<String, dynamic>>(
          'channels/$forum/threads/archived/public',
          queryParameters: {'limit': 100, 'before': ?before},
        ),
      );
      final page = threads(archived.data);
      final hasMore = archived.data?['has_more'];
      if (hasMore == false) break;
      final next = page.lastOrNull?['thread_metadata']?['archive_timestamp'];
      if (hasMore != true ||
          next is! String ||
          next.isEmpty ||
          next == before) {
        throw _folderCreationPending();
      }
      final archiveTime = earliestArchive == null
          ? null
          : DateTime.tryParse(next);
      if (archiveTime != null && archiveTime.isBefore(earliestArchive!)) break;
      before = next;
    }
    if (found.length > 1) throw _folderCreationConflict();
    return found.singleOrNull;
  }
}
