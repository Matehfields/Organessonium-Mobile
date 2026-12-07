part of 'discord_rest_storage_service.dart';

typedef _StagedUploadStamp = ({
  String path,
  int size,
  DateTime modified,
  DateTime changed,
});

class _UploadByteCounter {
  _UploadByteCounter(this.recorder);

  final TransferByteProgressRecorder recorder;
  final _byPart = <int, int>{};
  final _clock = Stopwatch()..start();
  int _bytes = 0;
  int _reported = 0;

  static _UploadByteCounter? forRecorder(UploadTransferRecorder? recorder) =>
      recorder is TransferByteProgressRecorder
      ? _UploadByteCounter(recorder as TransferByteProgressRecorder)
      : null;

  void record(int index, int bytes, {bool force = false}) {
    final previous = _byPart[index] ?? 0;
    if (bytes > previous) {
      _byPart[index] = bytes;
      _bytes += bytes - previous;
    }
    if (_reported == _bytes ||
        (!force && _reported > 0 && _clock.elapsedMilliseconds < 120)) {
      return;
    }
    _reported = _bytes;
    _clock.reset();
    recorder.transferBytes(_reported);
  }
}

/// Converts multipart body progress to original-file bytes in attachment order.
/// Subtracts all framing up front so multipart headers are never counted.
Iterable<int> _sentAttachmentBytes(List<int> sizes, int sent, int total) sync* {
  final payload = sizes.fold<int>(0, (sum, size) => sum + size);
  var remaining = max(0, sent - max(0, total - payload));
  for (final size in sizes) {
    yield (remaining - EncryptionService.envelopeHeaderLength)
        .clamp(0, size - EncryptionService.minimumEnvelopeLength)
        .toInt();
    remaining = max(0, remaining - size);
  }
}

class _PreparedAttachment {
  const _PreparedAttachment(this.index, this.file, this.logicalSize, this.size);
  final int index;
  final File file;
  final int logicalSize;
  final int size;
}

class _UploadedPayload {
  const _UploadedPayload(this.threadId, this.chunks);
  final String threadId;
  final List<TransferChunkState> chunks;

  List<ChunkReference> get refs => ChunkReference.validate([
    for (final chunk in chunks)
      ChunkReference(
        index: chunk.index,
        messageId: chunk.messageId,
        attachmentId: chunk.attachmentId,
      ),
  ]);
}

extension _MultiAttachmentTransport on DiscordRestStorageService {
  Future<ContentChecksums?> _prepareContentChecksums(
    File source,
    int chunkSize,
    PersistentTransferState? state,
    UploadTransferRecorder? recorder,
    Directory staging,
    CancelToken? token,
  ) => UploadDiagnostics.measure(UploadStage.checksums, () async {
    final saved = state?.checksums;
    if (saved == null && state?.uploadedChunks.isNotEmpty == true) return null;
    final ContentChecksums manifest;
    if (saved != null) {
      if (saved.chunkSizeBytes != chunkSize) {
        throw const FormatException('The checksum chunk layout changed.');
      }
      await const ContentChecksumService().verifyFile(source, saved);
      manifest = saved;
    } else {
      manifest = await const ContentChecksumService().compute(
        source,
        chunkSize,
      );
    }
    _throwIfCancelled(token);
    await _recordContentChecksums(manifest, recorder, staging);
    return manifest;
  });

  Future<void> _recordContentChecksums(
    ContentChecksums manifest,
    UploadTransferRecorder? recorder,
    Directory staging,
  ) async {
    if (recorder is ChecksummedUploadTransferRecorder) {
      await (recorder as ChecksummedUploadTransferRecorder).checksumsPrepared(
        manifest,
      );
    }
    // Also retain it for callers using a legacy optional recorder.
    await File(
      p.join(staging.path, 'content-checksums.json'),
    ).writeAsString(jsonEncode(manifest.toJson()), flush: true);
  }

  Future<int> _mobileBatchSize(int layout) async {
    final memory = await _uploadMemory.sample();
    final budget = _resourceBudget;
    final automatic = budget == null && settings.performanceMode == 'automatic';
    final totalRam = memory?.totalBytes ?? 0;
    final constrained =
        memory?.isConstrained == true ||
        _uploadMemory.underPressure ||
        (_uploadMemory.isAndroid &&
            (memory == null || totalRam <= 0 || memory.availableBytes <= 0)) ||
        (budget == null && settings.performanceMode == 'minimum') ||
        (automatic && totalRam > 0 && totalRam <= 2 * 1024 * 1024 * 1024);
    if (layout == 1) return 1;
    final desired = constrained
        ? 2
        : budget?.uploadBatchAttachments ??
              (settings.performanceMode == 'standard' ||
                      (automatic &&
                          totalRam > 0 &&
                          totalRam <= 4 * 1024 * 1024 * 1024)
                  ? 4
                  : 10);
    return min(desired, _attachmentBatchLimit);
  }

  Future<_UploadedPayload> _uploadChunkPayloads({
    required File source,
    required Directory directory,
    required String fileId,
    required EncryptionMetadata encryption,
    required EncryptionPayloadRole role,
    required String roleLabel,
    required int chunkSize,
    required int chunkCount,
    required int layout,
    required _LinearUploadProgress progress,
    _UploadByteCounter? byteCounter,
    ContentChecksums? Function()? checksums,
    Future<String>? firstChunkHash,
    Future<ContentChecksums>? pendingChecksums,
    String? initialBatchId,
    DateTime? initialCreatedAt,
    String threadId = '',
    List<TransferChunkState> confirmed = const [],
    required Future<void> Function(List<TransferChunkState>) onConfirmed,
    Future<void> Function(String)? onThreadCreated,
    CancelToken? cancelToken,
    TransferRetryWait? onRetryWait,
  }) async {
    final length = await source.length();
    if (chunkSize < 1 ||
        chunkSize > EncryptionService.maximumPlaintextLength ||
        chunkCount != max(1, (length + chunkSize - 1) ~/ chunkSize)) {
      throw const FormatException(
        'Upload checkpoint has an invalid chunk size or count.',
      );
    }
    final chunks = <int, TransferChunkState>{};
    for (final c in confirmed) {
      final logical = min(chunkSize, max(0, length - c.index * chunkSize));
      if (c.index < 0 ||
          c.index >= chunkCount ||
          chunks.containsKey(c.index) ||
          c.messageId.isEmpty ||
          (layout == 2 && c.attachmentId.isEmpty) ||
          c.sizeBytes != logical + EncryptionService.minimumEnvelopeLength ||
          (c.logicalSizeBytes != 0 && c.logicalSizeBytes != logical)) {
        throw const FormatException(
          'Upload checkpoint contains inconsistent chunks.',
        );
      }
      chunks[c.index] = c;
    }
    if (chunks.isNotEmpty && threadId.isEmpty) {
      throw const FormatException('Confirmed chunks have no Discord thread.');
    }
    if (chunks.isNotEmpty) {
      for (final chunk in chunks.values) {
        byteCounter?.record(
          chunk.index,
          chunk.sizeBytes - EncryptionService.minimumEnvelopeLength,
          force: true,
        );
      }
      progress.skip(chunks.length * 2);
    }
    final initialTitle = initialBatchId == null
        ? null
        : 'file-${_trashDocumentHash({'fileId': fileId, 'batchId': initialBatchId}).substring(0, 32)}';
    final initialKey = initialTitle == null
        ? null
        : 'dedicated_start_$initialTitle';
    final initialAttempt = initialKey == null || chunks.isNotEmpty
        ? null
        : await _shared.local.read(_shared.account, initialKey);
    final pendingInitial = initialAttempt != null;
    final startedAt =
        DateTime.tryParse(initialAttempt?['sentAt']?.toString() ?? '') ??
        initialCreatedAt;
    final pending = [
      for (var i = 0; i < chunkCount; i++)
        if (!chunks.containsKey(i)) i,
    ];
    int logicalSize(int index) =>
        min(chunkSize, max(0, length - index * chunkSize));

    int getAttachmentLimit() => layout == 1
        ? 1
        : min(DiscordLimits.attachmentsPerMessage, _attachmentBatchLimit);
    List<int> plan(int cursor, {required bool starter}) {
      if (cursor == pending.length) return const [];
      final count = DiscordLimits.attachmentsThatFit(
        pending
            .skip(cursor)
            .map(
              (index) =>
                  logicalSize(index) + EncryptionService.minimumEnvelopeLength,
            ),
        starter ? 1 : getAttachmentLimit(),
      );
      if (count == 0) {
        throw const FormatException(
          'The encrypted part does not fit in a request.',
        );
      }
      return pending.sublist(cursor, cursor + count);
    }

    final preparationCancel = CancelToken();
    cancelToken?.whenCancel.then(
      (error) => preparationCancel.cancel(error.error),
    );

    Future<({List<_PreparedAttachment> parts, String? starterHash})> prepare(
      List<int> indexes, {
      required bool starter,
    }) async {
      final parts = <_PreparedAttachment>[];
      String? starterHash;
      try {
        for (final index in indexes) {
          _throwIfCancelled(preparationCancel);
          final logical = logicalSize(index);
          final encrypted = File(
            p.join(
              directory.path,
              '${roleLabel == 'original' ? 'chunk' : 'video-preview'}-${index + 1}.bin',
            ),
          );
          final manifest =
              checksums?.call() ??
              (index == 0 || pendingChecksums == null
                  ? null
                  : await Future.any([
                      pendingChecksums,
                      preparationCancel.whenCancel.then<ContentChecksums>(
                        (error) => throw error,
                      ),
                    ]));
          final plaintextHash =
              manifest?.chunks[index] ??
              (index == 0 ? await firstChunkHash : null);
          if (starter) {
            starterHash = plaintextHash;
            final savedHash = initialAttempt?['firstPlaintextSha256'];
            if (savedHash != null && savedHash != starterHash) {
              throw const FormatException(
                'The source no longer matches the saved upload starter.',
              );
            }
          }
          _throwIfCancelled(preparationCancel);
          try {
            await _serializeUploadPayloadPreparation(
              () => _encryptionService.encryptFileRange(
                source: source,
                destination: encrypted,
                offset: index * chunkSize,
                length: logical,
                fileId: fileId,
                metadata: encryption,
                role: role,
                chunkIndex: index + 1,
                chunkCount: chunkCount,
                expectedPlaintextSha256: plaintextHash,
              ),
              cancelToken: preparationCancel,
            );
          } catch (_) {
            await _deleteTemporaryPayload(encrypted);
            rethrow;
          }
          parts.add(
            _PreparedAttachment(
              index,
              encrypted,
              logical,
              await encrypted.length(),
            ),
          );
        }
        return (parts: parts, starterHash: starterHash);
      } catch (_) {
        for (final part in parts) {
          await _deleteTemporaryPayload(part.file);
        }
        rethrow;
      }
    }

    var cursor = 0;
    final running = <int, double>{};
    // Preserve dispatch order while the previous multipart waits for its ACK.
    final prepareInOrder = TransferConcurrencyGate(maxConcurrent: 1);
    void report(int index, double units, String message) {
      running[index] = units;
      progress.reportConcurrent(
        running.values.fold<double>(0, (total, value) => total + value),
        message,
      );
    }

    void complete(List<_PreparedAttachment> parts, String message) {
      for (final part in parts) {
        running.remove(part.index);
      }
      progress.skip(parts.length * 2);
      progress.reportConcurrent(
        running.values.fold<double>(0, (total, value) => total + value),
        message,
      );
    }

    void retry(_DiscordRetryReason reason, Duration delay) {
      onRetryWait?.call(
        delay > Duration.zero ? DateTime.now().add(delay) : null,
      );
      progress.reportConcurrent(
        running.values.fold<double>(0, (total, value) => total + value),
        _uploadRetryMessage(reason, delay),
      );
    }

    String sendLabel(List<int> indexes) {
      final positions = indexes.length == 1
          ? '${indexes.first + 1}'
          : '${indexes.first + 1}-${indexes.last + 1}';
      return role == EncryptionPayloadRole.original
          ? _messages.uploadingPayloadParts(
              indexes.length,
              positions,
              chunkCount,
            )
          : _messages.uploadingVideoPreviewParts(positions, chunkCount);
    }

    Future<void> createStarter() async {
      final indexes = plan(cursor, starter: true);
      cursor += indexes.length;
      final label = sendLabel(indexes);
      final (parts: prepared, :starterHash) = await prepare(
        indexes,
        starter: true,
      );
      try {
        final first = prepared.single;
        if (initialTitle == null || initialKey == null) {
          throw const FormatException(
            'The original upload has no saved batch identity.',
          );
        }
        var payloadStarted = false;
        final expected = _payloadContent(
          fileId,
          roleLabel,
          first.index + 1,
          chunkCount,
        );
        final forumId = settings.appsForumId.trim();
        final recovered = !pendingInitial
            ? null
            : threadId.isNotEmpty
            ? threadId
            : await _findCreatedFolderThread(
                initialTitle,
                () => _throwIfCancelled(cancelToken),
                forumId: forumId,
                earliestArchive: startedAt?.subtract(
                  const Duration(minutes: 5),
                ),
              );
        final _CreatedForumPost created;
        if (recovered != null) {
          final message = await _getMessage(recovered, recovered);
          if (!message.authorIsBot ||
              message.content != expected ||
              message.id != recovered) {
            throw const FormatException(
              'The saved upload starter does not match the original.',
            );
          }
          created = _CreatedForumPost(
            threadId: recovered,
            messageId: message.id,
            message: message,
          );
          UploadDiagnostics.event(UploadEvent.payloadStarterRecovered);
        } else {
          await _shared.local.write(_shared.account, initialKey, {
            'pending': true,
            'sentAt': DateTime.now().toUtc().toIso8601String(),
            if (starterHash != null) 'firstPlaintextSha256': starterHash,
          });
          try {
            created = await _createForumPostWithFile(
              forumId: settings.appsForumId.trim(),
              title: initialTitle,
              content: expected,
              file: first.file,
              cancelToken: cancelToken,
              onRetryWait: retry,
              onSendProgress: (sent, total) {
                if (!payloadStarted && sent > 0) {
                  payloadStarted = true;
                  UploadDiagnostics.event(UploadEvent.payloadStarted);
                }
                if (byteCounter != null) {
                  byteCounter.record(
                    first.index,
                    _sentAttachmentBytes([first.size], sent, total).single,
                  );
                }
                report(first.index, 1 + _sendProgress(sent, total), label);
              },
            );
          } on DiscordRestException catch (error) {
            if (const {400, 401, 403, 404, 429}.contains(error.statusCode)) {
              await _shared.local.remove(_shared.account, initialKey);
            }
            rethrow;
          }
        }
        if (created.threadId.isEmpty || created.message == null) {
          throw const FormatException(
            'Discord did not confirm the initial payload message.',
          );
        }
        final ack = _validateBatchResponse(created.message!, prepared);
        threadId = created.threadId;
        await onThreadCreated?.call(threadId);
        await onConfirmed(ack);
        await _shared.local.remove(_shared.account, initialKey);
        for (final c in ack) {
          chunks[c.index] = c;
        }
        byteCounter?.record(first.index, first.logicalSize, force: true);
        complete(prepared, label);
      } finally {
        await _deleteTemporaryPayload(prepared.single.file);
      }
    }

    Future<void> send(List<int> indexes) async {
      final label = sendLabel(indexes);
      final batch = await prepareInOrder.run(
        () => prepare(indexes, starter: false),
        cancelToken: preparationCancel,
      );
      for (final part in batch.parts) {
        report(part.index, 1, label);
      }
      try {
        var sent = 0;
        while (sent < batch.parts.length) {
          final remaining = batch.parts.skip(sent);
          final amount = DiscordLimits.attachmentsThatFit(
            remaining.map((part) => part.size),
            getAttachmentLimit(),
          );
          final current = remaining.take(amount).toList();
          try {
            final ack = await _sendAttachmentBatch(
              channelId: threadId,
              fileId: fileId,
              role: roleLabel,
              chunkCount: chunkCount,
              prepared: current,
              cancelToken: cancelToken,
              onRetryWait: retry,
              onSendProgress: (sent, total) {
                if (byteCounter != null) {
                  final sizes = [for (final part in current) part.size];
                  for (final (i, bytes) in _sentAttachmentBytes(
                    sizes,
                    sent,
                    total,
                  ).indexed) {
                    byteCounter.record(current[i].index, bytes);
                  }
                }
                final fraction = _sendProgress(sent, total);
                for (final part in current) {
                  report(part.index, 1 + fraction, label);
                }
              },
            );
            await onConfirmed(ack);
            for (final entry in ack) {
              chunks[entry.index] = entry;
              byteCounter?.record(
                entry.index,
                entry.logicalSizeBytes,
                force: true,
              );
            }
            complete(current, label);
            for (final part in current) {
              await _deleteTemporaryPayload(part.file);
            }
            sent += current.length;
          } on DiscordRestException catch (error) {
            if (current.length == 1 || !_isBatchCapacityError(error)) rethrow;
            _attachmentBatchLimit = min(
              _attachmentBatchLimit,
              max(1, current.length ~/ 2),
            );
          }
        }
      } finally {
        for (final part in batch.parts) {
          await _deleteTemporaryPayload(part.file);
        }
      }
    }

    try {
      if (pending.isNotEmpty &&
          (threadId.isEmpty || (pendingInitial && chunks.isEmpty))) {
        await _uploadPayloadSlots.run(createStarter, cancelToken: cancelToken);
      }
      (Object, StackTrace)? failure;
      await Future.wait(
        List.generate(
          min(pending.length - cursor, _uploadPayloadSlots.maxConcurrent),
          (_) async {
            while (failure == null && cursor < pending.length) {
              final indexes = plan(cursor, starter: false);
              cursor += indexes.length;
              try {
                await _uploadPayloadSlots.run(() async {
                  if (failure == null) await send(indexes);
                }, cancelToken: cancelToken);
              } catch (error, stack) {
                failure ??= (error, stack);
              }
            }
          },
        ),
      );
      if (failure case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
    } finally {
      preparationCancel.cancel();
    }
    final ordered = chunks.values.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (ordered.length != chunkCount) {
      throw const FormatException('Upload is incomplete.');
    }
    return _UploadedPayload(threadId, ordered);
  }

  Future<List<TransferChunkState>> _sendAttachmentBatch({
    required String channelId,
    required String fileId,
    required String role,
    required int chunkCount,
    required List<_PreparedAttachment> prepared,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    _DiscordRetryWait? onRetryWait,
  }) async {
    if (prepared.isEmpty ||
        prepared.length > DiscordLimits.attachmentsPerMessage ||
        prepared.any((a) => a.size > DiscordLimits.attachmentBytes)) {
      throw const FormatException(
        'Invalid multipart attachment count or size.',
      );
    }
    final positions = prepared.map((p) => p.index + 1).join(',');
    final label = prepared.length == 1
        ? _payloadContent(fileId, role, prepared.single.index + 1, chunkCount)
        : 'file:$fileId role:$role chunks:$positions/$chunkCount encryption:v1';
    final content = await _encodeRemoteContent(label);
    final payload = {
      'content': content,
      'attachments': [
        for (var i = 0; i < prepared.length; i++)
          {'id': '$i', 'filename': p.basename(prepared[i].file.path)},
      ],
    };
    final response = await _retryArchivedPayloadThread(
      channelId,
      () => _request<Map<String, dynamic>>(
        () async {
          final data = FormData();
          data.fields.add(MapEntry('payload_json', jsonEncode(payload)));
          for (var i = 0; i < prepared.length; i++) {
            data.files.add(
              MapEntry(
                'files[$i]',
                await MultipartFile.fromFile(
                  prepared[i].file.path,
                  filename: p.basename(prepared[i].file.path),
                  contentType: DioMediaType('application', 'octet-stream'),
                ),
              ),
            );
          }
          return _dio.post<Map<String, dynamic>>(
            'channels/$channelId/messages',
            options: Options(
              extra: {DiscordRateLimiter.payloadUploadKey: true},
            ),
            data: data,
            cancelToken: cancelToken,
            onSendProgress: onSendProgress,
          );
        },
        cancelToken: cancelToken,
        onRetryWait: onRetryWait,
      ),
      cancelToken: cancelToken,
    );
    return _validateBatchResponse(
      _payloadMessage(response.data ?? {}),
      prepared,
    );
  }

  DiscordMessageDto _payloadMessage(Map<String, dynamic> json) {
    final attachments = json['attachments'];
    if (json['id'] is! String ||
        attachments is! List ||
        attachments.any(
          (a) =>
              a is! Map ||
              a['id'] is! String ||
              a['filename'] is! String ||
              a['size'] is! int,
        )) {
      throw const FormatException(
        'Discord returned invalid attachment identities.',
      );
    }
    return DiscordMessageDto.fromJson(json);
  }

  List<TransferChunkState> _validateBatchResponse(
    DiscordMessageDto message,
    List<_PreparedAttachment> prepared,
  ) {
    final attachments = message.attachments;
    if (message.id.trim().isEmpty ||
        attachments.length != prepared.length ||
        attachments.map((a) => a.id).toSet().length != attachments.length ||
        attachments.map((a) => a.fileName).toSet().length !=
            attachments.length ||
        attachments.any((a) => a.id.trim().isEmpty)) {
      throw const FormatException(
        'Discord returned an incomplete or ambiguous attachment batch.',
      );
    }
    final byName = {for (final a in attachments) a.fileName: a};
    return [
      for (final part in prepared)
        (() {
          final a = byName[p.basename(part.file.path)];
          if (a == null || a.size != part.size) {
            throw const FormatException(
              'Discord did not confirm every attachment with the expected size.',
            );
          }
          return TransferChunkState(
            index: part.index,
            messageId: message.id,
            attachmentId: a.id,
            sizeBytes: part.size,
            logicalSizeBytes: part.logicalSize,
          );
        })(),
    ];
  }

  bool _isBatchCapacityError(DiscordRestException error) {
    if (error.statusCode == 413) return true;
    final data = error.responseData;
    if (data is! Map) return false;
    if (data['code'] == 40005) return true;
    if (error.statusCode != 400 ||
        data['code'] != 50035 ||
        data['errors'] is! Map) {
      return false;
    }
    bool capacity(Object? value) {
      if (value is List) return value.any(capacity);
      if (value is Map) {
        if (const {
          'BASE_TYPE_MAX_LENGTH',
          'FILE_TOO_LARGE',
          'REQUEST_ENTITY_TOO_LARGE',
        }.contains(value['code'])) {
          return true;
        }
        return value.values.any(capacity);
      }
      return false;
    }

    final errors = data['errors'] as Map;
    return errors.entries.any(
      (e) =>
          (e.key == 'attachments' ||
              e.key == 'files' ||
              e.key.toString().startsWith('files[')) &&
          capacity(e.value),
    );
  }

  Future<List<_Part>> _resolveChunkRefs(
    String threadId,
    List<ChunkReference> refs, {
    CancelToken? cancelToken,
  }) async {
    final ordered = ChunkReference.validate(refs);
    if (threadId.trim().isEmpty) {
      throw const FormatException('Chunk references have no thread.');
    }
    final messages = await _resolvePayloadMessages(
      threadId,
      ordered.map((ref) => ref.messageId).toSet(),
      cancelToken: cancelToken,
    );
    return [
      for (final ref in ordered) _referencedPart(ref, messages[ref.messageId]!),
    ];
  }

  Future<String> _sourceChecksum(File source) =>
      const ContentChecksumService().wholeFileSha256(source);

  Future<_StagedUploadStamp?> _stagedUploadStamp(File source) async {
    if (!Platform.isAndroid) return null;
    final temporary = await getTemporaryDirectory();
    final root = p.join(temporary.path, 'organessonium_picker');
    if (!p.isWithin(root, source.absolute.path)) return null;
    try {
      final path = await source.resolveSymbolicLinks();
      final stagedRoot = await Directory(root).resolveSymbolicLinks();
      if (p.dirname(p.dirname(path)) != stagedRoot) return null;
      final state = await File(path).stat();
      if (state.type != FileSystemEntityType.file) return null;
      return (
        path: path,
        size: state.size,
        modified: state.modified,
        changed: state.changed,
      );
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> _uploadSourceUnchanged(
    File file,
    String expectedChecksum,
    _StagedUploadStamp? staged,
  ) async {
    // Picker staging owns this copy. The encryption path compares the SHA-256
    // of each part against the manifest before confirming its bytes.
    if (staged != null && staged == await _stagedUploadStamp(file)) {
      UploadDiagnostics.event(UploadEvent.sourceVerifiedFromStaging);
      return true;
    }
    return await _sourceChecksum(file) == expectedChecksum;
  }

  Future<void> _withPlaintextChecksum(
    OrganessoniumFile file,
    int index,
    File target,
    CancelToken? token,
    Future<void> Function() load,
  ) async {
    final manifest = file.checksums;
    for (var attempt = 0; attempt < 3; attempt++) {
      _throwIfCancelled(token);
      await load();
      if (manifest == null) return;
      try {
        await const ContentChecksumService().verifyPart(
          target,
          manifest.chunks[index],
          manifest.chunkLength(index, file.sizeBytes),
        );
        return;
      } on ContentChecksumMismatch {
        if (await target.exists()) await target.delete();
        if (attempt == 2) rethrow;
      }
    }
  }

  Future<void> _publishDownloadFile(
    File source,
    File target,
    ContentChecksums? manifest,
    CancelToken? token,
  ) async {
    if (manifest != null) {
      await const ContentChecksumService().verifyFile(source, manifest);
    }
    await target.parent.create(recursive: true);
    _throwIfCancelled(token);
    try {
      await source.rename(target.path);
    } on FileSystemException {
      final incoming = File('${target.path}.${_newId(8)}.part');
      try {
        await source.copy(incoming.path);
        if (manifest != null) {
          await const ContentChecksumService().verifyFile(incoming, manifest);
        } else if (await incoming.length() != await source.length()) {
          throw const FileSystemException(
            'Validated file copy was incomplete.',
          );
        }
        _throwIfCancelled(token);
        await incoming.rename(target.path);
      } finally {
        if (await incoming.exists()) await incoming.delete();
      }
    }
  }

  Future<({int count, int bytes})> _downloadPrefix(
    File assembled,
    PersistentTransferState? state,
    _DownloadPartReader parts,
    CancelToken? cancelToken,
  ) async {
    final checksums = parts.file.checksums;
    var count = 0;
    var bytes = 0;
    final downloaded = {
      for (final c in state?.downloadChunks ?? <TransferChunkState>[])
        c.index: c,
    };
    final length = await assembled.length();
    for (final chunk in parts.chunks) {
      _throwIfCancelled(cancelToken);
      final c = downloaded[chunk.index];
      if (c == null || !c.downloaded || c.checksum.isEmpty) break;
      final expected = checksums?.chunkLength(
        chunk.index,
        parts.file.sizeBytes,
      );
      if (c.messageId != chunk.messageId ||
          c.attachmentId != chunk.attachmentId ||
          c.logicalSizeBytes !=
              c.sizeBytes - EncryptionService.minimumEnvelopeLength ||
          c.logicalSizeBytes < 0 ||
          (expected != null && c.logicalSizeBytes != expected)) {
        throw const FormatException(
          'The saved download does not match its payload references.',
        );
      }
      if (bytes + c.logicalSizeBytes > length) break;
      if (checksums == null && chunk.attachmentId.isEmpty) {
        final part = await parts.read(chunk.index, cancelToken);
        if (c.sizeBytes != part.size) {
          throw const FormatException(
            'The saved download attachment size changed.',
          );
        }
      }
      final path = assembled.path;
      final start = bytes;
      final end = bytes + c.logicalSizeBytes;
      final digest = await Isolate.run(
        () async => (await sha256.bind(File(path).openRead(start, end)).first)
            .toString(),
      );
      if (digest != c.checksum ||
          (checksums != null && digest != checksums.chunks[chunk.index])) {
        break;
      }
      bytes = end;
      count++;
    }
    // Bytes appended before a checkpoint was committed must be downloaded again.
    if (length != bytes) {
      final output = await assembled.open(mode: FileMode.append);
      try {
        await output.truncate(bytes);
      } finally {
        await output.close();
      }
    }
    return (count: count, bytes: bytes);
  }

  // Earlier Flutter checkpoints did not retain the encryption context. Recover
  // it from the authenticated payload instead of restarting or mixing layouts.
  Future<PersistentTransferState> _recoverLegacyUpload(
    File source,
    PersistentTransferState state,
    CancelToken? token,
  ) async {
    if (state.payloadLayoutVersion != 1 ||
        state.threadId.isEmpty ||
        state.chunkSizeBytes <= 0 ||
        state.totalChunks <= 0) {
      throw const FormatException(
        'The legacy checkpoint cannot identify its payload.',
      );
    }
    final confirmed = state.uploadedChunks.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final temp = await Directory(
      p.join(
        (await getTemporaryDirectory()).path,
        'organessonium_recover_${_newId(8)}',
      ),
    ).create(recursive: true);
    EncryptionMetadata? encryption;
    var fileId = state.fileId;
    final input = await source.open();
    try {
      for (final chunk in confirmed) {
        _throwIfCancelled(token);
        final message = await _getMessage(
          state.threadId,
          chunk.messageId,
          cancelToken: token,
        );
        final match = RegExp(r'file:([^\s]+)').firstMatch(message.content);
        if (match == null ||
            message.attachments.isEmpty ||
            (fileId.isNotEmpty && fileId != match[1])) {
          throw const FormatException('Legacy chunk context is unavailable.');
        }
        fileId = match[1]!;
        final a = message.attachments.first;
        if (a.size > DiscordLimits.attachmentBytes) {
          throw const FormatException('Invalid legacy payload size.');
        }
        final ciphertext = File(p.join(temp.path, 'chunk.bin'));
        await _downloadAttachment(
          a.url,
          ciphertext.path,
          fallbackUrl: a.proxyUrl,
          expectedBytes: a.size,
          cancelToken: token,
        );
        final bytes = await ciphertext.readAsBytes();
        Uint8List? plain;
        try {
          final header = _encryptionService.inspectEnvelope(bytes);
          final salt = base64Url.encode(header.salt).replaceAll('=', '');
          if (encryption == null) {
            final candidates = [
              EncryptionMetadata(
                version: 1,
                mode: EncryptionMode.standard,
                salt: salt,
              ),
              EncryptionMetadata(
                version: 1,
                mode: EncryptionMode.custom,
                salt: salt,
                keyId: await _activeCustomEncryptionKeyIdProvider?.call(),
              ),
            ];
            for (final candidate in candidates) {
              try {
                plain = await _encryptionService.decryptBytes(
                  bytes,
                  fileId: fileId,
                  metadata: candidate,
                  expectedRole: EncryptionPayloadRole.original,
                  expectedChunkIndex: chunk.index + 1,
                  expectedChunkCount: state.totalChunks,
                );
                encryption = candidate;
                break;
              } on EncryptionException {
                /* Try the existing custom key only. */
              }
            }
            if (plain == null) {
              throw const EncryptionAuthenticationException(
                'The legacy upload key is unavailable.',
              );
            }
          } else {
            plain = await _encryptionService.decryptBytes(
              bytes,
              fileId: fileId,
              metadata: encryption,
              expectedRole: EncryptionPayloadRole.original,
              expectedChunkIndex: chunk.index + 1,
              expectedChunkCount: state.totalChunks,
            );
          }
          await input.setPosition(chunk.index * state.chunkSizeBytes);
          final original = await input.read(plain.length);
          var difference = original.length ^ plain.length;
          for (var i = 0; i < original.length; i++) {
            difference |= original[i] ^ plain[i];
          }
          original.fillRange(0, original.length, 0);
          if (difference != 0) {
            throw const FormatException(
              'The source differs from confirmed legacy chunks.',
            );
          }
        } finally {
          bytes.fillRange(0, bytes.length, 0);
          plain?.fillRange(0, plain.length, 0);
          await _deleteTemporaryPayload(ciphertext);
        }
      }
      return state.copyWith(fileId: fileId, encryption: encryption);
    } finally {
      await input.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }
}
