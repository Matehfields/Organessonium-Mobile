import 'dart:convert';
import '../storage/local_database.dart';

class VideoProgressRecord {
  const VideoProgressRecord(this.seconds, this.duration, this.updatedAt);
  final double seconds;
  final double duration;
  final DateTime updatedAt;
  double resumeFor(double currentDuration) {
    if (!seconds.isFinite ||
        !duration.isFinite ||
        seconds < 0 ||
        duration <= 0 ||
        currentDuration <= 0 ||
        seconds >= duration * .95 ||
        (duration - currentDuration).abs() >
            (duration * .01).clamp(5, double.infinity)) {
      return 0;
    }
    return seconds.clamp(0, currentDuration);
  }

  static VideoProgressRecord? parse(String value) {
    try {
      final json = jsonDecode(value) as Map;
      final seconds = (json['seconds'] as num).toDouble();
      final duration = (json['duration'] as num).toDouble();
      final date = DateTime.parse(json['updatedAt'] as String);
      if (!seconds.isFinite ||
          !duration.isFinite ||
          seconds < 0 ||
          duration <= 0 ||
          seconds > duration) {
        return null;
      }
      return VideoProgressRecord(seconds, duration, date);
    } catch (_) {
      return null;
    }
  }
}

/// Small local records only; playback bytes never enter SQLite.
class VideoProgressRepository {
  VideoProgressRepository(this._database);
  final LocalDatabase _database;
  int _generation = 0;
  final Map<String, int> _fileGenerations = {};
  Future<void> _queue = Future.value();
  (int, int) stamp(String fileId) =>
      (_generation, _fileGenerations[fileId] ?? 0);
  Future<VideoProgressRecord?> load(String fileId) async {
    final db = await _database.database;
    final rows = await db.query(
      'preferences',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['videoProgress:$fileId'],
    );
    if (rows.isEmpty) {
      return null;
    }
    final record = VideoProgressRecord.parse(rows.single['value'] as String);
    if (record == null ||
        DateTime.now().difference(record.updatedAt).inDays > 180) {
      await db.delete(
        'preferences',
        where: 'key = ?',
        whereArgs: ['videoProgress:$fileId'],
      );
      return null;
    }
    return record;
  }

  Future<void> save(
    String fileId,
    (int, int) stamp,
    double seconds,
    double duration,
  ) {
    final next = _queue.then((_) async {
      if (stamp != this.stamp(fileId) ||
          !seconds.isFinite ||
          !duration.isFinite ||
          duration <= 0) {
        return;
      }
      final completed = seconds >= duration * .95;
      await _database.savePreferences({
        'videoProgress:$fileId': jsonEncode({
          'seconds': completed ? 0 : seconds.clamp(0, duration),
          'duration': duration,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        }),
      });
    });
    _queue = next.catchError((Object _) {});
    return _queue;
  }

  Future<void> remove(String fileId) {
    _fileGenerations[fileId] = (_fileGenerations[fileId] ?? 0) + 1;
    return _enqueueDelete('key = ?', ['videoProgress:$fileId']);
  }

  Future<void> clearOnLogout() {
    _generation++;
    return _enqueueDelete('key LIKE ?', ['videoProgress:%']);
  }

  Future<void> _enqueueDelete(String where, List<Object?> args) {
    _queue = _queue
        .then((_) async {
          final db = await _database.database;
          await db.delete('preferences', where: where, whereArgs: args);
        })
        .catchError((Object _) {});
    return _queue;
  }
}
