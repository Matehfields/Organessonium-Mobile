part of 'discord_rest_storage_service.dart';

class _SharedStorage {
  _SharedStorage(this.api, this.local)
    : account = sha256
          .convert(
            utf8.encode(
              '${api.settings.namesChannelId}/${api.settings.appsForumId}',
            ),
          )
          .toString();
  final DiscordRestStorageService api;
  final SharedStorageLocalStore local;
  final String account;
  String? _owner;
  String? _journal;
  SharedStorageJournal view = SharedStorageJournal();
  static final _activeClaims = <String>{};
  static final _activeReads = <String>{};
  static final _leases = <String, _ThreadWriters>{};
  late final batcher = _SharedPayloadBatcher(this);
  final _pinned = <String, (Completer<void>, Future<void>)>{};
  int _producers = 0;
  int _readRegistrations = 0;
  static final _producerZone = Object();
  static final cancellationZone = Object();
  static CancelToken? get currentCancellation =>
      Zone.current[cancellationZone] as CancelToken?;
  CancelToken? _recoveryCancellation;
  Future<void>? _recoveryTask;
  List<PersistentTransferState>? _deferredRecovery;
  final pendingCleanupFileIds = <String>{};
  final _frontiers = <String, BigInt>{};
  BigInt _logicalFrontier = BigInt.zero;
  bool _journalSnapshotRead = false;
  bool _journalRestoredFromSnapshot = false;
  DateTime? _journalSnapshotWrittenAt;
  Future<void>? _journalSnapshotWrite;
  final _recoveryPages = <String, Future<List<DiscordMessageDto>>>{};
  final _completeRecoveryVersions = <String>{};

  Future<T> withProducer<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
  }) async {
    if (identical(Zone.current[_producerZone], this)) {
      return action();
    }
    _producers++;
    _recoveryCancellation?.cancel('Upload takes priority over maintenance');
    batcher.producerStarted();
    try {
      return await runZoned(
        action,
        zoneValues: {_producerZone: this, cancellationZone: cancelToken},
      );
    } finally {
      batcher.producerFinished();
      await _producerExited(cancelToken);
    }
  }

  Future<T> keepUploadThreadsOpen<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
  }) async {
    // Count a batch for lease lifetime only. Its individual uploads still
    // register with the batcher and keep their independent cancel tokens.
    _producers++;
    _recoveryCancellation?.cancel('Upload takes priority over maintenance');
    try {
      return await action();
    } finally {
      await _producerExited(cancelToken);
    }
  }

  Future<void> _producerExited(CancelToken? cancelToken) async {
    if (--_producers != 0) return;
    final pins = _pinned.values.toList();
    _pinned.clear();
    for (final pin in pins) {
      if (!pin.$1.isCompleted) {
        pin.$1.complete();
      }
    }
    final closing = Future.wait(pins.map((pin) => pin.$2));
    if (cancelToken?.isCancelled == true) {
      unawaited(
        closing.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) => api._debugLog.log(
            'storage.archive.deferred',
            error: error,
            stackTrace: stack,
          ),
        ),
      );
    } else {
      await closing;
    }
    _resumeRecovery();
  }

  Future<void> pin(String thread) async {
    if (_producers == 0 || _pinned.containsKey(thread)) {
      return;
    }
    final end = Completer<void>(), ready = Completer<void>();
    final task = withThread(thread, () async {
      ready.complete();
      await end.future;
    });
    _pinned[thread] = (end, task);
    unawaited(
      task.catchError((Object e, StackTrace s) {
        if (!ready.isCompleted) {
          ready.completeError(e, s);
        }
      }),
    );
    await waitForRead(ready.future);
  }

  Future<T> locked<T>(Future<T> Function() action) async {
    final token = currentCancellation;
    api._throwIfCancelled(token);
    _owner ??= await waitForRead(local.ownerId);
    var entered = false;
    final operation = local.exclusive(account, () {
      entered = true;
      api._throwIfCancelled(token);
      return action();
    });
    if (token == null) return operation;
    return Future.any<T>([
      operation,
      token.whenCancel.then<T>((error) {
        if (!entered) throw error;
        // An entered write finishes or rolls back before the writer is released.
        return operation;
      }),
    ]);
  }

  Future<T> waitForRead<T>(Future<T> operation) {
    final token = currentCancellation;
    if (token == null) return operation;
    api._throwIfCancelled(token);
    return Future.any<T>([
      operation,
      token.whenCancel.then<T>((error) => throw error),
    ]);
  }

  Future<Map<String, dynamic>?> json(DiscordMessageDto message) => waitForRead(
    api._metadataService.readJsonMessage(
      content: message.content,
      attachments: api._metadataAttachments(message),
      loadAttachment: api._downloadMetadataAttachment,
    ),
  );

  Future<String?> journal({bool create = false}) async {
    if (_journal != null) {
      return _journal;
    }
    final index = await api.loadFolderIndex();
    var existing = index[storageJournalFolderId];
    if (existing != null) {
      if (!await api._hasFolderHeader(existing)) {
        await api._rejectFolderRoute('journal');
      }
      return _journal = existing.threadId;
    }
    if (!create) {
      return null;
    }
    final latest = await api.loadFolderIndex(force: true);
    existing = latest[storageJournalFolderId];
    if (existing != null) {
      if (!await api._hasFolderHeader(existing)) {
        await api._rejectFolderRoute('journal');
      }
      return _journal = existing.threadId;
    }
    final post = await api._createFolderIndexThread(
      folderId: storageJournalFolderId,
      parentFolderId: organessoniumRootFolderId,
      title: storageJournalFolderId,
    );
    if (post.threadId.isEmpty) {
      throw const FormatException('Missing storage journal thread.');
    }
    await api._mutateFolderIndex(
      (current) => current.upsert(
        FolderIndexEntry(
          folderId: storageJournalFolderId,
          threadId: post.threadId,
        ),
      ),
    );
    return _journal = post.threadId;
  }

  Future<void> refresh({bool full = false, bool allowSnapshot = true}) async {
    await _replayJournal(full: full, allowSnapshot: allowSnapshot);
  }

  Future<DiscordMessageDto?> _replayJournal({
    bool full = false,
    bool allowSnapshot = true,
    SharedStorageRecord? captureCatalog,
  }) => UploadDiagnostics.measure(UploadStage.journal, () async {
    final channel = await journal();
    if (!full && allowSnapshot) await _restoreJournalSnapshot(channel);
    final completeHistory = full || _frontiers.isEmpty;
    final namesChannel = api.settings.namesChannelId.trim();
    final observedNames = api._namesJournalRead;
    final age = observedNames == null
        ? null
        : DateTime.now().difference(observedNames.completedAt);
    final namesRead =
        !full &&
            allowSnapshot &&
            _frontiers.isEmpty &&
            age != null &&
            !age.isNegative &&
            age <= const Duration(minutes: 2)
        ? observedNames
        : null;
    final records = <SharedStorageRecord>[...?namesRead?.records];
    final nextFrontiers = <String, BigInt>{if (!full) ..._frontiers};
    if (namesRead != null) {
      nextFrontiers[namesChannel] = namesRead.frontier;
      UploadDiagnostics.event(UploadEvent.namesSnapshotReused);
    }
    DiscordMessageDto? observedCatalog;
    Future<bool> readSource(String source) async {
      String? before;
      final frontier = nextFrontiers[source] ?? BigInt.zero;
      do {
        final page = await api._getMessagePage(
          source,
          before: before,
          decodeContent: false,
        );
        UploadDiagnostics.event(UploadEvent.journalPages, count: 1);
        if (!full &&
            before == null &&
            frontier > BigInt.zero &&
            !page.any(
              (message) =>
                  (BigInt.tryParse(message.id) ?? BigInt.zero) >= frontier,
            )) {
          // A cursor beyond the live head can hide new records after history loss.
          UploadDiagnostics.event(UploadEvent.frontierReset);
          return true;
        }
        final unread = <DiscordMessageDto>[];
        for (final message in page) {
          if (captureCatalog?.channelId == source &&
              captureCatalog?.messageId == message.id) {
            observedCatalog = message;
          }
          final physical = BigInt.tryParse(message.id) ?? BigInt.zero;
          if (physical > (nextFrontiers[source] ?? BigInt.zero)) {
            nextFrontiers[source] = physical;
          }
          if (physical > BigInt.zero && physical <= frontier) {
            continue;
          }
          if (!message.authorIsBot) {
            continue;
          }
          unread.add(message);
        }
        Future<void> materialize(DiscordMessageDto message) async {
          final document = await json(message);
          if (document == null ||
              document['entryType'] is! String ||
              !(document['entryType'] as String).startsWith('storage')) {
            return;
          }
          records.add(
            SharedStorageRecord(
              document,
              messageId: message.id,
              channelId: source,
            ),
          );
        }

        final small = unread
            .where(
              (message) => message.attachments.every(
                (attachment) => attachment.size <= 256 * 1024,
              ),
            )
            .toList();
        var next = 0;
        Future<void> readSmall() async {
          while (next < small.length) {
            await materialize(small[next++]);
          }
        }

        await Future.wait([
          for (
            var i = 0;
            i <
                min(
                  small.length,
                  api.settings.previewLoadConcurrency.clamp(1, 4),
                );
            i++
          )
            readSmall(),
        ]);
        for (final message in unread.where(
          (message) => message.attachments.any(
            (attachment) => attachment.size > 256 * 1024,
          ),
        )) {
          await materialize(message);
        }
        if (page.length < 100 ||
            (BigInt.tryParse(page.last.id) ?? BigInt.zero) <= frontier) {
          break;
        }
        if (page.last.id == before) {
          throw const FormatException(
            'The journal page cursor did not advance.',
          );
        }
        before = page.last.id;
      } while (true);
      return false;
    }

    final resets = await Future.wait([namesChannel, ?channel].map(readSource));
    if (resets.contains(true)) {
      return _replayJournal(full: true, captureCatalog: captureCatalog);
    }
    if (!full && records.any((r) => r.order <= _logicalFrontier)) {
      return _replayJournal(full: true, captureCatalog: captureCatalog);
    }
    if (full) {
      view = SharedStorageJournal();
      _logicalFrontier = BigInt.zero;
      _journalRestoredFromSnapshot = false;
    }
    view.apply(records);
    pendingCleanupFileIds
      ..clear()
      ..addAll(
        view.cleanups.values
            .where((r) => !view.applied.contains(r.text('operationId')))
            .map((r) => r.text('fileId')),
      );
    _frontiers
      ..clear()
      ..addAll(nextFrontiers);
    for (final r in records) {
      if (r.order > _logicalFrontier) {
        _logicalFrontier = r.order;
      }
    }
    final pendingVersions = (await local.intents(account, prefix: 'batch_'))
        .values
        .map((intent) => intent['plan'])
        .whereType<Map>()
        .take(256)
        .expand((plan) => plan['parts'] as List)
        .map((part) => '${part['fileId']}/${part['versionId']}')
        .toSet();
    final idsByVersion = <String, Set<String>>{
      for (final version in pendingVersions) version: <String>{},
    };
    for (final plan in view.plans.values) {
      for (final part in plan.json['parts'] as List) {
        idsByVersion['${part['fileId']}/${part['versionId']}']?.add(
          plan.text('batchId'),
        );
      }
    }
    final pending = <String>{}, complete = <String>{};
    for (final entry in idsByVersion.entries) {
      if (pending.union(entry.value).length > 256) continue;
      pending.addAll(entry.value);
      if (completeHistory || _completeRecoveryVersions.contains(entry.key)) {
        complete.add(entry.key);
      }
    }
    _completeRecoveryVersions
      ..clear()
      ..addAll(complete);
    if (!full) {
      final expiredPlans = view.plans.keys
          .where((id) => !pending.contains(id))
          .take(max(0, view.plans.length - 256))
          .toList();
      for (final id in expiredPlans) {
        view.plans.remove(id);
        view.receipts.remove(id);
      }
      final expiredReceipts = view.receipts.keys
          .where((id) => !pending.contains(id))
          .take(max(0, view.receipts.length - 256))
          .toList();
      for (final id in expiredReceipts) {
        view.receipts.remove(id);
      }
    }
    if (completeHistory || records.isNotEmpty || _journalSnapshotNeedsUpgrade) {
      _saveJournalSnapshot(channel);
    }
    return observedCatalog;
  });

  static const _journalSnapshotKey = 'journal_snapshot_v1';
  bool _journalSnapshotNeedsUpgrade = false;

  String get _journalSnapshotAccount => sha256
      .convert(utf8.encode('${api.settings.botToken.trim()}/$_owner/$account'))
      .toString();

  Future<void> _restoreJournalSnapshot(String? channel) async {
    if (_journalSnapshotRead || _frontiers.isNotEmpty || channel == null) {
      return;
    }
    _journalSnapshotRead = true;
    try {
      final stored = await local.read(account, _journalSnapshotKey);
      if (stored?['envelope'] is! String) return;
      final clear = await api._metadataService.codec.decode(
        stored!['envelope'] as String,
        requireEncrypted: true,
      );
      final compressed = stored['compression'] == 'gzip';
      final snapshot = await compute(_decodeJournalSnapshot, (
        clear,
        compressed,
      ));
      if (snapshot['account'] != _journalSnapshotAccount ||
          snapshot['channel'] != channel) {
        UploadDiagnostics.event(UploadEvent.snapshotRejected);
        return;
      }
      final frontiers = (snapshot['frontiers'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, BigInt.parse(value as String)),
      );
      final logicalFrontier = BigInt.parse(
        snapshot['logicalFrontier'] as String,
      );
      final sources = {api.settings.namesChannelId.trim(), channel};
      if (frontiers.length != sources.length ||
          !frontiers.keys.toSet().containsAll(sources) ||
          frontiers.values.any((cursor) => cursor <= BigInt.zero) ||
          logicalFrontier < BigInt.zero ||
          !frontiers.values.any((cursor) => logicalFrontier <= cursor)) {
        throw const FormatException('Invalid journal snapshot cursors.');
      }
      final records = (snapshot['records'] as List)
          .cast<Map<String, dynamic>>()
          .map(
            (record) => SharedStorageRecord(
              record['json'] as Map<String, dynamic>,
              messageId: record['messageId'] as String,
              channelId: record['channelId'] as String,
            ),
          )
          .toList();
      for (final record in records) {
        final cursor = frontiers[record.channelId];
        final physical = BigInt.parse(record.messageId);
        if (cursor == null ||
            physical <= BigInt.zero ||
            physical > cursor ||
            record.order <= BigInt.zero ||
            record.order > logicalFrontier) {
          throw const FormatException(
            'A snapshot record lies outside its replay cursors.',
          );
        }
      }
      final restored = SharedStorageJournal()..apply(records);
      restored.applied.addAll((snapshot['applied'] as List).cast<String>());
      view = restored;
      _frontiers.addAll(frontiers);
      _logicalFrontier = logicalFrontier;
      _journalRestoredFromSnapshot = true;
      _journalSnapshotNeedsUpgrade = !compressed;
      if (compressed) _journalSnapshotWrittenAt = DateTime.now();
      UploadDiagnostics.event(UploadEvent.snapshotRestored);
    } catch (_) {
      // An unreadable local snapshot falls back to authenticated server history.
      UploadDiagnostics.event(UploadEvent.snapshotRejected);
    }
  }

  void _saveJournalSnapshot(String? channel) {
    final now = DateTime.now();
    final lastWrite = _journalSnapshotWrittenAt;
    if (channel == null ||
        _journalSnapshotWrite != null ||
        (lastWrite != null &&
            now.difference(lastWrite) < const Duration(seconds: 30))) {
      return;
    }
    _journalSnapshotWrittenAt = now;
    final snapshot = {
      'account': _journalSnapshotAccount,
      'channel': channel,
      'frontiers': _frontiers.map(
        (key, value) => MapEntry(key, value.toString()),
      ),
      'logicalFrontier': _logicalFrontier.toString(),
      'records': [
        for (final record in [
          ...view.catalog.values,
          ...view.references.values.where(
            (record) => record.text('state') == 'live',
          ),
          ...view.cleanups.values,
          ...view.mutations.values,
          ...view.plans.values,
          ...view.receipts.values,
        ])
          {
            'json': record.json,
            'messageId': record.messageId,
            'channelId': record.channelId,
          },
      ],
      'applied': view.applied.toList(),
    };
    _journalSnapshotWrite = () async {
      try {
        final clear = await compute(_encodeJournalSnapshot, snapshot);
        final envelope = await api._metadataService.codec.encode(clear);
        await local.write(account, _journalSnapshotKey, {
          'compression': 'gzip',
          'envelope': envelope,
        });
        _journalSnapshotNeedsUpgrade = false;
      } catch (_) {
        // The snapshot is optional. Transfers continue with the live journal.
      } finally {
        _journalSnapshotWrite = null;
      }
    }();
  }

  Future<SharedStorageRecord> write(
    Map<String, dynamic> fields, {
    SharedStorageRecord? replace,
  }) async {
    final channel = (await journal(create: true))!;
    if (identical(Zone.current[_producerZone], this)) {
      // Keep the journal writable until the producer finishes its durable
      // plan, payload receipt and publication. The last producer archives it.
      await pin(channel);
    }
    final data = <String, dynamic>{'schemaVersion': 1, ...fields};
    // Validate before the remote mutation. Temporary ID is validation-only.
    SharedStorageRecord(data, messageId: '1', channelId: channel);
    return withThread(channel, () async {
      final payload = await api._metadataService.serializeJsonForDiscord(data);
      final message = replace != null && replace.channelId == channel
          ? await api._replaceMetadataMessage(
              channelId: channel,
              messageId: replace.messageId,
              payload: payload,
            )
          : await api._createMetadataMessage(channel, payload);
      return SharedStorageRecord(
        data,
        messageId: message.id,
        channelId: channel,
      );
    });
  }

  Future<T> withThread<T>(String thread, Future<T> Function() action) async {
    final key = '$account/$thread';
    var lease = _leases[key];
    if (lease?.closing != null) {
      await lease!.closing;
      return withThread(thread, action);
    }
    if (lease == null) {
      lease = _ThreadWriters();
      _leases[key] = lease;
      lease.ready = () async {
        final response = await api._request<Map<String, dynamic>>(
          () => api._dio.get('channels/$thread'),
        );
        final metadata = response.data?['thread_metadata'];
        lease!.isThread =
            metadata is Map || [10, 11, 12].contains(response.data?['type']);
        if (metadata is Map && metadata['locked'] == true) {
          throw StateError('The Discord thread is locked.');
        }
        if (metadata is Map && metadata['archived'] == true) {
          await api._request(
            () => api._dio.patch('channels/$thread', data: {'archived': false}),
          );
        }
      }();
    }
    lease.count++;
    try {
      await lease.ready;
      return await action();
    } finally {
      if (--lease.count == 0 && identical(_leases[key], lease)) {
        final closingLease = lease;
        lease.closing = () async {
          try {
            api._throwIfCancelled(currentCancellation);
            await closingLease.ready;
            if (closingLease.count == 0 && closingLease.isThread) {
              await api._request(
                () => api._dio.patch(
                  'channels/$thread',
                  data: {'archived': true},
                  cancelToken: currentCancellation,
                ),
                cancelToken: currentCancellation,
              );
            }
          } catch (_) {
            /* Archiving is best effort, never a failed upload. */
          }
          _leases.remove(key);
        }();
        await lease.closing;
      }
    }
  }

  // This observation is valid only inside the batch's writer transaction.
  // Owned rows cannot be patched concurrently by another engine on this device.
  Future<SharedStorageRecord> refreshBatchCatalog(String thread) async {
    final known = view.catalog.values
        .where((row) => row.json['threadId'] == thread)
        .singleOrNull;
    final observed = await _replayJournal(captureCatalog: known);
    final current = view.catalog.values
        .where((row) => row.json['threadId'] == thread)
        .single;
    if (observed == null ||
        current.channelId != known?.channelId ||
        current.messageId != observed.id) {
      UploadDiagnostics.event(UploadEvent.catalogById);
      return freshCatalog(current);
    }
    UploadDiagnostics.event(UploadEvent.catalogFromPage);
    return _applyFreshCatalog(current, observed);
  }

  Future<SharedStorageRecord> freshCatalog(SharedStorageRecord row) async =>
      _applyFreshCatalog(
        row,
        await api._getMessage(row.channelId, row.messageId),
      );

  Future<SharedStorageRecord> _applyFreshCatalog(
    SharedStorageRecord row,
    DiscordMessageDto message,
  ) async {
    if (message.id != row.messageId || !message.authorIsBot) {
      throw const FormatException('Unexpected catalog message identity.');
    }
    final current = SharedStorageRecord(
      (await json(message)) ??
          (throw const FormatException('Missing catalog document.')),
      messageId: row.messageId,
      channelId: row.channelId,
    );
    if (current.type != 'storageThread' ||
        current.json['storageId'] != row.json['storageId'] ||
        current.json['threadId'] != row.json['threadId'] ||
        current.json['ownerId'] != _owner) {
      throw StateError('The pool belongs to another installation.');
    }
    if ((current.json['revision'] as int) < (row.json['revision'] as int)) {
      throw const FormatException('The catalog revision moved backward.');
    }
    view.catalog[current.text('storageId')] = current;
    return current;
  }

  Future<void> checkWritableThread(String thread) async {
    final result = await api._request<Map<String, dynamic>>(
      () => api._dio.get('channels/$thread'),
    );
    final metadata = result.data?['thread_metadata'];
    if (metadata is Map && metadata['locked'] == true) {
      throw StateError('The Discord thread is locked.');
    }
    if (metadata is Map && metadata['archived'] == true) {
      await api._request(
        () => api._dio.patch('channels/$thread', data: {'archived': false}),
      );
    }
  }

  Future<SharedStorageRecord> saveCatalog(SharedStorageRecord row) async {
    final next = await write({
      ...row.json,
      'revision': (row.json['revision'] as int) + 1,
    }, replace: row);
    view.catalog[next.text('storageId')] = next;
    return next;
  }

  Future<SharedStorageRecord> reserve(
    String fileId,
    String versionId, {
    required String transferId,
    required String tempPath,
    StorageLayout? storage,
    String? threadId,
    required Future<void> Function() validateRecovery,
  }) => locked(() async {
    // A compact snapshot cannot prove that it contains every historical plan
    // and receipt for an interrupted upload.
    final resuming = storage?.isShared == true;
    await refresh(
      full: resuming && _journalRestoredFromSnapshot,
      allowSnapshot: !resuming,
    );
    await recoverCreations();
    if (view.fenced(fileId)) {
      throw StateError('This file has a pending deletion.');
    }
    if (storage?.isShared == true) {
      var row = view.catalog[storage!.storageId];
      if (row == null || row.json['threadId'] != threadId) {
        throw StateError('The reserved pool is missing.');
      }
      row = await freshCatalog(row);
      final members = row.json['members'] as List;
      var member = members
          .cast<Map>()
          .where((m) => m['fileId'] == fileId)
          .firstOrNull;
      if (member == null ||
          !(member['pendingVersions'] as List).contains(versionId)) {
        if (member == null &&
            (members.length >= 256 || row.json['state'] != 'open')) {
          throw StateError('The reserved pool cannot restore this member.');
        }
        if (view.cleanups.values.any(
          (cleanup) =>
              !view.applied.contains(cleanup.text('operationId')) &&
              (cleanup.json['payloads'] as List).any(
                (payload) =>
                    payload['fileId'] == fileId &&
                    payload['versionId'] == versionId,
              ),
        )) {
          throw StateError('The upload has a pending remote cleanup.');
        }
        await validateRecovery();
        if (member == null) {
          member = <String, dynamic>{
            'fileId': fileId,
            'pendingVersions': <String>[],
          };
          members.add(member);
        }
        (member['pendingVersions'] as List).add(versionId);
        row = await saveCatalog(row);
      }
      await allocation(row, fileId, versionId, transferId, tempPath);
      return row;
    }
    var candidates = view.catalog.values
        .where((r) => r.json['ownerId'] == _owner && r.json['state'] == 'open')
        .toList();
    candidates.sort(
      (a, b) =>
          ((b.json['members'] as List).any((m) => m['fileId'] == fileId)
                  ? 1
                  : 0)
              .compareTo(
                (a.json['members'] as List).any((m) => m['fileId'] == fileId)
                    ? 1
                    : 0,
              ),
    );
    SharedStorageRecord? selected;
    for (final candidate in candidates) {
      final fresh = await freshCatalog(candidate);
      if (fresh.json['state'] != 'open') {
        continue;
      }
      final members = fresh.json['members'] as List;
      if (members.length < 256 || members.any((m) => m['fileId'] == fileId)) {
        selected = fresh;
        break;
      }
    }
    selected ??= await createPool();
    final members = selected.json['members'] as List;
    var member = members
        .cast<Map>()
        .where((m) => m['fileId'] == fileId)
        .firstOrNull;
    if (member == null) {
      member = <String, dynamic>{
        'fileId': fileId,
        'pendingVersions': <String>[],
      };
      members.add(member);
    }
    final pending = member['pendingVersions'] as List;
    if (!pending.contains(versionId)) {
      pending.add(versionId);
    }
    final reserved = await saveCatalog(selected);
    await allocation(reserved, fileId, versionId, transferId, tempPath);
    return reserved;
  });

  String allocationKey(String version) =>
      'allocation_${sha256.convert(utf8.encode(version))}';

  Future<SharedStorageRecord> reserveSmallFiles(
    List<_SmallUploadReservation> files,
  ) => locked(() async {
    final newMembers = [
      for (final file in files)
        {
          'fileId': file.fileId,
          'pendingVersions': [file.versionId],
        },
    ];
    SharedStorageRecord? reserved;
    // The wave has new file IDs. Read the exact owned catalog before reusing
    // its capacity. A new pool can reserve all members in its initial record.
    final candidates = view.catalog.values
        .where(
          (row) => row.text('ownerId') == _owner && row.text('state') == 'open',
        )
        .toList();
    for (final candidate in candidates) {
      final current = await freshCatalog(candidate);
      final members = current.json['members'] as List;
      if (current.text('state') != 'open' ||
          members.length + files.length >
              DiscordLimits.maxFilesPerSharedThread) {
        continue;
      }
      members.addAll(newMembers);
      reserved = await saveCatalog(current);
      break;
    }
    final pool = reserved ?? await createPool(members: newMembers);
    for (final file in files) {
      await allocation(
        pool,
        file.fileId,
        file.versionId,
        file.transferId,
        file.tempPath,
      );
    }
    return pool;
  });
  Future<void> allocation(
    SharedStorageRecord row,
    String fileId,
    String version,
    String transferId,
    String tempPath,
  ) => local.write(account, allocationKey(version), {
    'fileId': fileId,
    'versionId': version,
    'transferId': transferId,
    'threadId': row.text('threadId'),
    'storage': StorageLayout.shared(row.text('storageId')).toJson(),
    'tempPath': tempPath,
    'active': true,
    'processId': pid,
  });

  Future<SharedStorageRecord> createPool({
    List<dynamic> members = const [],
  }) async {
    final id = newStorageId();
    final row = <String, dynamic>{
      'schemaVersion': 1,
      'entryType': 'storageThread',
      'layoutVersion': 2,
      'storageId': id,
      'ownerId': _owner,
      'threadId': '',
      'controlMessageId': '',
      'state': 'open',
      'revision': 0,
      'members': [...members],
    };
    await local.write(account, 'creation_$id', row);
    final control = await api._encodeRemoteContent(
      jsonEncode({
        'schemaVersion': 1,
        'entryType': 'storageControl',
        'layoutVersion': 2,
        'storageId': id,
        'ownerId': _owner,
      }),
    );
    final response = await api._request<Map<String, dynamic>>(
      () => api._dio.post(
        'channels/${api.settings.appsForumId}/threads',
        data: {
          'name': 'storage-$id',
          'message': {
            'content': control,
            'allowed_mentions': {'parse': <String>[]},
          },
        },
      ),
      retryTransient: false,
    );
    final data = response.data ?? {};
    row['threadId'] = data['id'];
    row['controlMessageId'] = (data['message'] as Map?)?['id'];
    await local.write(account, 'creation_$id', row);
    final saved = await write(row);
    view.catalog[id] = saved;
    await local.remove(account, 'creation_$id');
    return saved;
  }

  Future<void> recoverCreations() async {
    for (final intent in (await local.intents(
      account,
    )).entries.where((e) => e.key.startsWith('creation_'))) {
      final row = intent.value;
      if (row['ownerId'] != _owner) {
        throw StateError('A pool creation belongs to another installation.');
      }
      if (view.catalog.containsKey(row['storageId'])) {
        await local.remove(account, intent.key);
        continue;
      }
      if ((row['threadId'] ?? '').isEmpty) {
        final found = <Map<String, dynamic>>[];
        final active = await waitForRead(
          api._request<Map<String, dynamic>>(
            () => api._dio.get('guilds/${api.settings.guildId}/threads/active'),
          ),
        );
        for (final thread in (active.data?['threads'] as List? ?? const [])) {
          if (thread['parent_id'] == api.settings.appsForumId &&
              thread['name'] == 'storage-${row['storageId']}') {
            found.add(Map<String, dynamic>.from(thread));
          }
        }
        String? before;
        while (true) {
          final archived = await waitForRead(
            api._request<Map<String, dynamic>>(
              () => api._dio.get(
                'channels/${api.settings.appsForumId}/threads/archived/public',
                queryParameters: {'limit': 100, 'before': ?before},
              ),
            ),
          );
          final threads = archived.data?['threads'] as List? ?? const [];
          for (final t in threads) {
            if (t['name'] == 'storage-${row['storageId']}') {
              found.add(Map<String, dynamic>.from(t));
            }
          }
          if (archived.data?['has_more'] != true || threads.isEmpty) {
            break;
          }
          before = threads.last['thread_metadata']?['archive_timestamp'];
          if (before == null) {
            throw const FormatException(
              'Archived thread pagination is incomplete.',
            );
          }
        }
        if (found.length != 1) {
          throw StateError(
            'Pool creation result is uncertain; no duplicate thread was created.',
          );
        }
        final id = found.single['id'] as String;
        final control = await json(await api._getMessage(id, id));
        if (control?['entryType'] != 'storageControl' ||
            control?['layoutVersion'] != 2 ||
            control?['storageId'] != row['storageId'] ||
            control?['ownerId'] != _owner) {
          throw const FormatException(
            'Pool control identity could not be authenticated.',
          );
        }
        row['threadId'] = id;
        row['controlMessageId'] = id;
      }
      final control = await json(
        await api._getMessage(row['threadId'], row['controlMessageId']),
      );
      if (control?['storageId'] != row['storageId'] ||
          control?['ownerId'] != _owner) {
        throw const FormatException('Invalid pool control.');
      }
      final saved = await write(row);
      view.catalog[saved.text('storageId')] = saved;
      await local.remove(account, intent.key);
    }
  }

  List<Map<String, dynamic>> payloads(
    OrganessoniumFile file, {
    bool history = true,
  }) => [
    for (final v in [file, if (history) ...file.previousVersions])
      if (v.isFile && v.threadId.isNotEmpty)
        {
          'fileId': v.id,
          'versionId': v.versionId,
          'threadId': v.threadId,
          'storage': v.storage?.toJson(),
          'attachments': [
            for (final r in v.chunkRefs ?? const <ChunkReference>[])
              {'messageId': r.messageId, 'attachmentId': r.attachmentId},
            if (v.thumbnailRef != null) v.thumbnailRef!.toJson(),
            for (final r in v.videoPreviewChunkRefs ?? const <ChunkReference>[])
              {'messageId': r.messageId, 'attachmentId': r.attachmentId},
          ],
        },
  ];

  bool hasShared(OrganessoniumFile file) =>
      [file, ...file.previousVersions].any((v) => v.storage?.isShared == true);

  Future<void> reference(
    String scope,
    String fileId,
    List<Map<String, dynamic>> payloads, {
    String metadataThread = '',
    String metadataMessage = '',
    bool released = false,
  }) async {
    _owner ??= await local.ownerId;
    final fields = <String, dynamic>{
      'entryType': 'storageReference',
      'scope': scope,
      'fileId': fileId,
      'ownerId': _owner,
      'state': released ? 'released' : 'live',
      'metadataThreadId': metadataThread,
      'metadataMessageId': metadataMessage,
      'payloads': released ? <dynamic>[] : payloads,
    };
    final previous = view.references[scope];
    if (previous != null &&
        fields.entries.every(
          (field) =>
              _trashDocumentHash({'value': previous.json[field.key]}) ==
              _trashDocumentHash({'value': field.value}),
        )) {
      return;
    }
    view.apply([await write(fields)]);
  }

  Future<void> publishFile(
    OrganessoniumFile file, {
    PersistentTransferState? confirmedUpload,
    bool releaseUploadReference = true,
  }) async {
    if (!hasShared(file)) {
      return;
    }
    await locked(() async {
      final index = await api.ensureFolderIndex();
      await reference(
        'file:${file.id}',
        file.id,
        payloads(file),
        metadataThread: api._folderThreadId(index, file.parentFolderId),
        metadataMessage: file.namesMessageId,
      );
      final row = view.catalog[file.storage?.storageId];
      if (confirmedUpload != null &&
          row != null &&
          confirmedUpload.fileId == file.id &&
          confirmedUpload.versionId == file.versionId &&
          confirmedUpload.threadId == file.threadId &&
          confirmedUpload.storage == file.storage &&
          row.text('threadId') == file.threadId &&
          row.text('ownerId') == _owner) {
        await _clearPublishedMembership(row, file);
        if (releaseUploadReference) {
          await reference(
            'upload:${confirmedUpload.transferId}',
            file.id,
            const [],
            released: true,
          );
        }
        await local.remove(account, allocationKey(file.versionId));
        return;
      }
      await refresh();
      for (final r in view.references.values.toList()) {
        if (r.json['ownerId'] == _owner &&
            r.json['state'] == 'live' &&
            r.text('scope').startsWith('upload:') &&
            r.json['fileId'] == file.id &&
            (r.json['payloads'] as List).any(
              (p) => p['versionId'] == file.versionId,
            )) {
          await reference(r.text('scope'), file.id, const [], released: true);
        }
      }
      for (final row
          in view.catalog.values
              .where(
                (r) =>
                    r.json['ownerId'] == _owner &&
                    (r.text('storageId') == file.storage?.storageId ||
                        (r.json['members'] as List).any(
                          (member) =>
                              member['fileId'] == file.id &&
                              (member['pendingVersions'] as List).contains(
                                file.versionId,
                              ),
                        )),
              )
              .toList()) {
        await _clearPublishedMembership(row, file);
      }
      await local.remove(account, allocationKey(file.versionId));
    });
  }

  Future<void> _clearPublishedMembership(
    SharedStorageRecord row,
    OrganessoniumFile file,
  ) async {
    final fresh = await freshCatalog(row);
    var changed = false;
    for (final member in fresh.json['members'] as List) {
      if (member['fileId'] == file.id) {
        changed =
            (member['pendingVersions'] as List).remove(file.versionId) ||
            changed;
      }
    }
    if (changed) await saveCatalog(fresh);
  }

  Future<void> recover(List<PersistentTransferState> transfers) {
    if (_producers > 0 || _readRegistrations > 0) {
      _deferredRecovery = List.of(transfers);
      return Future<void>.value();
    }
    if (_recoveryTask case final running?) return running;
    final token = CancelToken();
    _recoveryCancellation = token;
    late final Future<void> task;
    task =
        runZoned<Future<void>>(() async {
          try {
            await DiscordRateLimiter.withPriority(
              DiscordRequestPriority.maintenance,
              () => _recover(transfers),
            );
          } on DioException catch (error) {
            if (!CancelToken.isCancel(error)) rethrow;
            _deferredRecovery = List.of(transfers);
          }
        }, zoneValues: {cancellationZone: token}).whenComplete(() {
          if (identical(_recoveryTask, task)) {
            _recoveryTask = null;
            _recoveryCancellation = null;
            _resumeRecovery();
          }
        });
    return _recoveryTask = task;
  }

  void _resumeRecovery() {
    final transfers = _deferredRecovery;
    if (transfers == null ||
        _producers != 0 ||
        _readRegistrations != 0 ||
        _recoveryTask != null) {
      return;
    }
    _deferredRecovery = null;
    unawaited(
      Future<void>(() => recover(transfers)).catchError(
        (Object error, StackTrace stack) => api._debugLog.log(
          'storage.recovery.deferred',
          error: error,
          stackTrace: stack,
        ),
      ),
    );
  }

  Future<void> _recover(List<PersistentTransferState> transfers) async {
    await _recoverCheckpoints(transfers);
    await reconcileAllocations(transfers);
    // Each cleanup retains its fresh-state checks and writer transaction.
    // Release the writer between items so interactive reads/uploads can run.
    for (final cleanup in view.cleanups.values.toList()) {
      if (!view.applied.contains(cleanup.text('operationId'))) {
        await completeCleanup(cleanup);
      }
    }
  }

  Future<void> _recoverCheckpoints(
    List<PersistentTransferState> transfers,
  ) => locked(() async {
    await refresh();
    await recoverCreations();
    final intents = await local.intents(account);
    for (final claim in view.mutations.entries.toList()) {
      if (claim.value.json['ownerId'] != _owner ||
          _activeClaims.contains('$account/${claim.key}')) {
        continue;
      }
      if (intents['claim_${claim.key}']?['processId'] == pid) {
        continue;
      }
      await completeClaim(claim.key, claim.value.text('fileId'));
    }
    final recoverable = {
      for (final t in transfers.where((t) => !t.isTerminal))
        '${t.transferType == PersistentTransferType.download ? 'download' : 'upload'}:${t.transferId}',
    };
    final pendingReleases = <String, String>{
      for (final entry in intents.entries)
        if (entry.key.startsWith('read_') &&
            entry.value['releasePending'] == true &&
            entry.value['scope'] is String)
          entry.value['scope'] as String: entry.key,
    };
    for (final r in view.references.values.toList()) {
      final scope = r.text('scope');
      final state = r.json['state'];
      final pendingKey = pendingReleases[scope];
      if (r.json['ownerId'] != _owner ||
          (state != 'live' && (state != 'released' || pendingKey == null)) ||
          (!scope.startsWith('preview:') &&
              !scope.startsWith('upload:') &&
              !scope.startsWith('download:')) ||
          recoverable.contains(scope) ||
          _activeReads.contains('$account/$scope')) {
        continue;
      }
      final markerKey =
          pendingKey ?? 'read_${sha256.convert(utf8.encode(scope))}';
      final marker = intents[markerKey];
      if (marker?['processId'] == pid && marker?['active'] == true) {
        continue;
      }
      if (state == 'live') {
        await reference(scope, r.text('fileId'), const [], released: true);
      }
      if (pendingKey != null) {
        await local.remove(account, markerKey);
      }
    }
    for (final t in transfers.where(
      (t) =>
          t.status == PersistentTransferStatus.cancelled &&
          t.storage?.isShared == true,
    )) {
      if (t.transferType == PersistentTransferType.download &&
          view.references['download:${t.transferId}']?.json['state'] !=
              'live') {
        continue;
      }
      await cancelTransfer(t);
    }
    for (final pending in (await local.intents(
      account,
    )).entries.where((e) => e.key.startsWith('cleanup_'))) {
      final existing = view.cleanups[pending.value['operationId']];
      if (existing == null) {
        await write(pending.value);
      }
    }
    await refresh();
  });

  Future<void> cancelTransfer(
    PersistentTransferState state,
  ) => locked(() async {
    if (state.transferType == PersistentTransferType.download) {
      final scope = 'download:${state.transferId}';
      await reference(scope, state.fileId, const [], released: true);
      _activeReads.remove('$account/$scope');
      await local.remove(account, 'read_${sha256.convert(utf8.encode(scope))}');
      return;
    }
    if (state.storage?.isShared != true || state.threadId.isEmpty) {
      return;
    }
    await refresh();
    final scope = 'upload:${state.transferId}';
    final existing = view.cleanups.values
        .where((r) => r.json['scope'] == scope)
        .firstOrNull;
    if (existing != null &&
        view.applied.contains(existing.text('operationId'))) {
      await _removeCancelledUploadTemps(state);
      return;
    }
    final row = view.catalog[state.storage!.storageId];
    if (row == null || row.json['ownerId'] != _owner) {
      return;
    }
    final fresh = await freshCatalog(row);
    if (fresh.text('threadId') != state.threadId) {
      throw StateError('The cancelled upload no longer matches its pool.');
    }
    final version = state.versionId;
    final request = <String, dynamic>{
      'entryType': 'storageCleanup',
      'operationId': newStorageId(),
      'fileId': state.fileId,
      'scope': scope,
      'metadataThreadId': '',
      'metadataMessageId': '',
      'payloads': [
        {
          'fileId': state.fileId,
          'versionId': version,
          'threadId': state.threadId,
          'storage': state.storage!.toJson(),
          'attachments': [
            for (final c in state.uploadedChunks)
              {'messageId': c.messageId, 'attachmentId': c.attachmentId},
            if (state.thumbnailRef != null) state.thumbnailRef!.toJson(),
            for (final c
                in state.videoPreview480pChunkRefs ?? const <ChunkReference>[])
              {'messageId': c.messageId, 'attachmentId': c.attachmentId},
          ],
        },
      ],
    };
    final saved = existing ?? await write(request);
    await reference(
      'upload:${state.transferId}',
      state.fileId,
      const [],
      released: true,
    );
    var membershipChanged = false;
    for (final m in fresh.json['members'] as List) {
      if (m['fileId'] == state.fileId) {
        membershipChanged =
            (m['pendingVersions'] as List).remove(version) || membershipChanged;
      }
    }
    if (membershipChanged) await saveCatalog(fresh);
    if (await completeCleanup(saved)) await _removeCancelledUploadTemps(state);
  });

  Future<void> _removeCancelledUploadTemps(
    PersistentTransferState state,
  ) async {
    if (state.tempPath.isEmpty) return;
    final root = p.normalize(p.absolute((await getTemporaryDirectory()).path));
    final target = p.normalize(p.absolute(state.tempPath));
    if (!p.isWithin(root, target) ||
        !p.basename(target).startsWith('organessonium_shared_')) {
      return;
    }
    final directory = Directory(target);
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<_StorageClaim?> claim(OrganessoniumFile file) async {
    if (!hasShared(file)) {
      return null;
    }
    final op = newStorageId();
    _activeClaims.add('$account/$op');
    try {
      return await locked(() async {
        await local.write(account, 'claim_$op', {
          'fileId': file.id,
          'processId': pid,
        });
        await write({
          'entryType': 'storageMutation',
          'operationId': op,
          'fileId': file.id,
          'ownerId': _owner,
          'state': 'pending',
        });
        await refresh();
        final mine = view.mutations[op];
        if (mine == null ||
            view.fenced(file.id) ||
            view.mutations.values.any(
              (r) => r.json['fileId'] == file.id && r.order < mine.order,
            )) {
          throw StateError(
            'Another operation is modifying or deleting this file.',
          );
        }
        return _StorageClaim(this, op, file.id);
      });
    } catch (_) {
      await completeClaim(op, file.id);
      rethrow;
    }
  }

  Future<void> completeClaim(String op, String fileId) async {
    await write({
      'entryType': 'storageMutation',
      'operationId': op,
      'fileId': fileId,
      'ownerId': _owner,
      'state': 'completed',
    });
    _activeClaims.remove('$account/$op');
    await local.remove(account, 'claim_$op');
  }

  bool _readBlockedByCleanup(OrganessoniumFile file) =>
      view.fenced(file.id) ||
      view.cleanups.values.any(
        (record) =>
            !view.applied.contains(record.text('operationId')) &&
            (record.json['payloads'] as List).any(
              (payload) =>
                  payload['fileId'] == file.id &&
                  payload['versionId'] == file.versionId,
            ),
      );

  Future<bool> _confirmLiveRead(OrganessoniumFile file) async {
    if (file.isHistoricalVersion ||
        file.trash != null ||
        !file.hasPayloadChunks ||
        file.namesMessageId.trim().isEmpty) {
      return false;
    }
    final mapping = (await api.loadFolderIndex())[file.parentFolderId];
    if (mapping == null || mapping.threadId.isEmpty) return false;
    final document = await api._readExactTrashDocument(
      mapping.threadId,
      file.namesMessageId,
      _MutationTrace(api._debugLog),
    );
    final entry = document?.entry;
    return entry != null &&
        entry.isFile &&
        entry.trash == null &&
        entry.parentFolderId == file.parentFolderId &&
        entry.versionId == file.versionId &&
        entry.contentIdentity == file.contentIdentity &&
        entry.videoPreviewMessageId == file.videoPreviewMessageId &&
        entry.videoPreviewSizeBytes == file.videoPreviewSizeBytes;
  }

  Future<_StorageRead?> beginRead(
    OrganessoniumFile file,
    String scope, {
    bool resuming = false,
  }) async {
    if (!hasShared(file) && file.storage == null) {
      if (api.settings.namesChannelId.isEmpty ||
          api.settings.foldersForumId.isEmpty) {
        return null;
      }
      try {
        if (await journal() == null) {
          return null;
        }
      } on _FolderIndexNotFoundException {
        return null;
      }
    }
    _activeReads.add('$account/$scope');
    _readRegistrations++;
    _recoveryCancellation?.cancel('Download takes priority over maintenance');
    final read = _StorageRead(this, scope, file.id);
    var published = false;
    try {
      return await locked(() async {
        await local.write(
          account,
          'read_${sha256.convert(utf8.encode(scope))}',
          {'processId': pid, 'active': true},
        );
        // A new scope has no previous authorization to recover. Publish its
        // protection before checking the current journal for deletion fences.
        if (resuming) await refresh();
        final continuing = resuming ? view.references[scope] : null;
        final allowed =
            continuing?.json['state'] == 'live' &&
            continuing?.json['ownerId'] == _owner &&
            jsonEncode(continuing?.json['payloads']) ==
                jsonEncode(payloads(file, history: false));
        await reference(scope, file.id, payloads(file, history: false));
        published = true;
        // The read reference is visible before checking the live registry.
        // Cleanup also checks the registry and protects published readers.
        if (!resuming &&
            !_readBlockedByCleanup(file) &&
            await _confirmLiveRead(file)) {
          return read;
        }
        await refresh();
        if (!allowed && _readBlockedByCleanup(file)) {
          await read.close();
          published = false;
          throw StateError('This content is being deleted.');
        }
        return read;
      });
    } catch (_) {
      if (published && !resuming) {
        await read.close();
      } else {
        _activeReads.remove('$account/$scope');
      }
      rethrow;
    } finally {
      _readRegistrations--;
      _resumeRecovery();
    }
  }
}

String _encodeJournalSnapshot(Map<String, dynamic> snapshot) => jsonEncode({
  'gzip': base64Encode(gzip.encode(utf8.encode(jsonEncode(snapshot)))),
});

Map<String, dynamic> _decodeJournalSnapshot((String, bool) input) =>
    jsonDecode(
          input.$2
              ? utf8.decode(
                  gzip.decode(
                    base64Decode(
                      (jsonDecode(input.$1) as Map)['gzip'] as String,
                    ),
                  ),
                )
              : input.$1,
        )
        as Map<String, dynamic>;

class _ThreadWriters {
  int count = 0;
  bool isThread = false;
  late Future<void> ready;
  Future<void>? closing;
}

class _StorageClaim {
  _StorageClaim(this.manager, this.operation, this.fileId);
  final _SharedStorage manager;
  final String operation, fileId;
  Future<void> close() => manager.completeClaim(operation, fileId);
}

class _StorageRead {
  _StorageRead(this.manager, this.scope, this.fileId);
  final _SharedStorage manager;
  final String scope, fileId;
  Future<void>? _closing;
  String get _markerKey => 'read_${sha256.convert(utf8.encode(scope))}';

  Future<void> recoverable() async {
    try {
      await manager.local.write(manager.account, _markerKey, {
        'processId': pid,
        'active': false,
      });
    } catch (error, stackTrace) {
      await manager.api._debugLog.log(
        'storage.read.resume_marker_error',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _SharedStorage._activeReads.remove('${manager.account}/$scope');
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      await manager.reference(scope, fileId, const [], released: true);
      await manager.local.remove(manager.account, _markerKey);
    } catch (error, stackTrace) {
      // A release error must preserve both the completed download and the
      // remote protection until the journal confirms the release.
      await manager.api._debugLog.log(
        'storage.read.release_pending',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await manager.local.write(manager.account, _markerKey, {
          'processId': pid,
          'active': false,
          'releasePending': true,
          'scope': scope,
        });
      } catch (markerError, markerStack) {
        await manager.api._debugLog.log(
          'storage.read.release_marker_error',
          error: markerError,
          stackTrace: markerStack,
        );
      }
    } finally {
      _SharedStorage._activeReads.remove('${manager.account}/$scope');
    }
  }
}

extension _SharedCleanup on _SharedStorage {
  Future<void> reconcileAllocations(
    List<PersistentTransferState> transfers,
  ) async {
    final active = {
      for (final state in transfers.where((s) => !s.isTerminal))
        '${state.fileId}/${state.versionId}',
    };
    final orphaned = <(SharedStorageRecord, Map<String, dynamic>)>[];
    for (final row in view.catalog.values.where(
      (r) => r.json['ownerId'] == _owner,
    )) {
      for (final member in row.json['members'] as List) {
        for (final version in List.of(member['pendingVersions'] as List)) {
          if (active.contains('${member['fileId']}/$version')) {
            continue;
          }
          final marker = await local.read(account, allocationKey(version));
          if (marker?['active'] == true && marker?['processId'] == pid) {
            continue;
          }
          orphaned.add((
            row,
            {'fileId': member['fileId'], 'versionId': version, ...?marker},
          ));
        }
      }
    }
    if (orphaned.isEmpty) {
      return;
    }
    final live = await remotePayloads(
      threads: orphaned.map((o) => o.$1.text('threadId')).toSet(),
    );
    for (final orphan in orphaned) {
      final row = orphan.$1, marker = orphan.$2;
      final fileId = marker['fileId'] as String,
          version = marker['versionId'] as String;
      await locked(() async {
        // A foreground resume may have reclaimed this allocation during the
        // read-only reference scan. Never cancel that newly active upload.
        final current = await local.read(account, allocationKey(version));
        if (current?['active'] == true && current?['processId'] == pid) {
          return;
        }
        final fresh = await freshCatalog(row);
        final member = (fresh.json['members'] as List)
            .cast<Map>()
            .where((member) => member['fileId'] == fileId)
            .firstOrNull;
        if (member == null ||
            !(member['pendingVersions'] as List).contains(version)) {
          return;
        }
        if (live.any(
          (p) => p['fileId'] == fileId && p['versionId'] == version,
        )) {
          (member['pendingVersions'] as List).remove(version);
          await saveCatalog(fresh);
          await reference(
            'upload:${marker['transferId'] ?? version}',
            fileId,
            const [],
            released: true,
          );
          await local.remove(account, allocationKey(version));
        } else {
          final now = DateTime.now().toUtc();
          await cancelTransfer(
            PersistentTransferState(
              transferId: marker['transferId'] as String? ?? version,
              transferType: PersistentTransferType.upload,
              status: PersistentTransferStatus.cancelled,
              createdAt: now,
              updatedAt: now,
              fileId: fileId,
              versionId: version,
              threadId: row.text('threadId'),
              storage: StorageLayout.shared(row.text('storageId')),
              tempPath: marker['tempPath'] as String? ?? '',
            ),
          );
          await local.remove(account, allocationKey(version));
        }
      });
    }
  }

  Future<void> loadRecoveryPlans(
    String fileId,
    String versionId,
    String thread,
  ) async {
    if (_completeRecoveryVersions.contains('$fileId/$versionId')) return;
    final channels = [api.settings.namesChannelId.trim(), ?await journal()];
    final plans = <String, SharedStorageRecord>{};
    for (final channel in channels) {
      await for (final message in allMessages(channel)) {
        if (!message.authorIsBot) {
          continue;
        }
        final data = await this.json(message);
        if (data?['entryType'] != 'storageBatchPlan') {
          continue;
        }
        final plan = SharedStorageRecord(
          data!,
          messageId: message.id,
          channelId: channel,
        );
        if (plan.json['threadId'] == thread &&
            (plan.json['parts'] as List).any(
              (p) => p['fileId'] == fileId && p['versionId'] == versionId,
            )) {
          plans[plan.text('batchId')] = plan;
        }
      }
    }
    view.plans.addAll(plans);
    if (plans.isEmpty) {
      _completeRecoveryVersions.add('$fileId/$versionId');
      return;
    }
    final receipts = <SharedStorageRecord>[];
    for (final channel in channels) {
      await for (final message in allMessages(channel)) {
        if (!message.authorIsBot) {
          continue;
        }
        final data = await this.json(message);
        if (data?['entryType'] == 'storageBatchReceipt' &&
            plans.containsKey(data?['batchId'])) {
          receipts.add(
            SharedStorageRecord(
              data!,
              messageId: message.id,
              channelId: channel,
            ),
          );
        }
      }
    }
    view.apply(receipts);
    if (plans.length <= 256) {
      _completeRecoveryVersions.add('$fileId/$versionId');
    }
  }

  Stream<DiscordMessageDto> allMessages(String channel) async* {
    String? before;
    while (true) {
      final key = '$channel/${before ?? ''}';
      final page = await waitForRead(
        _recoveryPages.putIfAbsent(key, () {
          late final Future<List<DiscordMessageDto>> request;
          request =
              runZoned(
                () => api._getMessagePage(channel, before: before),
                zoneValues: {_SharedStorage.cancellationZone: null},
              ).whenComplete(() {
                if (identical(_recoveryPages[key], request)) {
                  _recoveryPages.remove(key);
                }
              });
          return request;
        }),
      );
      yield* Stream.fromIterable(page);
      if (page.length < 100) {
        break;
      }
      if (before == page.last.id) {
        throw const FormatException('Message pagination did not advance.');
      }
      before = page.last.id;
    }
  }

  Future<List<Map<String, dynamic>>> remotePayloads({
    Set<String>? threads,
  }) async {
    final result = <Map<String, dynamic>>[];
    final channels = <String>{api.settings.namesChannelId.trim()};
    final index = await api._readFolderIndex();
    channels.addAll(
      index.entries.values.map((m) => m.threadId).where((id) => id.isNotEmpty),
    );
    for (final channel in channels) {
      await for (final message in allMessages(channel)) {
        if (!message.authorIsBot) {
          continue;
        }
        var data = await this.json(message);
        if (data == null) {
          if (message.content == 'metadata') {
            throw const FormatException(
              'Unreadable remote metadata; cleanup aborted.',
            );
          }
          continue;
        }
        if (data['entryType'] == 'folderIndex') {
          if (data.containsKey('folders')) {
            FolderIndexManifest.fromJson(data);
          } else {
            FolderIndexEntry.fromMappingJson(data, namesMessageId: message.id);
          }
        }
        if (data['entryType'] == 'syncRevision') {
          if (data['payload'] == null) {
            continue;
          }
          if (data['payload'] is! Map) {
            throw const FormatException(
              'Unreadable sync revision; cleanup aborted.',
            );
          }
          data = Map<String, dynamic>.from(data['payload']);
        }
        if (data['entryType'] == 'file') {
          final metadata = api._metadataService.parseMap(data);
          result.addAll(
            payloads(
              metadata.toOrganessoniumFile(metadataMessageId: message.id),
            ).where((p) => threads == null || threads.contains(p['threadId'])),
          );
        }
      }
    }
    return result;
  }

  Future<void> deleteFile(OrganessoniumFile file) async {
    await locked(() => refresh());
    final finished = view.cleanups.values
        .where(
          (r) =>
              r.json['scope'] == 'file:${file.id}' &&
              view.applied.contains(r.text('operationId')),
        )
        .firstOrNull;
    if (finished != null) {
      try {
        await api._getMessage(
          finished.text('metadataThreadId'),
          finished.text('metadataMessageId'),
        );
      } on DiscordRestException catch (error) {
        if (error.statusCode == 404) {
          return;
        }
        rethrow;
      }
      throw StateError(
        'The deleted file identity was reused; payloads were preserved.',
      );
    }
    final claimLease = view.fenced(file.id) ? null : await claim(file);
    try {
      final (request, resuming) = await locked(() async {
        await refresh();
        final old = view.cleanups.values
            .where(
              (r) =>
                  r.json['scope'] == 'file:${file.id}' &&
                  !view.applied.contains(r.text('operationId')),
            )
            .firstOrNull;
        if (old != null) {
          if (old.text('metadataMessageId') != file.namesMessageId) {
            throw api._deletionTargetChanged();
          }
          return (old, true);
        }
        final index = await api.loadFolderIndex();
        final metadataThread = api._folderThreadId(index, file.parentFolderId);
        final mapping = index[file.parentFolderId]!;
        if (!await api._matchesFolderMapping(
          mapping,
          _MutationTrace(api._debugLog),
          matchSerial: false,
        )) {
          throw api._deletionTargetChanged();
        }
        // Only a live, matching entry can authorize a new cleanup record.
        final current = await api._confirmDeletionTarget(
          file,
          metadataThread: metadataThread,
        );
        final op = newStorageId();
        final data = <String, dynamic>{
          'entryType': 'storageCleanup',
          'operationId': op,
          'fileId': file.id,
          'scope': 'file:${file.id}',
          'metadataThreadId': metadataThread,
          'metadataMessageId': file.namesMessageId,
          'payloads': payloads(current),
        };
        await local.write(account, 'cleanup_$op', data);
        return (await write(data), false);
      });
      if (file.namesMessageId.isEmpty) {
        throw StateError('Deletion requires a confirmed metadata locator.');
      }
      await withThread(request.text('metadataThreadId'), () async {
        try {
          final latest = await api._confirmDeletionTarget(
            file,
            metadataThread: request.text('metadataThreadId'),
          );
          final target = (request.json['payloads'] as List).cast<Map>();
          if (!target.any(
            (payload) =>
                payload['fileId'] == latest.id &&
                payload['versionId'] == latest.versionId &&
                payload['threadId'] == latest.threadId,
          )) {
            throw api._deletionTargetChanged();
          }
        } on _MetadataMessageNotFoundException {
          if (resuming) return;
          rethrow;
        }
        await api._deleteMessage(
          request.text('metadataThreadId'),
          request.text('metadataMessageId'),
        );
      });
      // The durable journal entry lets the owning writer reclaim payloads
      // after this logical deletion has exited the foreground queue.
      pendingCleanupFileIds.add(file.id);
    } finally {
      await claimLease?.close();
    }
  }

  Future<bool> completeCleanup(
    SharedStorageRecord scheduled, {
    String? ownClaim,
  }) => locked(() async {
    await refresh(full: true);
    final op = scheduled.text('operationId'), fileId = scheduled.text('fileId');
    if (view.applied.contains(op)) {
      return true;
    }
    // A replayed local hint may schedule this check, but only a live cleanup
    // record can authorize the remote mutation.
    final request = view.cleanups[op];
    if (request == null ||
        request.text('fileId') != fileId ||
        request.text('scope') != scheduled.text('scope')) {
      return false;
    }
    final metadataThread = request.json['metadataThreadId'] as String? ?? '';
    final metadataMessage = request.json['metadataMessageId'] as String? ?? '';
    if (request.json['scope'] == 'file:$fileId') {
      if (metadataThread.isEmpty || metadataMessage.isEmpty) {
        return false;
      }
      try {
        await api._getMessage(metadataThread, metadataMessage);
        return false;
      } on DiscordRestException catch (e) {
        if (e.statusCode != 404) {
          rethrow;
        }
      }
      await reference('file:$fileId', fileId, const [], released: true);
    }
    if (view.mutations.entries.any(
      (e) => e.key != ownClaim && e.value.json['fileId'] == fileId,
    )) {
      return false;
    }
    final targetThreads = (request.json['payloads'] as List)
        .map((p) => p['threadId'] as String)
        .toSet();
    final live = await remotePayloads(threads: targetThreads);
    for (final r in view.references.values.where(
      (r) => r.json['state'] == 'live',
    )) {
      if (r.json['scope'] == 'file:$fileId' &&
          request.json['scope'] == 'file:$fileId') {
        continue;
      }
      live.addAll(
        (r.json['payloads'] as List).map((p) => Map<String, dynamic>.from(p)),
      );
    }
    // Local recoverable downloads protect even checkpoints created by older clients.
    for (final state in await TransferStateRepository().list()) {
      if (!state.isTerminal &&
          state.transferType == PersistentTransferType.download &&
          state.downloadMetadata != null) {
        live.addAll(
          payloads(
            api._metadataService
                .parseMap(state.downloadMetadata!)
                .toOrganessoniumFile(
                  metadataMessageId: state.metadataMessageId ?? '',
                ),
          ),
        );
      }
    }
    final targets = (request.json['payloads'] as List)
        .map((p) => Map<String, dynamic>.from(p))
        .toList();
    // Recover receipts for roles that were accepted before their local checkpoint.
    for (final target in targets.where(
      (p) => p['storage'] is Map && p['storage']['mode'] == 'shared',
    )) {
      final refs = (target['attachments'] as List)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
      for (final plan in view.plans.values.where(
        (r) => r.json['threadId'] == target['threadId'],
      )) {
        for (final part in plan.json['parts'] as List) {
          if (part['fileId'] != target['fileId'] ||
              part['versionId'] != target['versionId']) {
            continue;
          }
          final recovered = await batcher.recover(
            target['threadId'],
            part['fileId'],
            part['versionId'],
            part['role'],
            part['index'],
          );
          if (recovered != null &&
              !refs.any(
                (r) =>
                    r['attachmentId'] == recovered.attachmentId &&
                    r['messageId'] == recovered.messageId,
              )) {
            refs.add({
              'messageId': recovered.messageId,
              'attachmentId': recovered.attachmentId,
            });
          }
        }
      }
      target['attachments'] = refs;
    }
    final threads = targets.map((p) => p['threadId'] as String).toSet();
    for (final thread in threads) {
      final group = targets.where((p) => p['threadId'] == thread).toList();
      var pool = view.catalog.values
          .where((r) => r.json['threadId'] == thread)
          .firstOrNull;
      if (pool == null) {
        if (group.any(
              (p) => p['storage'] is Map && p['storage']['mode'] == 'shared',
            ) ||
            live.any((p) => p['threadId'] == thread)) {
          return false;
        }
        Response<Map<String, dynamic>> channel;
        try {
          channel = await api._request<Map<String, dynamic>>(
            () => api._dio.get('channels/$thread'),
          );
        } on DiscordRestException catch (error) {
          if (error.statusCode == 404) {
            continue;
          }
          rethrow;
        }
        if ((channel.data?['name'] as String? ?? '').startsWith('storage-')) {
          return false;
        }
        await api._deleteChannel(thread);
        continue;
      }
      if (pool.json['ownerId'] != _owner) {
        return false;
      }
      pool = await freshCatalog(pool);
      if (group.any(
        (p) =>
            p['storage'] is! Map ||
            p['storage']['mode'] != 'shared' ||
            p['storage']['storageId'] != pool!.json['storageId'],
      )) {
        return false;
      }
      final member = (pool.json['members'] as List)
          .cast<Map>()
          .where((m) => m['fileId'] == fileId)
          .firstOrNull;
      if (member != null &&
          (member['pendingVersions'] as List).any(
            (v) => !group.any((p) => p['versionId'] == v),
          )) {
        return false;
      }
      final protected = <String>{
        for (final p in live.where((p) => p['threadId'] == thread))
          for (final a in p['attachments'] as List)
            '${a['messageId']}/${a['attachmentId']}',
      };
      if (live.any(
        (p) =>
            p['threadId'] == thread &&
            (p['attachments'] as List).isEmpty &&
            (p['storage'] is! Map ||
                p['storage']['mode'] != 'shared' ||
                group.any(
                  (t) =>
                      t['fileId'] == p['fileId'] &&
                      t['versionId'] == p['versionId'],
                )),
      )) {
        return false;
      }
      final byMessage = <String, Set<String>>{};
      for (final p in group) {
        for (final a in p['attachments'] as List) {
          final ref = AttachmentReference.fromJson(a);
          if (protected.contains('${ref.messageId}/${ref.attachmentId}')) {
            return false;
          }
          byMessage.putIfAbsent(ref.messageId, () => {}).add(ref.attachmentId);
        }
      }
      await withThread(thread, () async {
        for (final entry in byMessage.entries) {
          if (entry.key == pool!.text('controlMessageId')) {
            throw StateError('The storage control cannot be removed.');
          }
          DiscordMessageDto before;
          try {
            before = await api._getMessage(thread, entry.key);
          } on DiscordRestException catch (e) {
            if (e.statusCode == 404) {
              continue;
            }
            rethrow;
          }
          final keep = before.attachments
              .where((a) => !entry.value.contains(a.id))
              .map((a) => a.id)
              .toSet();
          if (keep.length == before.attachments.length) {
            continue;
          }
          final fresh = await api._getMessage(thread, entry.key);
          if (fresh.attachments
                  .map((a) => a.id)
                  .toSet()
                  .difference(before.attachments.map((a) => a.id).toSet())
                  .isNotEmpty ||
              fresh.attachments.length != before.attachments.length ||
              fresh.content != before.content) {
            throw StateError('Payload attachments changed during cleanup.');
          }
          final response = await api._request<Map<String, dynamic>>(
            () => api._dio.patch(
              'channels/$thread/messages/${entry.key}',
              data: {
                'attachments': [
                  for (final id in keep) {'id': id},
                ],
              },
            ),
          );
          api._payloadMessages.invalidate(thread, entry.key);
          final after = await api._decodeRemoteMessage(
            DiscordMessageDto.fromJson(response.data ?? {}),
          );
          final actual = after.attachments.map((a) => a.id).toSet();
          if (after.id != before.id ||
              after.attachments.length != keep.length ||
              after.content != before.content ||
              actual.length != keep.length ||
              actual.difference(keep).isNotEmpty) {
            throw const FormatException(
              'Discord did not preserve the requested attachments.',
            );
          }
          if (keep.isEmpty) {
            await api._deleteMessage(thread, entry.key);
          }
        }
      });
      if (!live.any((p) => p['threadId'] == thread && p['fileId'] == fileId)) {
        (pool.json['members'] as List).removeWhere(
          (m) => m['fileId'] == fileId,
        );
        await saveCatalog(pool);
      }
    }
    await write({'entryType': 'storageCleanupApplied', 'operationId': op});
    pendingCleanupFileIds.remove(fileId);
    await local.remove(account, 'cleanup_$op');
    return true;
  });
}

extension _PayloadMessageReading on DiscordRestStorageService {
  Future<DiscordMessageDto> _payloadMessageCached(
    String thread,
    String message, {
    bool fresh = false,
    CancelToken? cancelToken,
  }) => _payloadMessages.get(
    thread,
    message,
    () => _payloadLookupGate.run(() async {
      final dto = await _getMessage(thread, message, decodeContent: false);
      if (dto.id != message) {
        throw const FormatException(
          'Discord returned a different chunk message.',
        );
      }
      return dto;
    }),
    fresh: fresh,
    cancelToken: cancelToken,
  );

  Future<DiscordAttachmentDto> _renewPayloadAttachment(
    String thread,
    String message,
    String attachmentId,
    int size,
    CancelToken? cancelToken,
  ) => DownloadDiagnostics.stage(DownloadStage.urlRenewal, () async {
    final dto = await _payloadMessageCached(
      thread,
      message,
      fresh: true,
      cancelToken: cancelToken,
    );
    final matches = dto.attachments
        .where(
          (a) =>
              a.id == attachmentId &&
              a.hasReportedSize &&
              a.size == size &&
              a.url.trim().isNotEmpty,
        )
        .toList();
    if (matches.length != 1) {
      throw const FormatException(
        'The referenced attachment changed during URL renewal.',
      );
    }
    return matches.single;
  });
}
