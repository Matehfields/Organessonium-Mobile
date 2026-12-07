import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

String newStorageId() => const Uuid().v4().replaceAll('-', '');

abstract class SharedStorageLocalStore {
  Future<String> get ownerId;
  Future<T> exclusive<T>(String account, Future<T> Function() action);
  Future<Map<String, dynamic>?> read(String account, String key);
  Future<void> write(String account, String key, Map<String, dynamic> value);
  Future<void> remove(String account, String key);
  Future<Map<String, Map<String, dynamic>>> intents(
    String account, {
    String? prefix,
  });
}

/// Separate database: a writer waiting on Discord never blocks the UI cache DB.
/// SQLite serializes foreground and WorkManager engines. Intents are flushed
/// outside its transaction so an interrupted POST always has durable identity.
class SqliteSharedStorageLocalStore implements SharedStorageLocalStore {
  SqliteSharedStorageLocalStore({Directory? directory})
    : _directory = directory?.create(recursive: true);
  static final _queues = <String, Future<void>>{};
  static final Object _zoneKey = Object();
  Future<Directory>? _directory;
  Future<Database>? _database;
  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await (await db).close();
    }
  }

  Future<Directory> get _dir => _directory ??= () async {
    final base = await getApplicationSupportDirectory();
    return Directory(
      p.join(base.path, 'shared-storage-v2'),
    ).create(recursive: true);
  }();
  Future<Database> get _db => _database ??= (() async => openDatabase(
    p.join((await _dir).path, 'writers.db'),
    version: 1,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE installation (id INTEGER PRIMARY KEY, owner TEXT NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE writers (account TEXT PRIMARY KEY, marker INTEGER NOT NULL)',
      );
    },
  ))();

  @override
  Future<String> get ownerId async {
    final db = await _db;
    await db.rawInsert(
      'INSERT OR IGNORE INTO installation(id,owner) VALUES(1,?)',
      [newStorageId()],
    );
    return (await db.query('installation', where: 'id=1')).single['owner']
        as String;
  }

  @override
  Future<T> exclusive<T>(String account, Future<T> Function() action) async {
    if (Zone.current[_zoneKey] == account) {
      return action();
    }
    final previous = _queues[account] ?? Future<void>.value();
    final done = Completer<void>();
    _queues[account] = done.future;
    await previous;
    try {
      final db = await _db;
      return await db.transaction((txn) async {
        await txn.rawInsert('INSERT OR REPLACE INTO writers VALUES(?,1)', [
          account,
        ]);
        return runZoned(action, zoneValues: {_zoneKey: account});
      }, exclusive: true);
    } finally {
      done.complete();
      if (identical(_queues[account], done.future)) {
        _queues.remove(account);
      }
    }
  }

  Future<File> _file(String account, String key) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch('$account$key')) {
      throw ArgumentError('Invalid intent key');
    }
    return File(p.join((await _dir).path, '${account}_$key.json'));
  }

  @override
  Future<Map<String, dynamic>?> read(String account, String key) async {
    final file = await _file(account, key);
    return await file.exists()
        ? Map<String, dynamic>.from(
            jsonDecode(await file.readAsString()) as Map,
          )
        : null;
  }

  @override
  Future<void> write(
    String account,
    String key,
    Map<String, dynamic> value,
  ) async {
    final file = await _file(account, key);
    final temporary = File('${file.path}.${newStorageId()}.tmp');
    await temporary.writeAsString(jsonEncode(value), flush: true);
    await temporary.rename(file.path);
  }

  @override
  Future<void> remove(String account, String key) async {
    final file = await _file(account, key);
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> intents(
    String account, {
    String? prefix,
  }) async {
    final result = <String, Map<String, dynamic>>{};
    await for (final file in (await _dir).list()) {
      final name = p.basename(file.path);
      if (file is File &&
          name.startsWith('${account}_${prefix ?? ''}') &&
          name.endsWith('.json')) {
        try {
          result[name.substring(
            account.length + 1,
            name.length - 5,
          )] = Map<String, dynamic>.from(
            jsonDecode(await file.readAsString()) as Map,
          );
        } on PathNotFoundException {
          // Read leases can close while their directory is being listed.
        }
      }
    }
    return result;
  }
}
