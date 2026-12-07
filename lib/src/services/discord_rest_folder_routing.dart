part of 'discord_rest_storage_service.dart';

String _folderThreadTitle(String id, String name) {
  final prefix = 'index-$id-';
  final label = name.trim().replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
  final title = '$prefix${label.isEmpty ? id : label}';
  final limit = DiscordLimits.threadNameCharacters;
  if (title.length <= limit) return title;
  final end = title.codeUnitAt(limit - 1);
  return title.substring(0, end >= 0xd800 && end <= 0xdbff ? limit - 1 : limit);
}

extension _DiscordFolderRouting on DiscordRestStorageService {
  Future<void> _rejectFolderRoute(String reason) async {
    await _debugLog.log('index.routing.blocked', fields: {'reason': reason});
    throw LocalizedStateError(
      const AppFailure(AppFailureCode.discordFolderRouteMismatch),
    );
  }

  Future<bool> _hasFolderHeader(FolderIndexEntry mapping) async {
    final trace = _MutationTrace(_debugLog);
    final starter = await _readMutationMessage(
      mapping.threadId,
      mapping.threadId,
      trace,
    );
    final header = starter == null || !starter.authorIsBot
        ? null
        : await _readMutationJson(starter, trace);
    return header?['entryType'] == folderIndexHeaderEntryType &&
        header?['folderId'] == mapping.folderId;
  }

  /// Check the document, the current mapping in names and the thread starter.
  /// Thread titles are display labels and are never used to route writes.
  Future<void> _verifyFolderWrite(
    String folderId,
    String thread,
    Map<String, dynamic> json,
  ) async {
    if ((json['entryType'] != 'file' && json['entryType'] != 'folder') ||
        json['parentFolderId'] != folderId ||
        folderId == storageJournalFolderId ||
        folderId == favoritesSerialId ||
        thread == settings.namesChannelId.trim()) {
      await _rejectFolderRoute('document');
    }
    final mapping = (await loadFolderIndex())[folderId];
    if (mapping == null ||
        mapping.threadId != thread ||
        !await _matchesFolderMapping(
          mapping,
          _MutationTrace(_debugLog),
          matchSerial: false,
        )) {
      return _rejectFolderRoute('mapping');
    }
    if (!await _hasFolderHeader(mapping)) {
      await _rejectFolderRoute('header');
    }
  }

  Future<FolderIndexEntry> _mappedFolderForRename(String folderId) async {
    final mapping = (await loadFolderIndex())[folderId];
    if (mapping == null ||
        !await _matchesFolderMapping(
          mapping,
          _MutationTrace(_debugLog),
          matchSerial: false,
        ) ||
        !await _hasFolderHeader(mapping)) {
      await _rejectFolderRoute('rename');
    }
    return mapping!;
  }

  Future<void> _setFolderThreadTitle(FolderIndexEntry mapping, String name) =>
      _shared.withThread(mapping.threadId, () async {
        await _request<Map<String, dynamic>>(
          () => _dio.patch<Map<String, dynamic>>(
            'channels/${mapping.threadId}',
            data: {'name': _folderThreadTitle(mapping.folderId, name)},
          ),
        );
      });

  Future<String> _publishFolderEntryOnce(
    OrganessoniumFile entry,
    String parent,
    String thread,
    Map<String, dynamic> json, {
    UploadTransferRecorder? recorder,
    CancelToken? cancelToken,
    _DiscordRetryWait? onRetryWait,
  }) {
    final store = _shared.local;
    final scope = _shared.account;
    final key = 'registry_post_${_trashDocumentHash({'id': entry.id})}';
    final hash = _trashDocumentHash(json);
    // A resumed upload can rebuild its document with a new clock value. The
    // payload, identity and destination must still match the attempted POST.
    final identity = _trashDocumentHash(
      Map<String, dynamic>.of(json)
        ..remove('uploadedAt')
        ..remove('versionUploadedAt')
        ..remove('modifiedAt'),
    );
    return _shared.locked(() async {
      await _verifyFolderWrite(parent, thread, json);
      _throwIfCancelled(cancelToken);
      final pending = await store.read(scope, key);
      final String id;
      if (pending != null) {
        if (pending['thread'] != thread || pending['identity'] != identity) {
          throw _registryRevisionConflict(_MutationTrace(_debugLog));
        }
        final trace = _MutationTrace(_debugLog);
        final confirmed =
            pending['messageId'] as String? ??
            await _findFolderCreationMessage(
              thread,
              trace,
              () => _throwIfCancelled(cancelToken),
              matches: (doc) =>
                  doc['entryType'] == json['entryType'] &&
                  doc[entry.isFolder ? 'folderId' : 'fileId'] == entry.id,
            );
        if (confirmed == null) throw _registryRevisionConflict(trace);
        final saved = await _readExactTrashDocument(thread, confirmed, trace);
        if (saved == null ||
            _trashDocumentHash(saved.json) != pending['hash']) {
          throw _registryRevisionConflict(trace);
        }
        id = confirmed;
      } else {
        final payload = await _metadataService.serializeJsonForDiscord(json);
        final intent = {'thread': thread, 'hash': hash, 'identity': identity};
        await store.write(scope, key, intent);
        try {
          final message = await _createMetadataMessageUnleased(
            thread,
            payload,
            cancelToken: cancelToken,
            onRetryWait: onRetryWait,
            retryTransient: false,
          );
          id = message.id;
          if (id.isEmpty) {
            throw _registryRevisionConflict(_MutationTrace(_debugLog));
          }
          await store.write(scope, key, {...intent, 'messageId': id});
        } on DiscordRestException catch (error) {
          if (const {400, 401, 403, 429}.contains(error.statusCode)) {
            await store.remove(scope, key);
          }
          rethrow;
        }
      }
      await recorder?.metadataUploaded(id);
      await store.remove(scope, key);
      return id;
    });
  }
}
