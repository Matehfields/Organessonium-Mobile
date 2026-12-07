import '../models/app_failure.dart';
import '../models/folder_serial.dart';
import '../models/metadata_entry.dart';
import '../models/organessonium_file.dart';
import '../models/trash_metadata.dart';
import '../repositories/folder_serial_repository.dart';
import '../utils/path_rules.dart';
import 'discord_storage_service.dart';
import 'serial_index_service.dart';

class TrashRelocation {
  const TrashRelocation(
    this.entry,
    this.serials,
    this.nestedAggregate,
    this.nestedIds,
    this.standaloneSource,
  );

  final OrganessoniumFile entry;
  final List<FolderSerialReconcileResult> serials;
  final FolderSerialAggregate nestedAggregate;
  final Set<String> nestedIds;
  final bool standaloneSource;
}

/// Metadata relocation and OSER maintenance. Payloads are never deleted here.
class TrashService {
  TrashService(this.discord, this.repository, this.index);

  final DiscordStorageService discord;
  final FolderSerialRepository repository;
  final SerialIndexService index;
  final Set<String> folderIds = {organessoniumTrashFolderId};
  final Map<String, String> parents = {};
  final Set<String> pendingSerials = {};
  Future<void> _mutationTail = Future.value();

  Future<FolderSerial?> readSerial(String folderId) async {
    final cached = await repository.loadCachedSerial(folderId);
    if (cached != null && pendingSerials.contains(folderId)) {
      return _record(cached.serial);
    }
    final mapping = (await discord.loadFolderIndex())[folderId];
    if (mapping == null || mapping.serialMessageId.isEmpty) {
      return cached == null ? null : _record(cached.serial);
    }
    if (cached != null && cached.sha256 == mapping.serialSha256) {
      return _record(cached.serial);
    }
    final bytes = await discord.downloadSerial(
      folderId,
      expectedSha256: mapping.serialSha256,
    );
    if (bytes == null) {
      return cached == null ? null : _record(cached.serial);
    }
    return _record(await repository.cacheDownloadedSerial(folderId, bytes));
  }

  FolderSerial _record(FolderSerial serial) {
    parents[serial.folderId] = serial.parentFolderId;
    for (final child in serial.children.where((child) => child.isFolder)) {
      parents[child.id] = serial.folderId;
    }
    return serial;
  }

  Future<FolderSerial> load(String folderId, {bool refresh = false}) async {
    if (!refresh) {
      final local = await repository.loadFolder(folderId);
      if (local != null) {
        return _record(local);
      }
    }
    if (folderId == organessoniumTrashFolderId) {
      await discord.ensureTrashIndex();
    }
    final cached = await readSerial(folderId);
    if (cached != null && !refresh) {
      return cached;
    }
    final children = await discord.loadFolderEntries(folderId: folderId);
    final result = await index.reconcileFolder(
      folderId: folderId,
      parentFolderId: cached?.parentFolderId ?? organessoniumRootFolderId,
      folderName: folderId == organessoniumTrashFolderId
          ? 'trash'
          : cached?.folderName ?? folderId,
      children: children,
    );
    await discord.synchronizeSerials({folderId: result.bytes});
    return _record(result.serial);
  }

  Future<Set<String>> loadFolderIds({bool refresh = false}) async {
    final mapping = (await discord
        .loadFolderIndex())[organessoniumTrashFolderId];
    final found = <String>{organessoniumTrashFolderId};
    final pending = <String>[organessoniumTrashFolderId];
    if (mapping != null) {
      for (var i = 0; i < pending.length; i++) {
        final serial = refresh
            ? await load(pending[i], refresh: true)
            : await readSerial(pending[i]) ?? await load(pending[i]);
        for (final child in serial.children.where((entry) => entry.isFolder)) {
          if (found.add(child.id)) {
            pending.add(child.id);
          }
        }
      }
    }
    folderIds
      ..clear()
      ..addAll(found);
    return Set.unmodifiable(found);
  }

  bool contains(OrganessoniumFile entry) {
    if (entry.trash != null ||
        PathRules.isInside(entry.path, organessoniumTrashPath)) {
      return true;
    }
    var parent = entry.parentFolderId;
    final visited = <String>{};
    while (visited.add(parent)) {
      if (folderIds.contains(parent) ||
          (entry.isFolder && folderIds.contains(entry.id))) {
        return true;
      }
      if (parent == organessoniumRootFolderId) {
        return false;
      }
      parent = parents[parent] ?? organessoniumRootFolderId;
    }
    return false;
  }

  Future<String> resolvePath(String folderId, [Set<String>? visited]) async {
    if (folderId == organessoniumRootFolderId) {
      return '/';
    }
    if (folderId == organessoniumSynchronizedRootFolderId) {
      return organessoniumSynchronizedRootPath;
    }
    if (folderId == organessoniumTrashFolderId) {
      return organessoniumTrashPath;
    }
    final ancestors = visited ?? <String>{};
    if (!ancestors.add(folderId)) {
      throw LocalizedStateError(
        const AppFailure(AppFailureCode.trashFolderCycle),
      );
    }
    final serial = await readSerial(folderId);
    if (serial == null) {
      throw LocalizedStateError(
        const AppFailure(AppFailureCode.trashDestinationUnavailable),
      );
    }
    final parentPath = await resolvePath(serial.parentFolderId, ancestors);
    return PathRules.childPath(
      parentPath: parentPath,
      childName: serial.folderName,
    );
  }

  Future<List<OrganessoniumFile>> topLevelSelection(
    List<OrganessoniumFile> entries,
  ) async {
    if (entries.length < 2) return entries;
    final selectedFolders = entries
        .where((entry) => entry.isFolder)
        .map((entry) => entry.id)
        .toSet();
    final result = <String, OrganessoniumFile>{};
    for (final entry in entries) {
      var parent = entry.parentFolderId;
      final visited = <String>{};
      var covered = false;
      while (selectedFolders.isNotEmpty &&
          parent != organessoniumRootFolderId &&
          parent != organessoniumTrashFolderId &&
          visited.add(parent)) {
        if (selectedFolders.contains(parent)) {
          covered = true;
          break;
        }
        final serial = await readSerial(parent);
        if (serial == null) {
          break;
        }
        parent = serial.parentFolderId;
      }
      if (!covered) {
        result[entry.id] = entry;
      }
    }
    return result.values.toList();
  }

  Future<TrashRelocation> relocate(
    OrganessoniumFile entry, {
    required bool restore,
  }) {
    final operation = _mutationTail.then(
      (_) => _relocate(entry, restore: restore),
    );
    _mutationTail = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<TrashRelocation> _relocate(
    OrganessoniumFile entry, {
    required bool restore,
  }) async {
    var mappings = await discord.loadFolderIndex();
    if (restore
        ? entry.parentFolderId != organessoniumTrashFolderId
        : contains(entry)) {
      throw LocalizedStateError(
        AppFailure(
          restore
              ? AppFailureCode.trashRestoreParentFirst
              : AppFailureCode.trashAlreadyPresent,
        ),
      );
    }
    final resumed = await discord.resumeTrashRelocation(
      entry,
      restore: restore,
    );
    final detailed =
        resumed ?? (restore ? await discord.loadTrashEntry(entry) : entry);
    var destinationId = organessoniumTrashFolderId;
    var destinationPath = organessoniumTrashPath;
    if (resumed != null) {
      destinationId = resumed.parentFolderId;
      destinationPath = await resolvePath(destinationId);
    } else if (restore) {
      final recovery = detailed.trash;
      if (recovery == null) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashRestoreInformationMissing),
        );
      }
      destinationId = recovery.originalParentFolderId;
      if (mappings[destinationId] == null) {
        mappings = await discord.loadFolderIndex(force: true);
      }
      if (folderIds.contains(destinationId) ||
          mappings[destinationId] == null) {
        destinationId = organessoniumRootFolderId;
      }
      destinationPath = await resolvePath(destinationId);
      if (PathRules.isInside(destinationPath, organessoniumTrashPath)) {
        destinationId = organessoniumRootFolderId;
        destinationPath = '/';
      }
    } else {
      await discord.ensureTrashIndex();
    }
    final standaloneSource = mappings[entry.parentFolderId] == null;
    FolderSerial? standaloneSerial;
    if (standaloneSource) {
      final bytes = await discord.downloadTrashSerial(entry.parentFolderId);
      if (bytes == null) {
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashSourceUnavailable),
        );
      }
      standaloneSerial = await repository.cacheDownloadedSerial(
        entry.parentFolderId,
        bytes,
      );
    }
    final moved =
        resumed ??
        await discord.relocateTrashEntry(
          detailed,
          destinationFolderId: destinationId,
          destinationPath: destinationPath,
          restore: restore,
        );
    final saved = moved.copyWith(
      path: destinationPath,
      cacheLocalPath: entry.cacheLocalPath,
      thumbnailPath: entry.thumbnailPath,
      availableOffline: entry.availableOffline,
    );
    final sourceSerial =
        standaloneSerial ?? await repository.loadFolder(entry.parentFolderId);
    final destinationSerial = await repository.loadFolder(destinationId);
    final nested = detailed.isFolder
        ? await repository.loadFolder(detailed.id)
        : null;
    final favoriteSerial = saved.favorite || saved.isFolder
        ? await repository.loadFavorites()
        : null;
    final nestedIds = saved.isFolder
        ? await subtreeIds(saved.id, cachedOnly: favoriteSerial == null)
        : <String>{};
    final results = <FolderSerialReconcileResult>[];
    if (standaloneSerial != null) {
      results.add(
        await index.reconcileFolder(
          folderId: entry.parentFolderId,
          parentFolderId: standaloneSerial.parentFolderId,
          folderName: standaloneSerial.folderName,
          children: [
            for (final child in standaloneSerial.children)
              if (child.id != saved.id) child.toFile(parentPath: entry.path),
          ],
        ),
      );
    } else if (sourceSerial != null) {
      final result = await index.applyFolderChanges(
        folderId: entry.parentFolderId,
        removedIds: {saved.id},
        previousEntries: [saved],
      );
      if (result != null) results.add(result);
    }
    if (destinationSerial != null) {
      final result = await index.applyFolderChanges(
        folderId: destinationId,
        upserts: [saved],
      );
      if (result != null) results.add(result);
    }
    if (nested != null) {
      results.add(
        await index.reconcileFolder(
          folderId: saved.id,
          parentFolderId: destinationId,
          folderName: saved.name,
          children: nested.children.map(
            (child) => child.toFile(parentPath: destinationPath),
          ),
        ),
      );
    }
    for (final result in results) {
      _record(result.serial);
      pendingSerials.add(result.serial.folderId);
    }
    // Use the just-committed local tree; publication is performed by AppState.
    if (saved.isFolder) {
      parents[saved.id] = destinationId;
      if (restore) {
        folderIds.removeAll(nestedIds);
      } else {
        folderIds.addAll(nestedIds);
      }
    }
    if (favoriteSerial != null) {
      final favorites = <String, OrganessoniumFile>{
        for (final child in favoriteSerial.children)
          child.id: child.toFile(parentPath: '/'),
      }..remove(saved.id);
      favorites.removeWhere((_, child) => contains(child));
      if (restore) {
        if (saved.favorite) {
          favorites[saved.id] = saved;
        }
        if (saved.isFolder) {
          for (final id in nestedIds) {
            final serial = await repository.loadFolder(id);
            for (final child
                in serial?.children ?? const <FolderSerialEntry>[]) {
              if (child.favorite) {
                favorites[child.id] = child.toFile(parentPath: '/');
              }
            }
          }
        }
      }
      results.add(await index.rebuildFavorites(favorites.values));
      pendingSerials.add(favoritesSerialId);
    }
    return TrashRelocation(
      saved,
      results,
      nested?.aggregate ?? FolderSerialAggregate.empty,
      nestedIds,
      standaloneSource,
    );
  }

  Future<Set<String>> subtreeIds(
    String folderId, {
    bool cachedOnly = false,
  }) async {
    final ids = <String>{folderId};
    final pending = [folderId];
    for (var i = 0; i < pending.length; i++) {
      final serial =
          await repository.loadFolder(pending[i]) ??
          (cachedOnly ? null : await readSerial(pending[i]));
      if (serial == null) {
        if (cachedOnly) continue;
        throw LocalizedStateError(
          const AppFailure(AppFailureCode.trashChildUnavailable),
        );
      }
      _record(serial);
      for (final child in serial.children.where((child) => child.isFolder)) {
        if (ids.add(child.id)) {
          pending.add(child.id);
        }
      }
    }
    return ids;
  }
}
