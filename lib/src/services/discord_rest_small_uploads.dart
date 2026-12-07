part of 'discord_rest_storage_service.dart';

/// A bounded wave of new, single-attachment files. A wave occupies one upload
/// slot once at least two local sources are ready to share a payload.
extension SmallFileUploadTransport on DiscordRestStorageService {
  Future<void> withSmallFileBatch(
    List<Future<void> Function()> jobs, {
    TransferConcurrencyGate? concurrency,
    required Duration slotWait,
    CancelToken? cancelToken,
  }) async {
    final group = _SmallUploadGroup(
      _shared,
      jobs.length,
      concurrency,
      slotWait,
    );
    cancelToken?.whenCancel.then((error) => group._cancel.cancel(error.error));
    try {
      await Future.wait([
        for (var index = 0; index < jobs.length; index++)
          runZoned(
            () async {
              try {
                await jobs[index]();
              } finally {
                group.finish(group.participants[index]);
              }
            },
            zoneValues: {
              _SmallUploadParticipant.zoneKey: group.participants[index],
            },
          ),
      ]);
    } finally {
      group.close();
    }
  }

  Future<bool> joinSmallFileBatch({
    required File file,
    required UploadTransferRecorder? recorder,
    required bool publishMetadata,
    CancelToken? cancelToken,
  }) async {
    final participant = _SmallUploadParticipant.current;
    if (participant == null || participant.group.manager != _shared)
      return false;
    final state = recorder is SharedUploadTransferRecorder
        ? (recorder as SharedUploadTransferRecorder).resumeState
        : null;
    final eligible =
        publishMetadata &&
        state != null &&
        state.payloadLayoutVersion == 2 &&
        state.replacementMetadata == null &&
        state.batchId.isEmpty &&
        state.fileId.isEmpty &&
        state.threadId.isEmpty &&
        state.uploadedChunks.isEmpty &&
        await file.length() <= smallFileBatchMaxBytes;
    return participant.group.offer(participant, eligible, cancelToken);
  }
}

/// Two files at this limit fit in one multipart, including their envelopes.
const smallFileBatchMaxBytes =
    DiscordLimits.batchedAttachmentBytes ~/ 2 -
    EncryptionService.minimumEnvelopeLength;

class _SmallUploadParticipant {
  _SmallUploadParticipant(this.group);
  static final zoneKey = Object();
  static _SmallUploadParticipant? get current =>
      Zone.current[zoneKey] as _SmallUploadParticipant?;

  final _SmallUploadGroup group;
  bool offered = false;
  bool eligible = false;
  bool selected = false;
  bool finished = false;
  bool submitted = false;
  _SmallUploadReservation? reservation;
}

typedef _SmallUploadReservation = ({
  String fileId,
  String versionId,
  String transferId,
  String tempPath,
});

class _SmallUploadGroup {
  _SmallUploadGroup(this.manager, int count, this.concurrency, this.slotWait) {
    participants = List.generate(count, (_) => _SmallUploadParticipant(this));
  }

  final _SharedStorage manager;
  final TransferConcurrencyGate? concurrency;
  final Duration slotWait;
  late final List<_SmallUploadParticipant> participants;
  final _admission = Completer<void>();
  final _allocation = Completer<SharedStorageRecord>();
  final _cancel = CancelToken();
  Timer? _offerTimer;
  void Function()? _release;
  bool _admitting = false;
  bool _allocating = false;

  bool get ready => participants.every(
    (item) => !item.selected || item.finished || item.submitted,
  );

  Future<bool> offer(
    _SmallUploadParticipant item,
    bool eligible,
    CancelToken? token,
  ) async {
    item.offered = true;
    if (_admitting) return false;
    item.eligible = eligible;
    if (eligible) {
      _offerTimer ??= Timer(const Duration(seconds: 2), _startAdmission);
    }
    if (participants.every((p) => p.offered || p.finished)) _startAdmission();
    if (!eligible) return false;
    await _wait(_admission.future, token);
    return item.selected;
  }

  void _startAdmission() {
    if (_admitting) return;
    _admitting = true;
    _offerTimer?.cancel();
    final ready = participants.where((p) => p.eligible && !p.finished).toList();
    if (ready.length < 2) {
      _admission.complete();
      return;
    }
    for (final item in ready) {
      item.selected = true;
    }
    _admission.complete(_acquire());
  }

  Future<void> _acquire() async {
    _release = await concurrency?.acquire(
      cancelToken: _cancel,
      maxWait: slotWait,
    );
    _releaseIfFinished();
  }

  Future<SharedStorageRecord> reserve(
    _SmallUploadParticipant item,
    _SmallUploadReservation reservation,
    CancelToken? token,
  ) {
    item.reservation = reservation;
    _startAllocationIfReady();
    return _wait(_allocation.future, token);
  }

  void _startAllocationIfReady() {
    if (!_admission.isCompleted ||
        _allocating ||
        participants.any(
          (item) => item.selected && !item.finished && item.reservation == null,
        )) {
      return;
    }
    final pending = [
      for (final item in participants)
        if (item.selected && !item.finished && item.reservation != null)
          item.reservation!,
    ];
    if (pending.isEmpty) return;
    _allocating = true;
    _allocation.complete(
      runZoned(
        () => manager.reserveSmallFiles(pending),
        zoneValues: {
          _SharedStorage.cancellationZone: _cancel,
          _SharedStorage._producerZone: manager,
        },
      ),
    );
  }

  void finish(_SmallUploadParticipant item) {
    item.finished = true;
    if (participants.every((p) => p.offered || p.finished)) _startAdmission();
    _startAllocationIfReady();
    if (ready) manager.batcher._schedule();
    _releaseIfFinished();
  }

  void _releaseIfFinished() {
    if (!_admitting || participants.any((p) => p.selected && !p.finished))
      return;
    _cancel.cancel();
    _release?.call();
    _release = null;
  }

  void close() {
    _offerTimer?.cancel();
    _cancel.cancel();
    _release?.call();
    _release = null;
  }

  Future<T> _wait<T>(Future<T> future, CancelToken? token) => token == null
      ? future
      : Future.any([future, token.whenCancel.then<T>((error) => throw error)]);
}
