import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/folder_serial.dart';
import '../models/pending_deletion.dart';
import '../services/folder_serial_codec.dart';
import '../services/crypto/metadata_codec.dart';
import '../services/crypto/serial_metadata_transport.dart';

class CachedFolderSerial {
  const CachedFolderSerial({
    required this.serial,
    required this.bytes,
    required this.sha256,
  });

  final FolderSerial serial;
  final Uint8List bytes;
  final String sha256;
}

class FolderSerialRepository {
  FolderSerialRepository({
    this._codec = const FolderSerialCodec(),
    Directory? baseDirectory,
    MetadataCodec? metadataCodec,
    this.onFolderChanged,
  }) : _baseDirectory = baseDirectory?.absolute,
       _transport = SerialMetadataTransport(metadataCodec ?? MetadataCodec());

  final FolderSerialCodec _codec;
  final SerialMetadataTransport _transport;
  final void Function(String folderId, FolderSerial? serial)? onFolderChanged;

  Future<Uint8List> encodeSerial(FolderSerial serial) =>
      _transport.encode(_codec.encodeFolder(serial, schemaVersion: 3));
  Directory? _baseDirectory;
  final _writeTails = <String, Future<void>>{};

  Future<FolderSerial?> loadFolder(String folderId) =>
      _readDownloadedSerial(folderId, (serial, _) => serial);

  Future<FolderSerial?> loadFavorites() => loadFolder(favoritesSerialId);

  Future<CachedFolderSerial?> loadCachedSerial(String serialId) =>
      loadDownloadedSerial(serialId);

  Future<CachedFolderSerial?> loadDownloadedSerial(String serialId) =>
      _readDownloadedSerial(
        serialId,
        (serial, bytes) => CachedFolderSerial(
          serial: serial,
          bytes: bytes,
          sha256: sha256.convert(bytes).toString(),
        ),
      );

  Future<T?> _readDownloadedSerial<T>(
    String serialId,
    T Function(FolderSerial, Uint8List) project,
  ) async {
    final normalizedId = serialId.trim();
    if (normalizedId.isEmpty) {
      throw ArgumentError.value(serialId, 'serialId');
    }
    final target = await _downloadedFile(_serialFileName(normalizedId));
    (MetadataCodecException, StackTrace)? authenticationFailure;
    for (final candidate in [
      target,
      _previous(target),
      _legacyTemporary(target),
    ]) {
      try {
        final bytes = await candidate.readAsBytes();
        final serial = await _decodeSerial(normalizedId, bytes);
        return project(serial, bytes);
      } on MetadataCodecException catch (error, stackTrace) {
        authenticationFailure ??= (error, stackTrace);
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
    }
    if (authenticationFailure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    return null;
  }

  Future<String?> cachedSerialSha256(String serialId) async {
    return (await loadCachedSerial(serialId))?.sha256;
  }

  Future<void> removeFolder(String folderId) {
    final fileName = _folderFileName(folderId);
    return _serializeWrite(fileName, () async {
      final target = await _downloadedFile(fileName);
      for (final file in [
        _legacyTemporary(target),
        _previous(target),
        target,
      ]) {
        if (await file.exists()) await file.delete();
      }
      onFolderChanged?.call(folderId, null);
    });
  }

  Future<FolderSerial> cacheDownloadedSerial(
    String serialId,
    Uint8List bytes,
  ) async => (await installDownloadedSerial(serialId, bytes))!;

  Future<FolderSerial?> installDownloadedSerial(
    String serialId,
    Uint8List bytes, {
    bool Function()? isCurrent,
    Future<bool> Function(FolderSerial)? confirmReplacement,
  }) async {
    final fileName = _serialFileName(serialId);
    FolderSerial? confirmed;
    if (confirmReplacement != null) {
      confirmed = await _decodeSerial(serialId, bytes);
      // A network check must not hold up local mutations to this folder.
      if (isCurrent?.call() == false || !await confirmReplacement(confirmed)) {
        return null;
      }
    }
    return _serializeWrite(fileName, () async {
      final serial = confirmed ?? await _decodeSerial(serialId, bytes);
      if (isCurrent?.call() == false) return null;
      final target = await _downloadedFile(fileName);
      final previousBytes = await _validSerialBytes(target, serialId);
      if (previousBytes != null) {
        await _installFile(_previous(target), previousBytes);
      }
      if (!await _installFile(target, bytes, isCurrent: isCurrent)) return null;
      if (isCurrent?.call() == false) return null;
      onFolderChanged?.call(serialId, serial);
      return serial;
    });
  }

  Future<FolderSerial> _decodeSerial(String serialId, Uint8List bytes) async {
    final serial = await _transport.decodeFolder(bytes, _codec);
    final isFavorites = serialId == favoritesSerialId;
    final validKind = isFavorites
        ? serial.kind == FolderSerialKind.favorites
        : serial.kind == FolderSerialKind.folder;
    if (!validKind || serial.folderId != serialId) {
      throw const FormatException('Serial identifier does not match payload.');
    }
    return serial;
  }

  Future<Uint8List?> _validSerialBytes(File target, String serialId) async {
    try {
      final bytes = await target.readAsBytes();
      await _decodeSerial(serialId, bytes);
      return bytes;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on MetadataCodecException {
      return null;
    }
  }

  Future<List<PendingDeletionBatch>> loadPendingDeletions() async {
    final target = await _pendingDeletionFile();
    // Older builds could stop after deleting the target and before renaming.
    final file = await target.exists() ? target : _legacyTemporary(target);
    if (!await file.exists()) {
      return const [];
    }
    final decoded = jsonDecode(utf8.decode(await file.readAsBytes()));
    if (decoded is! List) {
      throw const FormatException('Invalid deletion queue.');
    }
    return [
          for (final raw in decoded)
            if (raw is Map)
              PendingDeletionBatch.fromJson(Map<String, dynamic>.from(raw)),
        ]
        .where(
          (batch) => batch.transferId.isNotEmpty && batch.entries.isNotEmpty,
        )
        .toList(growable: false);
  }

  Future<void> savePendingDeletion(PendingDeletionBatch batch) {
    return _mutatePendingDeletions((batches) {
      final index = batches.indexWhere(
        (item) => item.transferId == batch.transferId,
      );
      if (index < 0) {
        batches.add(batch);
      } else {
        batches[index] = batch;
      }
    });
  }

  Future<void> removePendingDeletions(Iterable<String> transferIds) {
    final ids = transferIds.toSet();
    if (ids.isEmpty) {
      return Future<void>.value();
    }
    return _mutatePendingDeletions(
      (batches) =>
          batches.removeWhere((batch) => ids.contains(batch.transferId)),
    );
  }

  Future<void> clear() async {
    await Future.wait(_writeTails.values.toList());
    final base = await _base();
    if (await base.exists()) {
      await base.delete(recursive: true);
    }
    _baseDirectory = null;
  }

  Future<Directory> _base() async {
    final cached = _baseDirectory;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    return _baseDirectory = await Directory(
      p.join(support.path, 'OrganessoniumSerials'),
    ).create(recursive: true);
  }

  Future<bool> _installFile(
    File target,
    Uint8List bytes, {
    bool Function()? isCurrent,
  }) async {
    final temporary = File('${target.path}.${const Uuid().v4()}.tmp');
    await target.parent.create(recursive: true);
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      if (isCurrent?.call() == false) return false;
      // Both files share a directory. Rename replaces the live name in one step.
      await temporary.rename(target.path);
      return true;
    } finally {
      if (await temporary.exists()) {
        try {
          await temporary.delete();
        } on FileSystemException {
          // A private temporary file is never consulted during recovery.
        }
      }
    }
  }

  Future<void> _mutatePendingDeletions(
    void Function(List<PendingDeletionBatch> batches) mutate,
  ) => _serializeWrite(_pendingDeletionName, () async {
    final batches = List<PendingDeletionBatch>.of(await loadPendingDeletions());
    mutate(batches);
    final target = await _pendingDeletionFile();
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode(batches.map((batch) => batch.toJson()).toList())),
    );
    // An empty generation supersedes every earlier deletion intention.
    await _installFile(target, bytes);
    final legacy = _legacyTemporary(target);
    if (await legacy.exists()) await legacy.delete();
  });

  Future<T> _serializeWrite<T>(String fileName, Future<T> Function() write) {
    final previous = _writeTails[fileName] ?? Future<void>.value();
    final operation = previous.then((_) => write());
    final tail = operation.then<void>(
      (_) {},
      // The caller receives the failure. Later writes may proceed.
      onError: (Object _, StackTrace _) {},
    );
    _writeTails[fileName] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_writeTails[fileName], tail)) {
          _writeTails.remove(fileName);
        }
      }),
    );
    return operation;
  }

  static const _pendingDeletionName = 'pending_deletions.bin';

  Future<File> _pendingDeletionFile() async =>
      File(p.join((await _base()).path, _pendingDeletionName));

  Future<File> _downloadedFile(String fileName) async =>
      File(p.join((await _base()).path, 'downloaded', fileName));

  File _previous(File target) => File('${target.path}.prev');
  File _legacyTemporary(File target) => File('${target.path}.tmp');

  String _serialFileName(String serialId) => serialId == favoritesSerialId
      ? 'favorites.bin'
      : _folderFileName(serialId);

  String _folderFileName(String folderId) {
    final token = base64Url.encode(utf8.encode(folderId)).replaceAll('=', '');
    return 'folder_$token.bin';
  }
}
