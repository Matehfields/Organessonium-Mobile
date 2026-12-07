part of 'discord_rest_storage_service.dart';

class _SharedPart {
  _SharedPart({
    required this.thread,
    required this.fileId,
    required this.versionId,
    required this.role,
    required this.index,
    required this.count,
    required this.file,
    required this.logicalSize,
    required this.size,
    required this.confirm,
    required this.releasePrepared,
    required this.mayPrepareNext,
    this.cancelToken,
    this.progress,
    this.retryWait,
    this.smallUpload,
  });
  final String thread, fileId, versionId, role;
  final int index, count, logicalSize, size;
  final File file;
  final Future<void> Function(TransferChunkState) confirm;
  final void Function() releasePrepared;
  final bool mayPrepareNext;
  final CancelToken? cancelToken;
  final void Function(double fraction, int bytes)? progress;
  final TransferRetryWait? retryWait;
  final _SmallUploadParticipant? smallUpload;
  final done = Completer<TransferChunkState>();
  late final Duration queuedAt;
  Map<String, dynamic> toPlan() => {
    'fileId': fileId,
    'versionId': versionId,
    'role': role,
    'index': index,
    'count': count,
    'filename': p.basename(file.path),
    'sizeBytes': size,
  };
}

/// One scheduler for original chunks, thumbnails and 480p, across logical files.
/// Ciphertext is streamed from bounded temporary files.
class _SharedPayloadBatcher {
  _SharedPayloadBatcher(this.manager);
  final _SharedStorage manager;
  final _pending = <_SharedPart>[];
  final _inFlight = <_SharedPart>{};
  final _clock = Stopwatch()..start();
  static const _tailWait = Duration(milliseconds: 50);
  static const _batchWait = Duration(milliseconds: 250);
  Timer? _timer;
  int _batchSize = 2;
  int producers = 0;
  final _recoveries = <String, Future<Map<String, dynamic>?>>{};

  void producerStarted() {
    producers++;
    _schedule();
  }

  Future<void Function()> acquirePrepared(CancelToken? token) async {
    _batchSize = await manager.api._mobileBatchSize(3);
    return manager.api._uploadPayloadSlots.acquire(cancelToken: token);
  }

  Future<void> settle(String fileId, String versionId, Object error) async {
    final queued = _pending
        .where((p) => p.fileId == fileId && p.versionId == versionId)
        .toList();
    for (final part in queued) {
      _pending.remove(part);
      part.releasePrepared();
      if (!part.done.isCompleted) {
        part.done.completeError(error);
      }
    }
    final active = _inFlight
        .where((p) => p.fileId == fileId && p.versionId == versionId)
        .toList();
    await Future.wait(
      active.map(
        (p) => p.done.future.then<void>((_) {}, onError: (Object _) {}),
      ),
    );
    _schedule(immediate: true);
  }

  void producerFinished() {
    if (producers > 0) {
      producers--;
    }
    _schedule(immediate: producers == 0);
  }

  Future<TransferChunkState> submit(_SharedPart part) async {
    if (part.cancelToken?.isCancelled == true) {
      throw part.cancelToken!.cancelError!;
    }
    if (part.size > DiscordLimits.attachmentBytes ||
        part.size < EncryptionService.minimumEnvelopeLength) {
      throw const FormatException(
        'Encrypted attachment exceeds the individual Discord limit.',
      );
    }
    // Every pending or active part owns an admission slot taken before encryption.
    part.queuedAt = _clock.elapsed;
    _pending.add(part);
    if (part.role == 'original' && part.smallUpload != null) {
      part.smallUpload!.submitted = true;
    }
    _schedule();
    return part.done.future;
  }

  void _schedule({bool immediate = false}) {
    void drain() => unawaited(
      runZoned(_drain, zoneValues: {_SharedStorage.cancellationZone: null}),
    );
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return;

    final first = _pending.where(_ready).firstOrNull;
    if (first == null) return;
    final sameThread = _pending.where((p) => _sameBatch(p, first)).toList();
    final limit = _limit(first);
    final fitting = DiscordLimits.attachmentsThatFit(
      sameThread.map((part) => part.size),
      limit,
    );
    final coalescing = producers > 1 || sameThread.any((p) => p.mayPrepareNext);
    final wait = coalescing ? _batchWait : _tailWait;
    final remaining = wait - (_clock.elapsed - first.queuedAt);
    if (immediate ||
        (first.smallUpload != null && first.role == 'original') ||
        (first.count > 1 &&
            first.size > DiscordLimits.batchedAttachmentBytes ~/ 2) ||
        fitting >= limit ||
        fitting < sameThread.length ||
        remaining <= Duration.zero) {
      drain();
      return;
    }
    _timer = Timer(remaining, () {
      _timer = null;
      drain();
    });
  }

  bool _ready(_SharedPart part) => part.smallUpload?.group.ready ?? true;

  bool _sameBatch(_SharedPart part, _SharedPart first) =>
      part.thread == first.thread &&
      identical(part.smallUpload?.group, first.smallUpload?.group);

  int _limit(_SharedPart part) => part.smallUpload == null
      ? _batchSize
      : min(
          DiscordLimits.attachmentsPerMessage,
          manager.api._attachmentBatchLimit,
        );

  Future<void> _drain() async {
    for (final part
        in _pending.where((p) => p.cancelToken?.isCancelled == true).toList()) {
      _pending.remove(part);
      part.releasePrepared();
      part.done.completeError(part.cancelToken!.cancelError!);
    }
    final first = _pending.where(_ready).firstOrNull;
    if (first == null) return;
    final candidates = _pending.where((p) => _sameBatch(p, first)).toList();
    final limit = _limit(first);
    final fitting = DiscordLimits.attachmentsThatFit(
      candidates.map((part) => part.size),
      limit,
    );
    final batch = candidates.take(max(1, fitting)).toList();
    for (final part in batch) {
      _pending.remove(part);
      _inFlight.add(part);
    }
    _schedule();
    try {
      if (fitting == 0) {
        throw const FormatException(
          'The encrypted part does not fit in a request.',
        );
      }
      UploadDiagnostics.event(
        batch.length == limit
            ? UploadEvent.batchFull
            : UploadEvent.batchPartial,
        count: batch.length,
        elapsedUs: (_clock.elapsed - batch.first.queuedAt).inMicroseconds,
      );
      await _send(batch);
    } catch (error, stack) {
      for (final part in batch) {
        if (!part.done.isCompleted) {
          part.releasePrepared();
          part.done.completeError(
            part.cancelToken?.isCancelled == true
                ? part.cancelToken!.cancelError!
                : error,
            stack,
          );
        }
      }
    } finally {
      _inFlight.removeAll(batch);
      _schedule();
    }
  }

  Future<T> _underWriter<T>(UploadStage stage, Future<T> Function() action) {
    final wait = UploadDiagnostics.enabled ? (Stopwatch()..start()) : null;
    return manager.locked(() {
      UploadDiagnostics.event(
        UploadEvent.writerAcquired,
        elapsedUs: wait?.elapsedMicroseconds,
      );
      return UploadDiagnostics.measure(stage, action);
    });
  }

  Future<void> _send(List<_SharedPart> parts) async {
    final api = manager.api;
    final id = newStorageId();
    final plan = <String, dynamic>{
      'entryType': 'storageBatchPlan',
      'batchId': id,
      'threadId': parts.first.thread,
      'parts': [for (final part in parts) part.toPlan()],
    };
    await _underWriter(UploadStage.plan, () async {
      final group = parts.first.smallUpload?.group;
      final fresh = group == null
          ? await manager.refreshBatchCatalog(parts.first.thread)
          : await manager.freshCatalog(await group._allocation.future);
      if (fresh.text('threadId') != parts.first.thread) {
        throw const FormatException('The payload batch changed threads.');
      }
      for (final part in parts) {
        final member = (fresh.json['members'] as List)
            .cast<Map>()
            .where((m) => m['fileId'] == part.fileId)
            .firstOrNull;
        if (member == null ||
            !(member['pendingVersions'] as List).contains(part.versionId) ||
            manager.view.fenced(part.fileId)) {
          throw StateError('The shared upload reservation is no longer valid.');
        }
      }
      await manager.local.write(manager.account, 'batch_$id', {
        'plan': plan,
        'posted': false,
        'paths': [for (final part in parts) part.file.path],
      });
      await manager.write(plan);
    });
    final groupCancel = CancelToken();
    for (final part in parts) {
      unawaited(
        part.cancelToken?.whenCancel.then((_) {
          if (parts.every((p) => p.cancelToken?.isCancelled == true)) {
            groupCancel.cancel('All batch participants cancelled');
          }
        }),
      );
    }
    final content = await api._encodeRemoteContent(
      jsonEncode({
        'schemaVersion': 1,
        'entryType': 'payloadReference',
        'content': 'shared:v2 batch:$id',
      }),
    );
    await manager.local.write(manager.account, 'batch_$id', {
      'plan': plan,
      'posted': true,
      'paths': [for (final part in parts) part.file.path],
    });
    late final DiscordMessageDto message;
    try {
      message = await UploadDiagnostics.measure(
        UploadStage.payloadPost,
        () => manager.withThread(parts.first.thread, () async {
          var payloadStarted = false;
          final sizes = [for (final part in parts) part.size];
          Future<Response<Map<String, dynamic>>> send() =>
              api._request<Map<String, dynamic>>(
                () async {
                  final form = FormData();
                  form.fields.add(
                    MapEntry(
                      'payload_json',
                      jsonEncode({
                        'content': content,
                        'allowed_mentions': {'parse': <String>[]},
                        'attachments': [
                          for (var i = 0; i < parts.length; i++)
                            {
                              'id': '$i',
                              'filename': p.basename(parts[i].file.path),
                            },
                        ],
                      }),
                    ),
                  );
                  for (var i = 0; i < parts.length; i++) {
                    form.files.add(
                      MapEntry(
                        'files[$i]',
                        await MultipartFile.fromFile(
                          parts[i].file.path,
                          filename: p.basename(parts[i].file.path),
                          contentType: DioMediaType(
                            'application',
                            'octet-stream',
                          ),
                        ),
                      ),
                    );
                  }
                  return api._dio.post<Map<String, dynamic>>(
                    'channels/${parts.first.thread}/messages',
                    data: form,
                    options: Options(
                      extra: {DiscordRateLimiter.payloadUploadKey: true},
                    ),
                    cancelToken: groupCancel,
                    onSendProgress: (sent, total) {
                      if (!payloadStarted && sent > 0) {
                        payloadStarted = true;
                        UploadDiagnostics.event(UploadEvent.payloadStarted);
                      }
                      final fraction = api._sendProgress(sent, total);
                      for (final (i, bytes) in _sentAttachmentBytes(
                        sizes,
                        sent,
                        total,
                      ).indexed) {
                        parts[i].progress?.call(fraction, bytes);
                      }
                    },
                  );
                },
                cancelToken: groupCancel,
                retryTransient: false,
                onRetryWait: (reason, delay) {
                  for (final part in parts) {
                    part.retryWait?.call(
                      delay > Duration.zero ? DateTime.now().add(delay) : null,
                    );
                  }
                },
              );
          try {
            final response = await send();
            return api._payloadMessage(response.data ?? {});
          } on DiscordRestException catch (error) {
            // A definitive archived-thread rejection did not create a message.
            final data = error.responseData;
            if (error.statusCode != 400 ||
                data is! Map ||
                data['code'] != 50083) {
              rethrow;
            }
            await manager.checkWritableThread(parts.first.thread);
            final response = await send();
            return api._payloadMessage(response.data ?? {});
          }
        }),
      );
    } on DiscordRestException catch (error) {
      if (api._isBatchCapacityError(error) && parts.length > 1) {
        await manager.local.write(manager.account, 'batch_$id', {
          'plan': plan,
          'posted': false,
          'rejected': true,
        });
        api._attachmentBatchLimit = min(
          api._attachmentBatchLimit,
          max(1, parts.length ~/ 2),
        );
        final retrySize = api._attachmentBatchLimit;
        for (var start = 0; start < parts.length; start += retrySize) {
          await _send(
            parts.sublist(start, min(parts.length, start + retrySize)),
          );
        }
        return;
      }
      if (error.statusCode != null &&
          error.statusCode! >= 400 &&
          error.statusCode! < 500 &&
          error.statusCode != 408) {
        await manager.local.write(manager.account, 'batch_$id', {
          'plan': plan,
          'posted': false,
          'rejected': true,
        });
      }
      rethrow;
    }
    final confirmed = api._validateBatchResponse(message, [
      for (final part in parts)
        _PreparedAttachment(part.index, part.file, part.logicalSize, part.size),
    ]);
    // Durable receipt precedes ALL logical checkpoints, including cancellations.
    await _underWriter(
      UploadStage.receipt,
      () => manager.write({
        'entryType': 'storageBatchReceipt',
        'batchId': id,
        'threadId': parts.first.thread,
        'messageId': message.id,
        'attachments': [
          for (var i = 0; i < parts.length; i++)
            {
              'filename': p.basename(parts[i].file.path),
              'attachmentId': confirmed[i].attachmentId,
              'sizeBytes': parts[i].size,
            },
        ],
      }),
    );
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      try {
        await UploadDiagnostics.measure(
          UploadStage.checkpoint,
          () => part.confirm(confirmed[i]),
        );
        await api._deleteTemporaryPayload(part.file);
        part.releasePrepared();
        part.done.complete(confirmed[i]);
      } catch (e, s) {
        part.releasePrepared();
        part.done.completeError(e, s);
      }
    }
    await manager.local.remove(manager.account, 'batch_$id');
  }

  Future<TransferChunkState?> recover(
    String thread,
    String fileId,
    String version,
    String role,
    int index,
  ) async {
    final plans = manager.view.plans.values.where(
      (r) =>
          r.json['threadId'] == thread &&
          (r.json['parts'] as List).any(
            (p) =>
                p['fileId'] == fileId &&
                p['versionId'] == version &&
                p['role'] == role &&
                p['index'] == index,
          ),
    );
    final matches = <TransferChunkState>[];
    for (final plan in plans) {
      final id = plan.text('batchId');
      final task = _recoveries[id] ??= _recoverBatch(plan);
      Map<String, dynamic>? receipt;
      try {
        receipt = await task;
      } finally {
        if (identical(_recoveries[id], task)) {
          _recoveries.remove(id);
        }
      }
      if (receipt == null) {
        continue;
      }
      final part = (plan.json['parts'] as List).cast<Map>().singleWhere(
        (p) =>
            p['fileId'] == fileId &&
            p['versionId'] == version &&
            p['role'] == role &&
            p['index'] == index,
      );
      final a = (receipt['attachments'] as List).cast<Map>().singleWhere(
        (a) => a['filename'] == part['filename'],
      );
      matches.add(
        TransferChunkState(
          index: index,
          messageId: receipt['messageId'],
          attachmentId: a['attachmentId'],
          sizeBytes: a['sizeBytes'],
          logicalSizeBytes:
              (a['sizeBytes'] as int) - EncryptionService.minimumEnvelopeLength,
        ),
      );
    }
    if (matches.length > 1) {
      throw const FormatException('Ambiguous confirmed payload plans.');
    }
    return matches.firstOrNull;
  }

  Future<Map<String, dynamic>?> _recoverBatch(SharedStorageRecord plan) async {
    final id = plan.text('batchId');
    final known = manager.view.receipts[id];
    if (known != null) {
      return _validateReceipt(plan.json, known.json);
    }
    final intent = await manager.local.read(manager.account, 'batch_$id');
    if (intent != null && intent['posted'] == false) {
      return null;
    }
    final found = <DiscordMessageDto>[];
    await for (final message in manager.allMessages(plan.text('threadId'))) {
      if (message.content == 'shared:v2 batch:$id') {
        found.add(message);
      }
    }
    if (found.isEmpty) {
      return null;
    }
    if (found.length != 1) {
      throw StateError(
        'Batch result is uncertain. The confirmed data was preserved for recovery.',
      );
    }
    final parts = plan.json['parts'] as List;
    final message = found.single;
    final attachments = <Map<String, dynamic>>[];
    if (message.attachments.length != parts.length) {
      throw const FormatException('Incomplete recovered batch.');
    }
    for (final part in parts) {
      final a = message.attachments
          .where(
            (a) =>
                a.fileName == part['filename'] && a.size == part['sizeBytes'],
          )
          .single;
      attachments.add({
        'filename': a.fileName,
        'attachmentId': a.id,
        'sizeBytes': a.size,
      });
    }
    final receipt = <String, dynamic>{
      'entryType': 'storageBatchReceipt',
      'batchId': id,
      'threadId': plan.text('threadId'),
      'messageId': message.id,
      'attachments': attachments,
    };
    _validateReceipt(plan.json, receipt);
    final saved = await manager.locked(() => manager.write(receipt));
    manager.view.receipts[id] = saved;
    await manager.local.remove(manager.account, 'batch_$id');
    return receipt;
  }

  Map<String, dynamic> _validateReceipt(
    Map<String, dynamic> plan,
    Map<String, dynamic> receipt,
  ) {
    final parts = plan['parts'] as List,
        attachments = receipt['attachments'] as List;
    if (plan['threadId'] != receipt['threadId'] ||
        parts.length != attachments.length ||
        attachments.map((a) => a['attachmentId']).toSet().length !=
            attachments.length ||
        parts.any(
          (p) =>
              attachments
                  .where(
                    (a) =>
                        a['filename'] == p['filename'] &&
                        a['sizeBytes'] == p['sizeBytes'],
                  )
                  .length !=
              1,
        )) {
      throw const FormatException(
        'Batch receipt does not match the complete upload plan.',
      );
    }
    return receipt;
  }
}
