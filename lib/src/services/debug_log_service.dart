import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum DiagnosticScreen {
  startup,
  setup,
  files,
  devices,
  favorites,
  transfers,
  background,
}

/// Private diagnostics store. Records are projected onto safe fields before I/O.
class DebugLogService {
  DebugLogService({Directory? directory}) : _directoryOverride = directory;

  static final instance = DebugLogService();
  static const _fileLimit = 128 * 1024;
  static const _bufferLimit = 48;
  static const _reportLimit = 48;
  static const _repeatWindow = Duration(seconds: 3);
  static final _eventPattern = RegExp(r'^[a-z][a-z0-9_.]{0,63}$');
  static final _typePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
  static final _versionPattern = RegExp(r'^\d[0-9.+-]{0,39}$');
  static final _framePattern = RegExp(
    r'\b(?:package:(?:organessonium|flutter)/[a-zA-Z0-9_/]{1,96}\.dart|dart:[a-z_]{1,28})'
    r':\d{1,7}(?::\d{1,5})?(?=[\s)]|$)',
  );
  static const _counterFields = {
    'count',
    'rootEntries',
    'archivedThreads',
    'orphanMetadataCandidates',
    'orphanPayloadCandidates',
    'operationSequence',
    'elapsedMs',
    'statusCode',
    'pageReads',
    'messageReads',
    'attachmentReads',
    'posts',
    'deletes',
  };

  final Directory? _directoryOverride;
  final _pending = <Map<String, Object?>>[];
  final _recent = <String, DateTime>{};
  Future<void> _writes = Future<void>.value();
  Timer? _timer;
  Duration _flushInterval = const Duration(seconds: 2);
  String _origin = 'app';
  String _version = 'unknown';
  DiagnosticScreen screen = DiagnosticScreen.startup;
  bool overlay = false;
  int _suppressed = 0;
  int _discarded = 0;
  int _writeFailures = 0;

  void markWorker() {
    _origin = 'worker';
    screen = DiagnosticScreen.background;
  }

  Future<void> loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final value = '${info.version}+${info.buildNumber}';
      if (_versionPattern.hasMatch(value)) _version = value;
    } catch (error, stack) {
      await log('diagnostics.version', error: error, stackTrace: stack);
    }
  }

  Future<Directory> get _directory async {
    final directory =
        _directoryOverride ??
        Directory(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'OrganessoniumData',
            'Diagnostics',
          ),
        );
    return directory.create(recursive: true);
  }

  Future<String> get localLogPath async =>
      p.join((await _directory).path, '$_origin.jsonl');

  static String safeErrorType(Object error) {
    final name = error.runtimeType.toString();
    return _typePattern.hasMatch(name) ? name : 'Error';
  }

  static List<String> safeFrames(StackTrace? stackTrace) {
    if (stackTrace == null) return const [];
    return _framePattern
        .allMatches(stackTrace.toString())
        .take(10)
        .map((match) => match.group(0)!)
        .toList(growable: false);
  }

  Future<void> log(
    String event, {
    Map<String, Object?> fields = const {},
    Object? error,
    StackTrace? stackTrace,
  }) async {
    if (error == null && stackTrace == null) return;
    _record(
      event,
      fields,
      error == null ? 'Error' : safeErrorType(error),
      safeFrames(stackTrace),
    );
  }

  Future<void> writeBatch(List<Map<String, Object?>> records) {
    for (final record in records) {
      final event = record['event'];
      if (event is String) _record(event, record, null, const []);
    }
    return flush();
  }

  /// Record a legacy download recovery without identifying the file or thread.
  void recordDownloadListingFallback(int missingMessages) {
    _record(
      'download.legacy_listing.direct_404',
      {'count': missingMessages},
      null,
      const [],
    );
  }

  /// Buffers diagnostics that contain only operation categories and counters.
  void recordStorageMutation(String event, Map<String, int> counters) {
    _record(event, counters, null, const []);
  }

  void _record(
    String event,
    Map<String, Object?> fields,
    String? errorType,
    List<String> stack,
  ) {
    final now = DateTime.now().toUtc();
    final operation = _eventPattern.hasMatch(event)
        ? event
        : 'diagnostics.event';
    final route = overlay ? '${screen.name}.overlay' : screen.name;
    if (errorType != null) {
      final signature = '$operation/$route/$errorType/${stack.firstOrNull}';
      final last = _recent[signature];
      if (last != null && now.difference(last) < _repeatWindow) {
        _suppressed++;
        return;
      }
      _recent.remove(signature);
      _recent[signature] = now;
      if (_recent.length > _bufferLimit) _recent.remove(_recent.keys.first);
    }
    if (_pending.length == _bufferLimit) {
      _pending.removeAt(0);
      _discarded++;
    }
    _pending.add({
      'ts': now.toIso8601String(),
      'version': _version,
      'event': operation,
      'screen': route,
      'errorType': ?errorType,
      if (errorType != null) 'stack': stack,
      for (final field in _counterFields)
        if (fields[field] is int) field: fields[field],
    });
    _timer ??= Timer(_flushInterval, () => unawaited(flush()));
  }

  /// Changes the cadence for new batches, preserving explicit flushes.
  void setFlushInterval(Duration interval) => _flushInterval = interval;

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return _writes;
    final payload = utf8.encode('${_pending.map(jsonEncode).join('\n')}\n');
    _pending.clear();
    return _writes = _writes.then((_) async {
      try {
        final file = File(await localLogPath);
        if (await file.exists() &&
            await file.length() + payload.length > _fileLimit) {
          final previous = File('${file.path}.1');
          if (await previous.exists()) await previous.delete();
          await file.rename(previous.path);
        }
        await file.writeAsBytes(payload, mode: FileMode.append, flush: true);
      } catch (_) {
        // Logging must not take down the app on a full or unavailable volume.
        _writeFailures++;
      }
    });
  }

  /// Builds the same bounded, redacted text that the user can later share.
  Future<String> reportText() async {
    await flush();
    final directory = await _directory;
    final records = <String>[];
    for (final name in [
      'app.jsonl.1',
      'app.jsonl',
      'worker.jsonl.1',
      'worker.jsonl',
    ]) {
      final file = File(p.join(directory.path, name));
      try {
        if (await file.exists() && await file.length() <= _fileLimit) {
          records.addAll(await file.readAsLines());
        }
      } on PathNotFoundException {
        // A worker can rotate its file while the report is being opened.
        continue;
      }
    }
    // JSON lines start with the UTC timestamp, which orders records across engines.
    records.sort();
    final start = records.length > _reportLimit
        ? records.length - _reportLimit
        : 0;
    return [
      'Organessonium diagnostic report',
      'Version: $_version',
      'Suppressed: $_suppressed | Dropped: $_discarded | Write failures: $_writeFailures',
      ...records.skip(start),
    ].join('\n');
  }
}
