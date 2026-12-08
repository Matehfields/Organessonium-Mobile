part of 'discord_rest_storage_service.dart';

extension _SharedUploadTransport on DiscordRestStorageService {
  Future<OrganessoniumFile> _uploadSharedFile({
    required File file,
    required String logicalPath,
    required String parentFolderId,
    File? previewFile,
    Future<File?> Function()? prepareThumbnail,
    File? videoPreviewFile,
    VideoPreviewPreparation? prepareVideoPreview,
    UploadTransferRecorder? transferRecorder,
    TransferProgress? onProgress,
    TransferRetryWait? onRetryWait,
    CancelToken? cancelToken,
    bool publishMetadata = true,
    _SmallUploadParticipant? smallUpload,
  }) async {
    TransferManager? internalManager;
    if (transferRecorder is! SharedUploadTransferRecorder) {
      final manager = TransferManager(TransferStateRepository());
      internalManager = manager;
      final id = newStorageId();
      await manager.createUpload(
        transferId: id,
        file: file,
        targetFolderId: parentFolderId,
        logicalPath: logicalPath,
      );
      transferRecorder = manager.uploadRecorder(id);
    }
    final recorder = transferRecorder as SharedUploadTransferRecorder;
    var state = recorder.resumeState;
    if (state == null) {
      throw StateError('A durable shared upload checkpoint is required.');
    }
    final length = await file.length();
    if (length > DiscordLimits.dedicatedThreadThresholdBytes ||
        length != state.sizeBytes) {
      throw const FormatException(
        'The source no longer matches the shared upload allocation.',
      );
    }
    final fileId = state.fileId.isEmpty ? newStorageId() : state.fileId;
    final version = state.versionId.isEmpty ? newStorageId() : state.versionId;
    final encryption = state.encryption ?? await _newUploadEncryptionMetadata();
    onProgress?.call(0, _messages.preparingFile);
    final chunks = _uploadPartCount(length);
    final batchId = state.batchId.isEmpty ? newStorageId() : state.batchId;
    final temp = await Directory(
      p.join(
        (await getTemporaryDirectory()).path,
        'organessonium_shared_${sha256.convert(utf8.encode(version)).toString().substring(0, 24)}',
      ),
    ).create(recursive: true);
    final checksums = await _prepareContentChecksums(
      file,
      EncryptionService.maximumPlaintextLength,
      state,
      transferRecorder,
      temp,
      cancelToken,
    );
    final checksum = checksums?.sha256 ?? await _sourceChecksum(file);
    final staged = checksums == null ? null : await _stagedUploadStamp(file);
    if (state.checksum.isNotEmpty && state.checksum != checksum) {
      throw const FormatException('The upload source changed.');
    }
    await recorder.sharedPrepared(
      fileId: fileId,
      versionId: version,
      encryption: encryption,
    );
    await recorder.payloadPrepared(
      fileId: fileId,
      encryption: encryption,
      payloadLayoutVersion: 3,
      checksum: checksum,
      tempPath: temp.path,
    );
    await transferRecorder!.prepared(
      batchId: batchId,
      totalChunks: chunks,
      chunkSizeBytes: EncryptionService.maximumPlaintextLength,
      checksum: checksum,
    );
    Future<OrganessoniumFile> finishPublished(
      OrganessoniumFile saved,
      PersistentTransferState checkpoint,
    ) async {
      final refs = {
        for (final ref in saved.chunkRefs ?? const <ChunkReference>[])
          ref.index: ref,
      };
      final savedVideo = saved.videoPreviewChunkRefs;
      final pendingVideo = checkpoint.videoPreview480pChunkRefs;
      if (saved.id != fileId ||
          saved.versionId != version ||
          saved.storage != checkpoint.storage ||
          saved.threadId != checkpoint.threadId ||
          saved.sizeBytes != length ||
          saved.encryption != encryption ||
          (checkpoint.checksums != null &&
              saved.checksums != checkpoint.checksums) ||
          checkpoint.uploadedChunks.any(
            (chunk) =>
                refs[chunk.index]?.messageId != chunk.messageId ||
                refs[chunk.index]?.attachmentId != chunk.attachmentId,
          ) ||
          (checkpoint.thumbnailRef != null &&
              checkpoint.thumbnailRef != saved.thumbnailRef) ||
          (pendingVideo != null &&
              (savedVideo == null ||
                  savedVideo.length != pendingVideo.length ||
                  !savedVideo.toSet().containsAll(pendingVideo)))) {
        throw const FormatException('Confirmed metadata changed.');
      }
      final claim = await _shared.claim(saved);
      try {
        await transferRecorder!.metadataUploaded(saved.namesMessageId);
        await _shared.publishFile(saved);
        await internalManager?.complete(
          checkpoint.transferId,
          metadataMessageId: saved.namesMessageId,
        );
      } finally {
        await claim?.close();
      }
      if (await temp.exists()) await temp.delete(recursive: true);
      onProgress?.call(1, _messages.transferDone);
      return saved;
    }

    if (publishMetadata) {
      final metadataId = state.metadataMessageId;
      if (metadataId?.isNotEmpty == true) {
        final saved = await loadEntryDetails(
          namesMessageId: metadataId!,
          parentFolderId: parentFolderId,
        );
        return finishPublished(saved, state);
      }
      // All original checkpoints precede publication. A lost POST reply can
      // leave the same version on Discord without a local metadata message ID.
      if (state.storage?.isShared == true &&
          state.uploadedChunks.length == chunks) {
        final saved = await _findPublishedSharedUpload(
          parentFolderId,
          fileId,
          version,
        );
        if (saved != null) return finishPublished(saved, state);
      }
    }
    final pool = smallUpload != null
        ? await smallUpload.group.reserve(smallUpload, (
            fileId: fileId,
            versionId: version,
            transferId: state.transferId,
            tempPath: temp.path,
          ), cancelToken)
        : await _shared.reserve(
            fileId,
            version,
            transferId: state.transferId,
            tempPath: temp.path,
            storage: state.storage,
            threadId: state.threadId,
            validateRecovery: () async {
              final messages = <String, DiscordMessageDto>{};
              Future<DiscordAttachmentDto> attachment(
                String messageId,
                String attachmentId,
              ) async {
                _throwIfCancelled(cancelToken);
                final message = messages[messageId] ??= await _getMessage(
                  state!.threadId,
                  messageId,
                  cancelToken: cancelToken,
                );
                final matches = message.attachments
                    .where((a) => a.id == attachmentId)
                    .toList();
                if (matches.length != 1) {
                  throw const FormatException(
                    'A confirmed upload attachment is missing.',
                  );
                }
                return matches.single;
              }

              for (final chunk in state!.uploadedChunks) {
                final remote = await attachment(
                  chunk.messageId,
                  chunk.attachmentId,
                );
                if (remote.size != chunk.sizeBytes) {
                  throw const FormatException(
                    'A confirmed upload attachment changed.',
                  );
                }
              }
              if (state.thumbnailRef case final ref?) {
                await attachment(ref.messageId, ref.attachmentId);
              }
              for (final ref
                  in state.videoPreview480pChunkRefs ??
                      const <ChunkReference>[]) {
                await attachment(ref.messageId, ref.attachmentId);
              }
            },
          );
    final storage = StorageLayout.shared(pool.text('storageId'));
    final thread = pool.text('threadId');
    await recorder.storageAssigned(storage: storage, threadId: thread);
    await _shared.pin(thread);
    if (state.storage?.isShared == true) {
      await _shared.loadRecoveryPlans(fileId, version, thread);
    }
    state = recorder.resumeState!;
    if (smallUpload == null) {
      await _shared.reference('upload:${state.transferId}', fileId, [
        {
          'fileId': fileId,
          'versionId': version,
          'threadId': thread,
          'storage': storage.toJson(),
          'attachments': <dynamic>[],
        },
      ]);
    }
    if (publishMetadata && state.metadataMessageId?.isNotEmpty == true) {
      final existing = await loadEntryDetails(
        namesMessageId: state.metadataMessageId!,
        parentFolderId: parentFolderId,
      );
      return finishPublished(existing, state);
    }
    File? video = videoPreviewFile;
    var thumbnailSource = previewFile;
    final generateThumbnail =
        smallUpload != null &&
        thumbnailSource == null &&
        prepareThumbnail != null &&
        state.thumbnailRef == null;
    final generateVideo =
        smallUpload != null &&
        video == null &&
        prepareVideoPreview != null &&
        state.videoPreview480pChunkRefs == null;
    var generationCredit = 0.0;
    if (smallUpload == null &&
        prepareVideoPreview != null &&
        state.videoPreview480pChunkRefs == null &&
        video == null) {
      video = await prepareVideoPreview((value) {
        generationCredit = value.clamp(0, 1) / (chunks * 2 + 6);
        onProgress?.call(generationCredit, _messages.generatingVideoPreview);
      });
    }
    var videoCount = video == null ? 0 : _uploadPartCount(await video.length());
    var totalUnits =
        chunks * 2 +
        (generateThumbnail
            ? 3
            : previewFile == null
            ? 0
            : 2) +
        (generateVideo ? 3 : videoCount * 2) +
        1;
    final units = <String, double>{};
    var floor = generationCredit;
    void progress(String unit, double value, String label) {
      units[unit] = max(units[unit] ?? 0, value.clamp(0, 1));
      floor = max(
        floor,
        generationCredit +
            (1 - generationCredit) *
                units.values.fold<double>(0, (s, v) => s + v) /
                totalUnits,
      );
      onProgress?.call(min(.999999, floor), label);
    }

    final current = state;
    final byteCounter = _UploadByteCounter.forRecorder(transferRecorder);
    final original = <TransferChunkState>[...current.uploadedChunks];
    AttachmentReference? thumbnail = current.thumbnailRef;
    List<ChunkReference>? videoRefs = current.videoPreview480pChunkRefs;
    var success = false;
    Future<List<TransferChunkState>> role(
      File source,
      String role,
      EncryptionPayloadRole cryptoRole,
      int count,
      List<TransferChunkState> confirmed,
      Future<void> Function(TransferChunkState) persist,
    ) async {
      final output = <int, TransferChunkState>{
        for (final c in confirmed) c.index: c,
      };
      final sourceLength = await source.length();
      final sent = cryptoRole == EncryptionPayloadRole.original
          ? byteCounter
          : null;
      Future<void> send(int index) async {
        _throwIfCancelled(cancelToken);
        final unit = '$role/$index';
        var known = output[index];
        if (smallUpload == null) {
          known ??= await _shared.batcher.recover(
            thread,
            fileId,
            version,
            role,
            index,
          );
        }
        if (known != null) {
          final expected = min(
            EncryptionService.maximumPlaintextLength,
            max(
              0,
              sourceLength - index * EncryptionService.maximumPlaintextLength,
            ),
          );
          if (known.sizeBytes !=
              expected + EncryptionService.minimumEnvelopeLength) {
            throw const FormatException('Confirmed chunk size changed.');
          }
          await persist(known);
          output[index] = known;
          sent?.record(index, expected, force: true);
          progress('$unit/prepare', 1, '');
          progress('$unit/send', 1, '');
          return;
        }
        final logical = min(
          EncryptionService.maximumPlaintextLength,
          max(
            0,
            sourceLength - index * EncryptionService.maximumPlaintextLength,
          ),
        );
        final encrypted = File(p.join(temp.path, '${newStorageId()}.bin'));
        final groupedOriginal = cryptoRole == EncryptionPayloadRole.original
            ? smallUpload
            : null;
        final releasePrepared = groupedOriginal == null
            ? await _shared.batcher.acquirePrepared(cancelToken)
            : () {};
        final int encryptedSize;
        try {
          await _serializeUploadPayloadPreparation(
            () => _encryptionService.encryptFileRange(
              source: source,
              destination: encrypted,
              offset: index * EncryptionService.maximumPlaintextLength,
              length: logical,
              fileId: fileId,
              metadata: encryption,
              role: cryptoRole,
              chunkIndex: index + 1,
              chunkCount: count,
              expectedPlaintextSha256:
                  cryptoRole == EncryptionPayloadRole.original
                  ? checksums?.chunks[index]
                  : null,
            ),
            cancelToken: cancelToken,
          );
          _throwIfCancelled(cancelToken);
          encryptedSize = await encrypted.length();
        } catch (_) {
          await _deleteTemporaryPayload(encrypted);
          releasePrepared();
          rethrow;
        }
        progress('$unit/prepare', 1, _messages.uploadingFile);
        final part = _SharedPart(
          thread: thread,
          fileId: fileId,
          versionId: version,
          role: role,
          index: index,
          count: count,
          file: encrypted,
          logicalSize: logical,
          size: encryptedSize,
          releasePrepared: releasePrepared,
          mayPrepareNext: index + 1 < count,
          cancelToken: cancelToken,
          smallUpload: smallUpload,
          retryWait: onRetryWait,
          progress: (fraction, bytes) {
            sent?.record(index, bytes);
            progress('$unit/send', fraction, _messages.uploadingFile);
          },
          confirm: (c) async {
            await persist(c);
            output[c.index] = c;
            sent?.record(index, logical, force: true);
            progress('$unit/send', 1, _messages.uploadingFile);
          },
        );
        try {
          await _shared.batcher.submit(part);
        } finally {
          releasePrepared();
          await _deleteTemporaryPayload(encrypted);
        }
      }

      var next = 0;
      (Object, StackTrace)? failure;
      await Future.wait(
        List.generate(min(count, _uploadPayloadSlots.maxConcurrent), (_) async {
          while (failure == null && next < count) {
            try {
              await send(next++);
            } catch (error, stack) {
              failure ??= (error, stack);
            }
          }
        }),
      );
      if (failure case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
      return [for (var i = 0; i < count; i++) output[i]!];
    }

    try {
      await _shared.withThread(thread, () async {
        Future<void> sendOriginal() async {
          final parts = await role(
            file,
            'original',
            EncryptionPayloadRole.original,
            chunks,
            original,
            (c) async => recorder.chunksUploaded([c]),
          );
          original
            ..clear()
            ..addAll(parts);
        }

        if (smallUpload != null) {
          await sendOriginal();
          _throwIfCancelled(cancelToken);
          if (generateThumbnail) {
            final label = _messages.generatingThumbnail;
            progress('thumbnail/generate', 0, label);
            thumbnailSource = await prepareThumbnail();
            progress('thumbnail/generate', 1, label);
          }
          if (generateVideo) {
            final label = _messages.generatingVideoPreview;
            video = await prepareVideoPreview(
              (v) => progress('video/generate', v, label),
            );
            final generated = video;
            videoCount = generated == null
                ? 0
                : _uploadPartCount(await generated.length());
            if (videoCount > 1) totalUnits += (videoCount - 1) * 2;
            progress('video/generate', 1, label);
          }
          _throwIfCancelled(cancelToken);
        }
        final thumbnailFile = thumbnailSource;
        final videoFile = video;
        final tasks = <Future<void>>[
          if (smallUpload == null) sendOriginal(),
          if (thumbnailFile != null && thumbnail == null)
            role(
              thumbnailFile,
              'preview',
              EncryptionPayloadRole.preview,
              1,
              const [],
              (c) async {
                thumbnail = AttachmentReference(
                  messageId: c.messageId,
                  attachmentId: c.attachmentId,
                );
                await recorder.thumbnailReferenceUploaded(thumbnail!);
              },
            ).then<void>((_) {}),
          if (videoFile != null && videoRefs == null)
            role(
              videoFile,
              'video480p',
              EncryptionPayloadRole.videoPreview,
              videoCount,
              const [],
              (c) async {},
            ).then((v) async {
              videoRefs = [
                for (final c in v)
                  ChunkReference(
                    index: c.index,
                    messageId: c.messageId,
                    attachmentId: c.attachmentId,
                  ),
              ];
              await recorder.videoPreviewUploaded(
                chunkRefs: videoRefs!,
                sizeBytes: await videoFile.length(),
              );
            }),
        ];
        await Future.wait(tasks);
      });
      _throwIfCancelled(cancelToken);
      if (!await _uploadSourceUnchanged(file, checksum, staged)) {
        throw const FormatException(
          'The source changed; metadata was not published.',
        );
      }
      final now = DateTime.now().toUtc();
      final finishedVideo = video;
      final uploaded = OrganessoniumFile(
        id: fileId,
        versionId: version,
        name: PathRules.cleanFileName(p.basename(file.path)),
        threadId: thread,
        namesMessageId: '',
        path: PathRules.normalize(logicalPath),
        parentFolderId: parentFolderId,
        type: OrganessoniumEntryType.file,
        sizeBytes: length,
        uploadedAt: now,
        versionUploadedAt: now,
        modifiedAt: now,
        mimeType: lookupMimeType(file.path) ?? 'application/octet-stream',
        chunkCount: chunks,
        batchId: batchId,
        chunkRefs: [
          for (final c in original)
            ChunkReference(
              index: c.index,
              messageId: c.messageId,
              attachmentId: c.attachmentId,
            ),
        ],
        storage: storage,
        thumbnailRef: thumbnail,
        checksums: checksums,
        previewMessageId: thumbnail?.messageId ?? '',
        videoPreviewChunkRefs: videoRefs,
        videoPreviewMessageId: videoRefs?.first.messageId ?? '',
        videoPreviewSizeBytes: finishedVideo == null
            ? current.videoPreviewSizeBytes
            : await finishedVideo.length(),
        encryption: encryption,
        status: OrganessoniumFileStatus.available,
      );
      if (!publishMetadata) {
        success = true;
        return uploaded;
      }
      onProgress?.call(.999, _messages.finalizingUpload);
      // A new batch only has unpublished file IDs. Its reservation already
      // protects the payloads through the first metadata publication.
      final claim = smallUpload == null ? await _shared.claim(uploaded) : null;
      try {
        final saved = await UploadDiagnostics.measure(
          UploadStage.publication,
          () async {
            final entry = await _addFolderEntry(
              uploaded,
              transferRecorder: transferRecorder,
              cancelToken: cancelToken,
            );
            await _shared.publishFile(
              entry,
              confirmedUpload: current,
              releaseUploadReference: smallUpload == null,
            );
            return entry;
          },
        );
        await internalManager?.complete(
          state.transferId,
          metadataMessageId: saved.namesMessageId,
        );
        success = true;
        onProgress?.call(1, _messages.transferDone);
        return saved;
      } finally {
        await claim?.close();
      }
    } catch (error) {
      await _shared.batcher.settle(fileId, version, error);
      rethrow;
    } finally {
      onRetryWait?.call(null);
      final allocation = await _shared.local.read(
        _shared.account,
        _shared.allocationKey(version),
      );
      if (allocation != null) {
        await _shared.local.write(
          _shared.account,
          _shared.allocationKey(version),
          {...allocation, 'active': false},
        );
      }
      if (success && await temp.exists()) {
        await temp.delete(recursive: true);
      }
      // Unknown POSTs keep the encrypted bytes and plan until reconciliation.
    }
  }

  Future<OrganessoniumFile?> _findPublishedSharedUpload(
    String folderId,
    String fileId,
    String version,
  ) async {
    final thread = _folderThreadId(await _indexForFolder(folderId), folderId);
    OrganessoniumFile? found;
    await for (final message in _shared.allMessages(thread)) {
      if (!message.authorIsBot) continue;
      final document = await _shared.json(message);
      if (document?['entryType'] != 'file' || document?['fileId'] != fileId) {
        continue;
      }
      if (found != null || document!['versionId'] != version) {
        throw const FormatException(
          'A conflicting version is already published.',
        );
      }
      found = _metadataService
          .parseMap(document)
          .toOrganessoniumFile(metadataMessageId: message.id);
    }
    return found;
  }
}
