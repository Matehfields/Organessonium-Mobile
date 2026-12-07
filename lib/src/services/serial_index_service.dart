import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../features/library/domain/library_storage_summary.dart';
import '../models/folder_serial.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/trash_metadata.dart';
import '../repositories/folder_serial_repository.dart';
import 'folder_serial_codec.dart';

class FolderSerialReconcileResult {
  const FolderSerialReconcileResult({
    required this.changed,
    required this.serial,
    required this.bytes,
    required this.sha256,
    this.previous,
  });

  final bool changed;
  final FolderSerial serial;
  final Uint8List bytes;
  final String sha256;
  final FolderSerial? previous;
}

class SerialIndexService {
  SerialIndexService(
    this._repository, {
    this._codec = const FolderSerialCodec(),
  });

  final FolderSerialRepository _repository;
  final FolderSerialCodec _codec;
  Future<void> _favoriteUpdateQueue = Future<void>.value();
  final Map<String, Future<void>> _folderUpdateQueues = {};

  Future<T> _serializeFolderUpdate<T>(
    String folderId,
    Future<T> Function() run,
  ) {
    final operation = (_folderUpdateQueues[folderId] ?? Future<void>.value())
        .then((_) => run());
    late final Future<void> tail;
    tail = operation.then<void>((_) {}, onError: (Object _) {}).whenComplete(
      () {
        if (identical(_folderUpdateQueues[folderId], tail)) {
          _folderUpdateQueues.remove(folderId);
        }
      },
    );
    _folderUpdateQueues[folderId] = tail;
    return operation;
  }

  /// Applies confirmed uploads or locally queued deletions to an existing serial.
  /// A missing cache never becomes a partial replacement for a remote folder.
  Future<FolderSerialReconcileResult?> applyFolderChanges({
    required String folderId,
    Iterable<OrganessoniumFile> upserts = const [],
    Set<String> removedIds = const {},
    Iterable<OrganessoniumFile> previousEntries = const [],
  }) => _serializeFolderUpdate(folderId, () async {
    final cached = await _repository.loadCachedSerial(folderId);
    if (cached == null) return null;
    final previous = cached.serial;
    final children = {
      for (final child in previous.children)
        child.id: child.toFile(parentPath: '/'),
    };
    var aggregate = previous.aggregate;
    final knownPrevious = {
      for (final entry in previousEntries) entry.id: entry,
    };
    for (final id in removedIds) {
      final removed = children.remove(id);
      if (removed != null) {
        aggregate = _adjustAggregate(
          aggregate,
          aggregateSerialEntries([knownPrevious[id] ?? removed]),
          add: false,
        );
      }
    }
    for (final entry in _dedupe(upserts)) {
      if (entry.parentFolderId != folderId) continue;
      final replaced = children[entry.id];
      if (replaced != null) {
        aggregate = _adjustAggregate(
          aggregate,
          aggregateSerialEntries([knownPrevious[entry.id] ?? replaced]),
          add: false,
        );
      }
      children[entry.id] = entry;
      aggregate = _adjustAggregate(
        aggregate,
        aggregateSerialEntries([entry]),
        add: true,
      );
    }
    final ordered = children.values.toList()..sort(_compareStable);
    final candidate = _preservePreviewReferences(
      previous,
      FolderSerial(
        folderId: previous.folderId,
        parentFolderId: previous.parentFolderId,
        folderName: previous.folderName,
        generatedAt: DateTime.now().toUtc(),
        aggregate: aggregate,
        children: List.unmodifiable(ordered.map(FolderSerialEntry.fromFile)),
        kind: previous.kind,
      ),
    );
    final changed = !_sameSerialContent(previous, candidate);
    final serial = changed ? candidate : previous;
    final bytes = changed
        ? await _repository.encodeSerial(serial)
        : cached.bytes;
    if (changed) await _repository.cacheDownloadedSerial(folderId, bytes);
    return FolderSerialReconcileResult(
      changed: changed,
      serial: serial,
      bytes: bytes,
      sha256: sha256.convert(bytes).toString(),
      previous: previous,
    );
  });

  /// Reconciles one folder thread without rebuilding the library-wide index.
  ///
  /// Direct children are the authoritative remote data. Recursive aggregates
  /// are preserved when the child set is unchanged and otherwise use any
  /// already-loaded child aggregates supplied by the caller.
  Future<FolderSerialReconcileResult> reconcileFolder({
    required String folderId,
    required String parentFolderId,
    required String folderName,
    required Iterable<OrganessoniumFile> children,
    Map<String, FolderSerialAggregate> knownChildAggregates = const {},
    bool Function()? isCurrent,
  }) => _serializeFolderUpdate(
    folderId,
    () => _reconcileFolder(
      folderId: folderId,
      parentFolderId: parentFolderId,
      folderName: folderName,
      children: children,
      knownChildAggregates: knownChildAggregates,
      isCurrent: isCurrent,
    ),
  );

  Future<FolderSerialReconcileResult> _reconcileFolder({
    required String folderId,
    required String parentFolderId,
    required String folderName,
    required Iterable<OrganessoniumFile> children,
    required Map<String, FolderSerialAggregate> knownChildAggregates,
    bool Function()? isCurrent,
  }) async {
    final normalizedFolderId = folderId.trim();
    final previous = await _repository.loadCachedSerial(normalizedFolderId);
    final directChildren = _dedupe(
      children.where(
        (entry) => entry.parentFolderId.trim() == normalizedFolderId,
      ),
    )..sort(_compareStable);
    final candidate = FolderSerial(
      folderId: normalizedFolderId,
      parentFolderId: _parentId(parentFolderId),
      folderName: folderName,
      generatedAt: DateTime.now().toUtc(),
      aggregate:
          normalizedFolderId == organessoniumTrashFolderId &&
              directChildren.isEmpty
          ? FolderSerialAggregate.empty
          : _reconciledAggregate(
              previous?.serial,
              directChildren,
              knownChildAggregates,
            ),
      children: List.unmodifiable(
        directChildren.map(FolderSerialEntry.fromFile),
      ),
    );
    final finalized = previous == null
        ? candidate
        : _preservePreviewReferences(previous.serial, candidate);
    final unchanged =
        previous != null && _sameSerialContent(previous.serial, finalized);
    final serial = unchanged ? previous.serial : finalized;
    final bytes = unchanged
        ? previous.bytes
        : await _repository.encodeSerial(serial);
    final hash = sha256.convert(bytes).toString();
    if (!unchanged) {
      await _repository.installDownloadedSerial(
        normalizedFolderId,
        bytes,
        isCurrent: isCurrent,
      );
    }
    return FolderSerialReconcileResult(
      changed: !unchanged,
      serial: serial,
      bytes: bytes,
      sha256: hash,
      previous: previous?.serial,
    );
  }

  /// Updates the virtual favorites serial from a single explicit favorite
  /// action. It never scans unrelated folder threads.
  Future<FolderSerialReconcileResult> updateFavorite(
    OrganessoniumFile entry, {
    required bool favorite,
  }) {
    late final Future<FolderSerialReconcileResult> operation;
    operation = _favoriteUpdateQueue.then<FolderSerialReconcileResult>(
      (_) => _updateFavorite(entry, favorite: favorite),
    );
    _favoriteUpdateQueue = operation.then<void>((_) {}, onError: (_, _) {});
    return operation;
  }

  /// Reconciles the virtual serial against a complete folder metadata read.
  Future<FolderSerialReconcileResult> rebuildFavorites(
    Iterable<OrganessoniumFile> favorites, {
    bool Function()? isCurrent,
  }) {
    final operation = _favoriteUpdateQueue.then((_) async {
      final previous = await _repository.loadCachedSerial(favoritesSerialId);
      final entries = favorites.where((entry) => entry.favorite).toList()
        ..sort(_compareStable);
      final candidate = FolderSerial(
        folderId: favoritesSerialId,
        parentFolderId: organessoniumRootFolderId,
        folderName: favoritesSerialId,
        generatedAt: DateTime.now().toUtc(),
        aggregate: aggregateSerialEntries(entries),
        children: List.unmodifiable(entries.map(FolderSerialEntry.fromFile)),
        kind: FolderSerialKind.favorites,
      );
      final unchanged =
          previous != null && _sameSerialContent(previous.serial, candidate);
      final serial = unchanged ? previous.serial : candidate;
      final bytes = unchanged
          ? previous.bytes
          : await _repository.encodeSerial(serial);
      if (!unchanged) {
        await _repository.installDownloadedSerial(
          favoritesSerialId,
          bytes,
          isCurrent: isCurrent,
        );
      }
      return FolderSerialReconcileResult(
        changed: !unchanged,
        serial: serial,
        bytes: bytes,
        sha256: sha256.convert(bytes).toString(),
        previous: previous?.serial,
      );
    });
    _favoriteUpdateQueue = operation.then<void>((_) {}, onError: (_, _) {});
    return operation;
  }

  Future<FolderSerialReconcileResult> _updateFavorite(
    OrganessoniumFile entry, {
    required bool favorite,
  }) async {
    final previous = await _repository.loadCachedSerial(favoritesSerialId);
    final previousSerial = previous?.serial;
    final children = <FolderSerialEntry>[
      if (previousSerial != null) ...previousSerial.children,
    ];
    final existingIndex = children.indexWhere((child) => child.id == entry.id);
    if (favorite) {
      final summary = FolderSerialEntry.fromFile(
        entry.copyWith(favorite: true),
      );
      if (existingIndex < 0) {
        children.add(summary);
      } else {
        children[existingIndex] = summary;
      }
    } else if (existingIndex >= 0) {
      children.removeAt(existingIndex);
    }
    children.sort((left, right) {
      if (left.isFolder != right.isFolder) return left.isFolder ? -1 : 1;
      final name = left.name.toLowerCase().compareTo(right.name.toLowerCase());
      return name != 0 ? name : left.id.compareTo(right.id);
    });
    final candidate = FolderSerial(
      folderId: favoritesSerialId,
      parentFolderId: organessoniumRootFolderId,
      folderName: favoritesSerialId,
      generatedAt: DateTime.now().toUtc(),
      aggregate: _favoriteAggregate(
        previousSerial?.aggregate ?? FolderSerialAggregate.empty,
        entry,
        wasFavorite: existingIndex >= 0,
        isFavorite: favorite,
      ),
      children: List.unmodifiable(children),
      kind: FolderSerialKind.favorites,
    );
    final unchanged =
        previousSerial != null && _sameSerialContent(previousSerial, candidate);
    final serial = unchanged ? previousSerial : candidate;
    final bytes = unchanged
        ? previous!.bytes
        : await _repository.encodeSerial(serial);
    final hash = sha256.convert(bytes).toString();
    if (!unchanged) {
      await _repository.cacheDownloadedSerial(favoritesSerialId, bytes);
    }
    return FolderSerialReconcileResult(
      changed: !unchanged,
      serial: serial,
      bytes: bytes,
      sha256: hash,
    );
  }

  FolderSerialAggregate _reconciledAggregate(
    FolderSerial? previous,
    List<OrganessoniumFile> children,
    Map<String, FolderSerialAggregate> knownChildAggregates,
  ) {
    final direct = aggregateSerialEntries(children);
    final previousChildren = previous?.children ?? const <FolderSerialEntry>[];
    final sameChildren =
        previousChildren.length == children.length &&
        _sameDirectChildren(previousChildren, children);
    if (sameChildren && previous != null) {
      // Direct OSER v3 totals can change without a change to the child entries.
      final aggregate = previous.aggregate;
      return direct.folderCount > 0 && aggregate.totalItems > direct.totalItems
          ? aggregate
          : direct;
    }

    var aggregate = direct;
    for (final child in children.where((entry) => entry.isFolder)) {
      final nested = knownChildAggregates[child.id];
      if (nested != null) {
        aggregate = _combineAggregates(aggregate, nested);
      }
    }
    return aggregate;
  }

  bool _sameDirectChildren(
    List<FolderSerialEntry> previous,
    List<OrganessoniumFile> next,
  ) {
    final nextEntries = next.map(FolderSerialEntry.fromFile).toList();
    for (var index = 0; index < previous.length; index++) {
      final oldChild = previous[index];
      final newChild = nextEntries[index];
      if (oldChild.id != newChild.id ||
          oldChild.namesMessageId != newChild.namesMessageId ||
          oldChild.parentFolderId != newChild.parentFolderId ||
          oldChild.name != newChild.name ||
          oldChild.threadId != newChild.threadId ||
          oldChild.type != newChild.type ||
          oldChild.uploadedAt.toUtc() != newChild.uploadedAt.toUtc() ||
          (oldChild.sizeBytes > 0 &&
              oldChild.sizeBytes != newChild.sizeBytes) ||
          oldChild.mimeType != newChild.mimeType ||
          oldChild.previewMessageId != newChild.previewMessageId ||
          oldChild.encryption != newChild.encryption ||
          oldChild.folderColor != newChild.folderColor ||
          oldChild.deviceType != newChild.deviceType ||
          oldChild.favorite != newChild.favorite) {
        return false;
      }
    }
    return true;
  }

  FolderSerialAggregate _favoriteAggregate(
    FolderSerialAggregate previous,
    OrganessoniumFile entry, {
    required bool wasFavorite,
    required bool isFavorite,
  }) {
    if (wasFavorite == isFavorite) return previous;
    final delta = aggregateSerialEntries([entry]);
    return _adjustAggregate(previous, delta, add: isFavorite);
  }

  FolderSerialAggregate _adjustAggregate(
    FolderSerialAggregate source,
    FolderSerialAggregate delta, {
    required bool add,
  }) {
    int adjust(int current, int change) =>
        add ? current + change : (current - change).clamp(0, current);
    final typeCounts = <String, int>{...source.typeCounts};
    for (final entry in delta.typeCounts.entries) {
      final next = adjust(typeCounts[entry.key] ?? 0, entry.value);
      if (next == 0) {
        typeCounts.remove(entry.key);
      } else {
        typeCounts[entry.key] = next;
      }
    }
    return FolderSerialAggregate(
      totalItems: adjust(source.totalItems, delta.totalItems),
      fileCount: adjust(source.fileCount, delta.fileCount),
      folderCount: adjust(source.folderCount, delta.folderCount),
      totalBytes: adjust(source.totalBytes, delta.totalBytes),
      imageCount: adjust(source.imageCount, delta.imageCount),
      videoCount: adjust(source.videoCount, delta.videoCount),
      typeCounts: Map.unmodifiable(typeCounts),
    );
  }

  bool _sameSerialContent(FolderSerial previous, FolderSerial candidate) {
    final normalizedCandidate = FolderSerial(
      folderId: candidate.folderId,
      parentFolderId: candidate.parentFolderId,
      folderName: candidate.folderName,
      generatedAt: previous.generatedAt,
      aggregate: candidate.aggregate,
      children: candidate.children,
      kind: candidate.kind,
    );
    return sha256.convert(_codec.encodeFolder(previous)) ==
        sha256.convert(_codec.encodeFolder(normalizedCandidate));
  }

  FolderSerial _preservePreviewReferences(
    FolderSerial previous,
    FolderSerial candidate,
  ) {
    final previousById = <String, FolderSerialEntry>{
      for (final child in previous.children) child.id: child,
    };
    var changed = false;
    final children = candidate.children
        .map((child) {
          if (child.isFolder || child.previewMessageId.trim().isNotEmpty) {
            return child;
          }
          final cached = previousById[child.id];
          if (cached == null ||
              cached.threadId != child.threadId ||
              cached.encryption != child.encryption ||
              cached.previewMessageId.trim().isEmpty) {
            return child;
          }
          changed = true;
          return FolderSerialEntry(
            id: child.id,
            namesMessageId: child.namesMessageId,
            parentFolderId: child.parentFolderId,
            name: child.name,
            threadId: child.threadId,
            type: child.type,
            uploadedAt: child.uploadedAt,
            sizeBytes: child.sizeBytes,
            mimeType: child.mimeType,
            previewMessageId: cached.previewMessageId,
            encryption: child.encryption,
            folderColor: child.folderColor,
            deviceType: child.deviceType,
            favorite: child.favorite,
          );
        })
        .toList(growable: false);
    if (!changed) {
      return candidate;
    }
    return FolderSerial(
      folderId: candidate.folderId,
      parentFolderId: candidate.parentFolderId,
      folderName: candidate.folderName,
      generatedAt: candidate.generatedAt,
      aggregate: candidate.aggregate,
      children: List.unmodifiable(children),
      kind: candidate.kind,
    );
  }

  List<OrganessoniumFile> _dedupe(Iterable<OrganessoniumFile> entries) {
    final byId = <String, OrganessoniumFile>{};
    for (final entry in entries) {
      final id = entry.id.trim();
      if (id.isEmpty || (entry.isFile && entry.namesMessageId.trim().isEmpty)) {
        continue;
      }
      byId[id] = entry;
    }
    return byId.values.toList(growable: false);
  }

  FolderSerialAggregate _combineAggregates(
    FolderSerialAggregate left,
    FolderSerialAggregate right,
  ) {
    final typeCounts = <String, int>{...left.typeCounts};
    for (final entry in right.typeCounts.entries) {
      typeCounts.update(
        entry.key,
        (value) => value + entry.value,
        ifAbsent: () => entry.value,
      );
    }
    return FolderSerialAggregate(
      totalItems: left.totalItems + right.totalItems,
      fileCount: left.fileCount + right.fileCount,
      folderCount: left.folderCount + right.folderCount,
      totalBytes: left.totalBytes + right.totalBytes,
      imageCount: left.imageCount + right.imageCount,
      videoCount: left.videoCount + right.videoCount,
      typeCounts: Map.unmodifiable(typeCounts),
    );
  }

  String _parentId(String value) {
    final normalized = value.trim();
    return normalized.isEmpty ? organessoniumRootFolderId : normalized;
  }

  static int _compareStable(OrganessoniumFile left, OrganessoniumFile right) {
    if (left.isFolder != right.isFolder) return left.isFolder ? -1 : 1;
    final name = left.name.toLowerCase().compareTo(right.name.toLowerCase());
    return name != 0 ? name : left.id.compareTo(right.id);
  }
}
