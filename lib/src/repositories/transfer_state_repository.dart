import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/persistent_transfer_state.dart';
import '../utils/path_rules.dart';

class TransferStateRepository {
  Directory? _root;
  final Map<String, Future<void>> _writeQueues = {};
  final Set<String> _deletedTransferIds = {};

  Future<Directory> get transfersDirectory async {
    if (_root != null) {
      return _root!;
    }
    final base = await getApplicationDocumentsDirectory();
    return _root = await Directory(
      p.join(base.path, 'OrganessoniumData', 'Transfers'),
    ).create(recursive: true);
  }

  Future<List<PersistentTransferState>> list() async {
    final dir = await transfersDirectory;
    if (!await dir.exists()) {
      return const [];
    }
    final states = <PersistentTransferState>[];
    await for (final entity in dir.list()) {
      if (entity is! File ||
          p.extension(entity.path).toLowerCase() != '.json') {
        continue;
      }
      try {
        final decoded = jsonDecode(await entity.readAsString());
        if (decoded is Map) {
          states.add(
            PersistentTransferState.fromJson(
              decoded.map((key, value) => MapEntry(key.toString(), value)),
              stateFilePath: entity.path,
            ),
          );
        }
      } on PayloadLayoutException {
        rethrow;
      } catch (_) {
        // Corrupted state files are ignored here; cleanup can remove them later.
      }
    }
    states.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return states;
  }

  Future<List<PersistentTransferState>> interrupted() async {
    final states = await list();
    return states.where((state) => !state.isTerminal).toList();
  }

  Future<PersistentTransferState> save(PersistentTransferState state) async {
    final path = state.stateFilePath.isNotEmpty
        ? state.stateFilePath
        : await _statePathFor(state);
    final next = state.copyWith(stateFilePath: path);
    final previous = _writeQueues[next.transferId] ?? Future<void>.value();
    final queued = previous.then((_) => _writeAtomic(next));
    late final Future<void> tracked;
    tracked = queued.whenComplete(() {
      if (identical(_writeQueues[next.transferId], tracked)) {
        _writeQueues.remove(next.transferId);
      }
    });
    _writeQueues[next.transferId] = tracked;
    await tracked;
    return next;
  }

  Future<void> delete(PersistentTransferState state) async {
    _deletedTransferIds.add(state.transferId);
    // Finish any atomic replacement before deleting its final JSON.
    final pendingWrite = _writeQueues[state.transferId];
    if (pendingWrite != null) {
      try {
        await pendingWrite;
      } catch (_) {
        // A failed checkpoint must not prevent clearing its remaining file.
      }
    }
    final path = state.stateFilePath.isNotEmpty
        ? state.stateFilePath
        : await _statePathFor(state);
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
    final temporary = File('$path.tmp');
    if (await temporary.exists()) await temporary.delete();
    if (state.tempPath.isNotEmpty) {
      final directory = Directory(state.tempPath);
      final name = p.basename(directory.path);
      final roots = [
        await getTemporaryDirectory(),
        await getApplicationDocumentsDirectory(),
      ];
      if ((name.startsWith('organessonium_encrypt_') ||
              name.startsWith('organessonium_decrypt_')) &&
          roots.any(
            (root) => p.isWithin(root.absolute.path, directory.absolute.path),
          ) &&
          await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }

  Future<void> clearWhere(
    bool Function(PersistentTransferState state) test,
  ) async {
    await Future.wait(
      _writeQueues.values.toList().map((write) => write.catchError((_) {})),
    );
    final states = await list();
    for (final state in states.where(test)) {
      await delete(state);
    }
  }

  Future<String> _statePathFor(PersistentTransferState state) async {
    final dir = await transfersDirectory;
    final baseName = PathRules.cleanFileName(
      state.fileName.isEmpty ? state.transferId : state.fileName,
    );
    final safeId = state.transferId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return p.join(dir.path, '${baseName}_$safeId.json');
  }

  Future<void> _writeAtomic(PersistentTransferState state) async {
    if (_deletedTransferIds.contains(state.transferId)) return;
    final target = File(state.stateFilePath);
    await target.parent.create(recursive: true);
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(state.toPrettyJson(), flush: true);
    await temp.rename(target.path);
  }
}
