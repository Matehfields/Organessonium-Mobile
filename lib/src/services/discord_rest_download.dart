part of 'discord_rest_storage_service.dart';

extension _DiscordDownloadLookup on DiscordRestStorageService {
  _DownloadPartReader _readDownloadParts(OrganessoniumFile file) {
    final refs = file.chunkRefs;
    final List<TransferChunkState> chunks;
    if (refs != null) {
      chunks = [
        for (final ref in ChunkReference.validate(
          refs,
          legacyMessages: file.chunkMessageIds,
          totalChunks: file.chunkCount > 0 ? file.chunkCount : null,
        ))
          TransferChunkState(
            index: ref.index,
            messageId: ref.messageId,
            attachmentId: ref.attachmentId,
          ),
      ];
    } else {
      final ids = [
        for (final id in file.chunkMessageIds)
          if (id.trim().isNotEmpty) id.trim(),
      ];
      if (ids.isEmpty ||
          ids.toSet().length != ids.length ||
          (file.chunkCount > 0 && file.chunkCount != ids.length)) {
        throw const FormatException(
          'Legacy metadata has incomplete chunk references.',
        );
      }
      chunks = [
        for (final (index, id) in ids.indexed)
          TransferChunkState(index: index, messageId: id),
      ];
    }
    if (file.chunkCount > 0 && file.chunkCount != chunks.length) {
      throw const FormatException(
        'The attachment count differs from the metadata.',
      );
    }
    file.checksums?.validate(file.sizeBytes, chunkCount: chunks.length);
    DownloadDiagnostics.setChunkCount(chunks.length);
    return _DownloadPartReader(this, file, chunks);
  }

  _Part _referencedPart(ChunkReference ref, DiscordMessageDto message) {
    final matching = message.attachments
        .where((a) => a.id == ref.attachmentId)
        .toList();
    if (matching.length != 1 ||
        matching.single.url.trim().isEmpty ||
        !matching.single.hasReportedSize ||
        matching.single.size < 0) {
      throw const FormatException(
        'The referenced Discord attachment is missing or invalid.',
      );
    }
    final a = matching.single;
    return _Part(
      index: ref.index,
      messageId: ref.messageId,
      attachmentId: ref.attachmentId,
      url: a.url,
      proxyUrl: a.proxyUrl,
      name: a.fileName,
      size: a.size,
    );
  }

  Future<Map<String, DiscordMessageDto>> _resolvePayloadMessages(
    String threadId,
    Set<String> ids, {
    CancelToken? cancelToken,
    bool allowMissing = false,
    void Function(double)? onLookupProgress,
  }) => DownloadDiagnostics.stage(DownloadStage.chunkMessage, () async {
    final messages = <String, DiscordMessageDto>{};
    final ordered = ids.toList(growable: false);
    var cursor = 0;
    var checked = 0;
    var stopped = false;

    Future<void> read() async {
      while (!stopped && cursor < ordered.length) {
        final id = ordered[cursor++];
        try {
          _throwIfCancelled(cancelToken);
          try {
            messages[id] = await _payloadMessageCached(
              threadId,
              id,
              cancelToken: cancelToken,
            );
          } on DiscordRestException catch (error) {
            if (!allowMissing || error.statusCode != 404) rethrow;
          }
          onLookupProgress?.call(++checked / ordered.length);
        } catch (_) {
          stopped = true;
          rethrow;
        }
      }
    }

    await Future.wait([
      for (
        var i = 0;
        i < min(ordered.length, _payloadLookupGate.maxConcurrent);
        i++
      )
        read(),
    ]);
    return messages;
  });
}

/// Resolves signed attachment URLs only when a download slot needs them.
class _DownloadPartReader {
  _DownloadPartReader(this.api, this.file, this.chunks);

  final DiscordRestStorageService api;
  final OrganessoniumFile file;
  final List<TransferChunkState> chunks;
  Future<Map<String, DiscordMessageDto>>? _legacyFallback;

  int get length => chunks.length;

  Future<_Part> read(int index, CancelToken? token) async {
    final chunk = chunks[index];
    final legacy = chunk.attachmentId.isEmpty;
    final DiscordMessageDto message;
    try {
      message = await DownloadDiagnostics.stage(
        DownloadStage.chunkMessage,
        () => api._payloadMessageCached(
          file.threadId,
          chunk.messageId,
          cancelToken: token,
        ),
      );
    } on DiscordRestException catch (error) {
      if (!legacy || error.statusCode != 404) rethrow;
      return _validate(
        _legacyPart(chunk, await _findLegacy(chunk.messageId, token)),
      );
    }
    return _validate(
      legacy
          ? _legacyPart(chunk, message)
          : api._referencedPart(
              ChunkReference(
                index: index,
                messageId: chunk.messageId,
                attachmentId: chunk.attachmentId,
              ),
              message,
            ),
    );
  }

  _Part _validate(_Part part) {
    final overhead = file.encryption.isLegacy
        ? 0
        : EncryptionService.minimumEnvelopeLength;
    if (part.size < overhead) {
      throw const FormatException('An encrypted attachment size is invalid.');
    }
    final manifest = file.checksums;
    if (manifest != null &&
        part.size - overhead !=
            manifest.chunkLength(part.index, file.sizeBytes)) {
      throw const FormatException(
        'Content checksums do not match the attachment sizes.',
      );
    }
    return part;
  }

  _Part _legacyPart(TransferChunkState chunk, DiscordMessageDto? message) {
    if (message == null || message.attachments.length != 1) {
      throw const FormatException(
        'A legacy chunk does not have a single attachment.',
      );
    }
    final a = message.attachments.single;
    if (a.id.trim().isEmpty ||
        !a.hasReportedSize ||
        a.size < 0 ||
        (a.url.trim().isEmpty && a.proxyUrl.trim().isEmpty)) {
      throw const FormatException('The legacy attachment is invalid.');
    }
    return _Part(
      index: chunk.index,
      messageId: chunk.messageId,
      attachmentId: a.id,
      url: a.url,
      proxyUrl: a.proxyUrl,
      name: a.fileName,
      size: a.size,
    );
  }

  Future<DiscordMessageDto?> _findLegacy(String id, CancelToken? token) async {
    final task = _legacyFallback ??= _listLegacyMessages(token);
    try {
      return (await task)[id];
    } catch (_) {
      if (identical(_legacyFallback, task)) _legacyFallback = null;
      rethrow;
    }
  }

  Future<Map<String, DiscordMessageDto>> _listLegacyMessages(
    CancelToken? token,
  ) {
    DownloadDiagnostics.recordLegacy404Fallback();
    api._debugLog.recordDownloadListingFallback(1);
    final wanted = chunks.map((chunk) => chunk.messageId).toSet();
    return DownloadDiagnostics.stage(DownloadStage.channelListing, () async {
      final found = <String, DiscordMessageDto>{};
      String? before;
      for (var i = 0; i < 5 && wanted.isNotEmpty; i++) {
        final page = await api._getMessagePage(
          file.threadId,
          before: before,
          decodeContent: false,
          cancelToken: token,
        );
        for (final message in page) {
          if (wanted.remove(message.id)) found[message.id] = message;
        }
        if (page.length < DiscordLimits.messagesPerPage ||
            page.last.id.isEmpty ||
            page.last.id == before) {
          break;
        }
        before = page.last.id;
      }
      return found;
    });
  }
}
