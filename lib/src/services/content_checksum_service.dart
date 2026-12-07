import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException;

import '../models/content_checksums.dart';

class ContentChecksumService {
  const ContentChecksumService();

  static const _channel = MethodChannel('organessonium/upload_checksums');
  static bool _androidChannelMissing = false;

  Future<String> wholeFileSha256(File file) async {
    final native = await _androidHash<String>('whole', file);
    if (native != null) return native;
    final path = file.path;
    return Isolate.run(
      () async => (await sha256.bind(File(path).openRead()).first).toString(),
    );
  }

  Future<ContentChecksums> compute(
    File file,
    int chunkSizeBytes, {
    void Function(String)? onFirstChunk,
  }) async {
    if (chunkSizeBytes < 1) throw ArgumentError.value(chunkSizeBytes);
    var reported = false;
    void report(String hash) {
      if (reported) return;
      reported = true;
      onFirstChunk?.call(hash);
    }

    if (Platform.isAndroid && !_androidChannelMissing) {
      if (onFirstChunk != null) {
        // The first range can finish while the native worker hashes the rest.
        _androidHash<String>('first', file, chunkSizeBytes).then((hash) {
          if (hash != null) report(hash);
        }).ignore();
      }
      final native = await _androidHash<Object>(
        'manifest',
        file,
        chunkSizeBytes,
      );
      if (native != null) {
        final checksums = ContentChecksums.fromJson(native);
        checksums.validate(await file.length());
        report(checksums.chunks.first);
        return checksums;
      }
    }

    final firstChunk = onFirstChunk == null ? null : RawReceivePort(report);
    try {
      final checksums = await _computeInWorker(
        file.path,
        chunkSizeBytes,
        firstChunk?.sendPort,
      );
      report(checksums.chunks.first);
      return checksums;
    } finally {
      firstChunk?.close();
    }
  }

  Future<T?> _androidHash<T>(String method, File file, [int? chunkSize]) async {
    if (!Platform.isAndroid || _androidChannelMissing) return null;
    try {
      return await _channel.invokeMethod<T>(method, {
        'path': file.path,
        'chunkSize': ?chunkSize,
      });
    } on MissingPluginException {
      // The WorkManager engine has no Activity channel. Use the Dart worker.
      _androidChannelMissing = true;
      return null;
    }
  }

  Future<void> verifyFile(File file, ContentChecksums expected) async {
    expected.validate(await file.length());
    final actual = await compute(file, expected.chunkSizeBytes);
    for (var i = 0; i < expected.chunks.length; i++) {
      if (actual.chunks[i] != expected.chunks[i]) {
        throw const ContentChecksumMismatch(part: true);
      }
    }
    if (actual.sha256 != expected.sha256) {
      throw const ContentChecksumMismatch(part: false);
    }
  }

  Future<void> verifyPart(File file, String expected, int expectedBytes) async {
    if (await file.length() != expectedBytes) {
      throw const ContentChecksumMismatch(part: true);
    }
    final hash = (await compute(file, max(1, expectedBytes))).sha256;
    if (hash != expected) throw const ContentChecksumMismatch(part: true);
  }
}

Future<ContentChecksums> _computeInWorker(
  String path,
  int chunkSize,
  SendPort? firstChunk,
) => Isolate.run(() => _compute(path, chunkSize, firstChunk));

Future<ContentChecksums> _compute(
  String path,
  int chunkSize,
  SendPort? firstChunk,
) async {
  final input = await File(path).open();
  final length = await input.length();
  final buffer = Uint8List(1024 * 1024);
  final wholeResult = _HashResult();
  final whole = sha256.startChunkedConversion(wholeResult);
  var chunkResult = _HashResult();
  var chunk = sha256.startChunkedConversion(chunkResult);
  final chunks = <String>[];
  var chunkBytes = 0, consumed = 0;
  try {
    while (true) {
      final read = await input.readInto(buffer);
      if (read == 0) break;
      consumed += read;
      whole.add(Uint8List.sublistView(buffer, 0, read));
      var offset = 0;
      while (offset < read) {
        final take = min(chunkSize - chunkBytes, read - offset);
        chunk.add(Uint8List.sublistView(buffer, offset, offset + take));
        chunkBytes += take;
        offset += take;
        if (chunkBytes == chunkSize) {
          chunk.close();
          final digest = chunkResult.value.toString();
          if (chunks.isEmpty) firstChunk?.send(digest);
          chunks.add(digest);
          chunkResult = _HashResult();
          chunk = sha256.startChunkedConversion(chunkResult);
          chunkBytes = 0;
        }
      }
    }
    if (consumed != length) {
      throw const FormatException('The upload source changed during hashing.');
    }
    chunk.close();
    if (chunkBytes != 0 || chunks.isEmpty) {
      chunks.add(chunkResult.value.toString());
    }
    whole.close();
    return ContentChecksums(
      sha256: wholeResult.value.toString(),
      chunkSizeBytes: chunkSize,
      chunks: chunks,
    );
  } finally {
    buffer.fillRange(0, buffer.length, 0);
    await input.close();
  }
}

class _HashResult implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
