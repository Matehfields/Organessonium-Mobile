import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/backup_queue_item.dart';
import '../models/gallery_backup_settings.dart';
import '../models/organessonium_file.dart';

class LocalDatabase {
  Database? _database;

  Future<Database> get database async {
    return _database ??= await _open();
  }

  Future<Database> _open() async {
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    final dbPath = p.join(dir.path, 'organessonium.db');
    return openDatabase(
      dbPath,
      version: 17,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE files (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            thread_id TEXT NOT NULL,
            names_message_id TEXT NOT NULL,
            logical_path TEXT NOT NULL,
            parent_folder_id TEXT NOT NULL,
            type TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            mime_type TEXT NOT NULL,
            uploaded_at TEXT NOT NULL,
            version_id TEXT NOT NULL DEFAULT '',
            version_uploaded_at TEXT,
            modified_at TEXT,
            checksum TEXT NOT NULL,
            chunk_ids TEXT NOT NULL,
            chunk_message_ids TEXT NOT NULL,
            chunk_refs_json TEXT,
            storage_json TEXT,
            checksums_json TEXT,
            thumbnail_ref_json TEXT,
            metadata_extensions_json TEXT NOT NULL DEFAULT '{}',
            chunk_count INTEGER NOT NULL,
            batch_id TEXT NOT NULL,
            preview_message_id TEXT NOT NULL,
            video_preview_message_id TEXT NOT NULL,
            video_preview_chunk_message_ids TEXT NOT NULL,
            video_preview_chunk_refs_json TEXT,
            video_preview_size_bytes INTEGER NOT NULL DEFAULT 0,
            encryption_metadata TEXT NOT NULL DEFAULT '',
            cache_local_path TEXT NOT NULL,
            thumbnail_path TEXT NOT NULL,
            status TEXT NOT NULL,
            folder_color TEXT NOT NULL,
            device_type TEXT NOT NULL DEFAULT '',
            favorite INTEGER NOT NULL DEFAULT 0,
            available_offline INTEGER NOT NULL DEFAULT 0,
            previous_versions TEXT NOT NULL DEFAULT '[]',
            updated_at TEXT NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX files_path_idx ON files(logical_path, type, name)',
        );
        await db.execute('''
          CREATE TABLE preferences (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
        await _createBackupQueue(db);
        await _createBackupClaims(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 17) await _createBackupClaims(db);
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN preview_message_id TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 3) {
          await _createBackupQueue(db);
        }
        if (oldVersion < 4) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN video_preview_message_id TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 5) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN video_preview_chunk_message_ids TEXT NOT NULL DEFAULT '[]'",
          );
        }
        if (oldVersion < 6) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN parent_folder_id TEXT NOT NULL DEFAULT 'root'",
          );
        }
        if (oldVersion < 8) {
          await db.execute('DROP TABLE IF EXISTS devices');
        }
        if (oldVersion < 9) {
          await db.execute(
            'ALTER TABLE files ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE files ADD COLUMN available_offline INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 10) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN device_type TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 11) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN encryption_metadata TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 12) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN previous_versions TEXT NOT NULL DEFAULT '[]'",
          );
        }
        if (oldVersion < 13) {
          await db.execute('ALTER TABLE files ADD COLUMN chunk_refs_json TEXT');
          await db.execute(
            'ALTER TABLE files ADD COLUMN video_preview_chunk_refs_json TEXT',
          );
          await db.execute(
            'ALTER TABLE files ADD COLUMN video_preview_size_bytes INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 14) {
          await db.execute(
            "ALTER TABLE files ADD COLUMN version_id TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE files ADD COLUMN version_uploaded_at TEXT',
          );
          await db.execute('ALTER TABLE files ADD COLUMN modified_at TEXT');
        }
        if (oldVersion < 15) {
          await db.execute('ALTER TABLE files ADD COLUMN storage_json TEXT');
          await db.execute(
            'ALTER TABLE files ADD COLUMN thumbnail_ref_json TEXT',
          );
          await db.execute(
            "ALTER TABLE files ADD COLUMN metadata_extensions_json TEXT NOT NULL DEFAULT '{}'",
          );
        }
        if (oldVersion < 16) {
          await db.execute('ALTER TABLE files ADD COLUMN checksums_json TEXT');
        }
      },
      onOpen: (db) => db.transaction((txn) async {
        const marker = 'galleryUploadRecoveryV1';
        final completed = await txn.query(
          'preferences',
          columns: ['key'],
          where: 'key = ?',
          whereArgs: [marker],
        );
        if (completed.isNotEmpty) return;
        await txn.update(
          'backup_queue',
          {'backup_status': 'queued', 'retry_count': 0, 'progress': 0},
          where: 'backup_status = ? AND last_error IN (?, ?, ?)',
          whereArgs: [
            'failed',
            'Bad state: A durable shared upload checkpoint is required.',
            'Bad state: The remote upload reservation is missing.',
            'Bad state: Batch result is uncertain. The confirmed data was preserved for recovery.',
          ],
        );
        await txn.insert('preferences', {'key': marker, 'value': '1'});
      }),
    );
  }

  Future<List<OrganessoniumFile>> listFiles({String? parentFolderId}) async {
    final db = await database;
    final rows = await db.query(
      'files',
      where: parentFolderId == null ? null : 'parent_folder_id = ?',
      whereArgs: parentFolderId == null ? null : [parentFolderId],
      orderBy: 'type DESC, name COLLATE NOCASE',
    );
    return rows.map(OrganessoniumFile.fromMap).toList();
  }

  Future<void> upsertFile(OrganessoniumFile file) async {
    final db = await database;
    await db.insert(
      'files',
      file.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<OrganessoniumFile?> fileById(String id) async {
    final rows = await (await database).query(
      'files',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : OrganessoniumFile.fromMap(rows.first);
  }

  Future<void> upsertFiles(Iterable<OrganessoniumFile> files) async {
    final db = await database;
    final batch = db.batch();
    for (final file in files) {
      batch.insert(
        'files',
        file.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> replaceFiles(Iterable<OrganessoniumFile> files) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('files');
      final batch = txn.batch();
      for (final file in files) {
        batch.insert(
          'files',
          file.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteFile(String id) async {
    final db = await database;
    await db.delete('files', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteFiles(Iterable<String> ids) async {
    final uniqueIds = ids.toSet();
    if (uniqueIds.isEmpty) {
      return;
    }
    final db = await database;
    final batch = db.batch();
    for (final id in uniqueIds) {
      batch.delete('files', where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  Future<Map<String, String>> loadPreferences() async {
    final db = await database;
    final rows = await db.query('preferences');
    return {
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
  }

  Future<void> savePreferences(Map<String, String> values) async {
    final db = await database;
    final batch = db.batch();
    for (final entry in values.entries) {
      batch.insert('preferences', {
        'key': entry.key,
        'value': entry.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<List<BackupQueueItem>> listBackupQueue({
    Set<BackupQueueStatus>? statuses,
    int? limit,
  }) async {
    final db = await database;
    final names = statuses?.map((status) => status.name).toList() ?? const [];
    final placeholders = List.filled(names.length, '?').join(',');
    final rows = await db.query(
      'backup_queue',
      where: names.isEmpty ? null : 'backup_status IN ($placeholders)',
      whereArgs: names.isEmpty ? null : names,
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map(BackupQueueItem.fromMap).toList();
  }

  Future<Set<String>> backupMediaIds() async {
    final db = await database;
    final rows = await db.query('backup_queue', columns: ['media_id']);
    return rows.map((row) => row['media_id'] as String).toSet();
  }

  Future<List<BackupQueueItem>> listEligibleBackupItems(
    GalleryBackupSettings settings, {
    int? limit,
  }) async {
    final types = [
      if (settings.backupPhotos) 'image',
      if (settings.backupVideos) 'video',
    ];
    if (types.isEmpty) return const [];
    final albums = settings.selectedAlbumIds.toSet();
    final db = await database;
    final rows = await db.query(
      'backup_queue',
      where:
          '$_backupEligible AND media_type IN (${_placeholders(types.length)})'
          '${albums.isEmpty ? '' : ' AND album_id IN (${_placeholders(albums.length)})'}',
      whereArgs: [..._backupEligibleStatuses, ...types, ...albums],
      orderBy: 'created_at ASC, id ASC',
      limit: limit,
    );
    return rows.map(BackupQueueItem.fromMap).toList(growable: false);
  }

  static const _backupEligible =
      'backup_status IN (?, ?, ?) AND retry_count < 3 AND NOT EXISTS '
      '(SELECT 1 FROM backup_claims WHERE backup_claims.media_id = backup_queue.media_id)';
  static const _backupEligibleStatuses = ['pending', 'queued', 'failed'];

  static String _placeholders(int length) => List.filled(length, '?').join(',');

  Future<bool> claimBackupItem(BackupQueueItem item, String owner) async {
    final db = await database;
    final processStart = await _backupProcessStart(pid);
    return db.transaction((txn) async {
      final claimed = await txn.update(
        'backup_queue',
        {
          'backup_status': BackupQueueStatus.uploading.name,
          'progress': 0,
          'last_error': '',
        },
        where: 'id = ? AND media_id = ? AND $_backupEligible',
        whereArgs: [item.id, item.mediaId, ..._backupEligibleStatuses],
      );
      if (claimed != 1) return false;
      await txn.insert('backup_claims', {
        'media_id': item.mediaId,
        'owner': owner,
        'process_id': pid,
        'process_start': processStart ?? '',
      });
      return true;
    });
  }

  Future<bool> finishBackupItem(BackupQueueItem item, String owner) async {
    final db = await database;
    return db.transaction((txn) async {
      final released = await txn.delete(
        'backup_claims',
        where: 'media_id = ? AND owner = ?',
        whereArgs: [item.mediaId, owner],
      );
      if (released != 1) return false;
      // Disabling backup may already have removed this exact queue row.
      final updated = await txn.update(
        'backup_queue',
        item.toMap(),
        where: 'id = ? AND media_id = ? AND backup_status = ?',
        whereArgs: [item.id, item.mediaId, BackupQueueStatus.uploading.name],
      );
      return updated == 1;
    });
  }

  Future<void> upsertBackupQueueItem(BackupQueueItem item) async {
    final db = await database;
    await db.insert(
      'backup_queue',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> upsertBackupQueueItems(Iterable<BackupQueueItem> items) async {
    final scanned = items.toList(growable: false);
    if (scanned.isEmpty) return 0;
    final db = await database;
    return db.transaction((txn) async {
      final mediaIds = scanned
          .map((item) => item.mediaId)
          .toList(growable: false);
      final rows = await txn.query(
        'backup_queue',
        where: 'media_id IN (${_placeholders(mediaIds.length)})',
        whereArgs: mediaIds,
      );
      final existing = {
        for (final row in rows)
          row['media_id'] as String: BackupQueueItem.fromMap(row),
      };
      var changed = 0;
      for (final item in scanned) {
        final before = existing[item.mediaId];
        if (before == null) {
          await txn.insert(
            'backup_queue',
            item.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          existing[item.mediaId] = item;
          changed++;
        } else if (item.modifiedAt.isAfter(before.modifiedAt)) {
          changed += await txn.update(
            'backup_queue',
            item.toMap(),
            where:
                'media_id = ? AND backup_status <> ? AND NOT EXISTS '
                '(SELECT 1 FROM backup_claims WHERE backup_claims.media_id = backup_queue.media_id)',
            whereArgs: [item.mediaId, BackupQueueStatus.uploading.name],
          );
        }
      }
      return changed;
    });
  }

  static const _backupScanCursorKey = 'galleryBackupScanCursorV1';

  Future<String?> loadBackupScanCursor() async {
    final db = await database;
    final rows = await db.query(
      'preferences',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_backupScanCursorKey],
    );
    return rows.firstOrNull?['value'] as String?;
  }

  Future<void> saveBackupScanCursor(String value) =>
      savePreferences({_backupScanCursorKey: value});

  Future<BackupQueueSummary> backupQueueSummary() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT backup_status, COUNT(*) AS total
      FROM backup_queue
      GROUP BY backup_status
    ''');
    var uploaded = 0;
    var pending = 0;
    var failed = 0;
    for (final row in rows) {
      final status = row['backup_status'] as String;
      final count = (row['total'] as int?) ?? 0;
      if (status == BackupQueueStatus.uploaded.name) {
        uploaded += count;
      } else if (status == BackupQueueStatus.failed.name) {
        failed += count;
      } else if (status != BackupQueueStatus.skipped.name) {
        pending += count;
      }
    }
    return BackupQueueSummary(
      uploaded: uploaded,
      pending: pending,
      failed: failed,
    );
  }

  Future<void> clearFailedBackupQueue() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'backup_queue',
        where: 'backup_status = ?',
        whereArgs: [BackupQueueStatus.failed.name],
      );
      await txn.delete(
        'preferences',
        where: 'key = ?',
        whereArgs: [_backupScanCursorKey],
      );
    });
  }

  Future<void> clearBackupQueue() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('backup_queue');
      await txn.delete(
        'preferences',
        where: 'key = ?',
        whereArgs: [_backupScanCursorKey],
      );
    });
  }

  Future<void> pauseBackupQueue(bool paused) async {
    final db = await database;
    if (paused) {
      await db.update(
        'backup_queue',
        {'backup_status': BackupQueueStatus.paused.name},
        where: 'backup_status IN (?, ?)',
        whereArgs: [
          BackupQueueStatus.pending.name,
          BackupQueueStatus.queued.name,
        ],
      );
      return;
    }
    await db.update(
      'backup_queue',
      {'backup_status': BackupQueueStatus.queued.name},
      where: 'backup_status = ?',
      whereArgs: [BackupQueueStatus.paused.name],
    );
  }

  Future<void> resetInterruptedBackupQueue() async {
    final db = await database;
    await db.transaction((txn) async {
      for (final claim in await txn.query('backup_claims')) {
        final ownerPid = claim['process_id'] as int;
        final ownerStart = claim['process_start'] as String;
        if (await _backupOwnerIsAlive(ownerPid, ownerStart)) continue;
        await txn.delete(
          'backup_claims',
          where: 'media_id = ? AND owner = ?',
          whereArgs: [claim['media_id'], claim['owner']],
        );
      }
      await txn.update(
        'backup_queue',
        {
          'backup_status': BackupQueueStatus.queued.name,
          'progress': 0,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where:
            'backup_status IN (?, ?) AND NOT EXISTS '
            '(SELECT 1 FROM backup_claims WHERE backup_claims.media_id = backup_queue.media_id)',
        whereArgs: [
          BackupQueueStatus.uploading.name,
          BackupQueueStatus.scanning.name,
        ],
      );
    });
  }

  Future<void> retryExhaustedBackupItems() async {
    final db = await database;
    await db.update(
      'backup_queue',
      {
        'backup_status': BackupQueueStatus.queued.name,
        'retry_count': 0,
        'progress': 0,
      },
      where: 'backup_status = ? AND retry_count >= 3',
      whereArgs: [BackupQueueStatus.failed.name],
    );
  }

  static Future<String?> _backupProcessStart(int processId) async {
    if (!Platform.isAndroid && !Platform.isLinux) return null;
    final stat = await File('/proc/$processId/stat').readAsString();
    final split = stat.lastIndexOf(') ');
    if (split < 0) return null;
    final suffix = stat.substring(split + 2).trim().split(' ');
    return suffix.length > 19 ? suffix[19] : null;
  }

  static Future<bool> _backupOwnerIsAlive(int ownerPid, String start) async {
    try {
      final current = await _backupProcessStart(ownerPid);
      if (current == null) return ownerPid == pid;
      return start.isEmpty || start == current;
    } on FileSystemException catch (error) {
      // ENOENT proves process exit. An inaccessible live process keeps its lease.
      return error.osError?.errorCode != 2;
    }
  }

  static Future<void> _createBackupClaims(DatabaseExecutor db) => db.execute('''
    CREATE TABLE IF NOT EXISTS backup_claims (
      media_id TEXT PRIMARY KEY,
      owner TEXT NOT NULL,
      process_id INTEGER NOT NULL,
      process_start TEXT NOT NULL
    )
  ''');

  Future<void> prunePendingBackupQueueToAlbums(List<String> albumIds) async {
    if (albumIds.isEmpty) {
      return;
    }
    final db = await database;
    final placeholders = List.filled(albumIds.length, '?').join(',');
    await db.delete(
      'backup_queue',
      where: 'backup_status IN (?, ?, ?) AND album_id NOT IN ($placeholders)',
      whereArgs: [
        BackupQueueStatus.pending.name,
        BackupQueueStatus.queued.name,
        BackupQueueStatus.paused.name,
        ...albumIds,
      ],
    );
  }

  static Future<void> _createBackupQueue(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_queue (
        id TEXT PRIMARY KEY,
        media_id TEXT NOT NULL,
        album_id TEXT NOT NULL,
        album_name TEXT NOT NULL,
        file_name TEXT NOT NULL,
        local_path TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        media_type TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        modified_at TEXT NOT NULL,
        backup_status TEXT NOT NULL,
        retry_count INTEGER NOT NULL,
        last_error TEXT NOT NULL,
        uploaded_file_id TEXT NOT NULL,
        thread_id TEXT NOT NULL,
        message_id TEXT NOT NULL,
        thumbnail_path TEXT NOT NULL,
        video_preview_480p_path TEXT NOT NULL,
        progress REAL NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS backup_queue_status_idx '
      'ON backup_queue(backup_status, created_at)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS backup_queue_media_idx '
      'ON backup_queue(media_id)',
    );
  }
}
