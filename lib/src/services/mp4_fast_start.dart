import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'debug_log_service.dart';
import 'video_network_priority.dart';

class PreparedVideoUpload {
  const PreparedVideoUpload(this.file, this.applied, [this.temporary]);
  final File file;
  final bool applied;
  final Directory? temporary;
  Future<void> dispose() async {
    final directory = temporary;
    if (directory != null && await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}

/// Conservative ISO-BMFF relocation, matching the desktop's container contract.
/// Codec data is copied verbatim. Unsupported containers keep the source file.
class Mp4FastStart {
  static const maximumMoovBytes = 32 * 1024 * 1024;
  static const _top = {'ftyp', 'free', 'skip', 'wide', 'mdat', 'moov'};
  static const _containers = {
    'moov',
    'trak',
    'mdia',
    'minf',
    'stbl',
    'edts',
    'dinf',
    'udta',
    'meta',
  };
  static Future<PreparedVideoUpload> prepare(
    File original, {
    CancelToken? cancelToken,
    Directory? temporaryRoot,
  }) async {
    if (p.extension(original.path).toLowerCase() != '.mp4') {
      return PreparedVideoUpload(original, false);
    }
    Directory? temporary;
    RandomAccessFile? input;
    try {
      cancelToken?.checkVideoCancellation();
      input = await original.open();
      final length = await input.length();
      final boxes = <_Mp4Box>[];
      for (var offset = 0; offset < length;) {
        cancelToken?.checkVideoCancellation();
        await input.setPosition(offset);
        final header = await _exact(input, 8);
        final data = ByteData.sublistView(header);
        final size32 = data.getUint32(0);
        final type = String.fromCharCodes(header.sublist(4, 8));
        final headerSize = size32 == 1 ? 16 : 8;
        final size = size32 == 0
            ? length - offset
            : size32 == 1
            ? ByteData.sublistView(await _exact(input, 8)).getUint64(0)
            : size32;
        if (size < headerSize ||
            size > length - offset ||
            boxes.length >= 100000) {
          throw const FormatException('Invalid MP4 boxes.');
        }
        boxes.add(_Mp4Box(type, offset, size, headerSize, size32 == 0));
        offset += size;
      }
      final moovs = boxes.where((b) => b.type == 'moov').toList();
      final mdats = boxes.where((b) => b.type == 'mdat').toList();
      if (moovs.length != 1 || mdats.isEmpty || boxes.first.type != 'ftyp') {
        throw const FormatException('Unsupported MP4 structure.');
      }
      final moov = moovs.single;
      if (moov.offset < mdats.first.offset) {
        return PreparedVideoUpload(original, false);
      }
      if (boxes.any((b) => !_top.contains(b.type)) ||
          moov.size > maximumMoovBytes ||
          moov.toEnd) {
        throw const FormatException('Unsupported MP4 structure.');
      }
      await input.setPosition(moov.offset);
      final metadata = await _exact(input, moov.size);
      final ordered = boxes.where((b) => b != moov).toList();
      ordered.insert(ordered.indexWhere((b) => b.type == 'mdat'), moov);
      final relocated = <int, int>{};
      var position = 0;
      for (final box in ordered) {
        relocated[box.offset] = position;
        position += box.size;
      }
      final tables = await _patch(
        metadata,
        moov.header,
        metadata.length,
        mdats,
        relocated,
        0,
        cancelToken,
      );
      if (tables == 0) {
        throw const FormatException('MP4 has no sample offset table.');
      }
      final root = temporaryRoot ?? await getTemporaryDirectory();
      temporary = await root.createTemp('organessonium_faststart_');
      final outputFile = File(
        p.join(temporary.path, p.basename(original.path)),
      );
      final output = await outputFile.open(mode: FileMode.writeOnly);
      try {
        final buffer = Uint8List(128 * 1024);
        for (final box in ordered) {
          cancelToken?.checkVideoCancellation();
          if (box == moov) {
            await output.writeFrom(metadata);
            continue;
          }
          await input.setPosition(box.offset);
          var remaining = box.size;
          while (remaining > 0) {
            cancelToken?.checkVideoCancellation();
            final take = remaining.clamp(0, buffer.length);
            var read = 0;
            while (read < take) {
              final received = await input.readInto(buffer, read, take);
              if (received == 0) {
                throw const FormatException('Truncated MP4.');
              }
              read += received;
            }
            await output.writeFrom(buffer, 0, take);
            remaining -= take;
          }
        }
        await output.flush();
        if (await output.length() != length) {
          throw const FormatException('MP4 relocation changed its size.');
        }
      } finally {
        await output.close();
      }
      return PreparedVideoUpload(outputFile, true, temporary);
    } catch (error) {
      if (temporary != null && await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
      if (error is DioException && CancelToken.isCancel(error)) {
        rethrow;
      }
      cancelToken?.checkVideoCancellation();
      await DebugLogService.instance.log(
        'video.faststart.fallback',
        error: const FormatException(
          'Unsupported MP4; original upload preserved.',
        ),
      );
      return PreparedVideoUpload(original, false);
    } finally {
      await input?.close();
    }
  }

  static Future<Uint8List> _exact(RandomAccessFile input, int size) async {
    final buffer = Uint8List(size);
    var offset = 0;
    while (offset < size) {
      final read = await input.readInto(buffer, offset, size);
      if (read == 0) {
        throw const FormatException('Truncated MP4.');
      }
      offset += read;
    }
    return buffer;
  }

  static Future<int> _patch(
    Uint8List bytes,
    int start,
    int end,
    List<_Mp4Box> mdats,
    Map<int, int> relocated,
    int depth,
    CancelToken? token,
  ) async {
    if (depth > 32 || start > end) {
      throw const FormatException('Invalid MP4 nesting.');
    }
    final data = ByteData.sublistView(bytes);
    var tables = 0;
    var boxCount = 0;
    for (var pos = start; pos < end;) {
      token?.checkVideoCancellation();
      if (++boxCount > 100000 || end - pos < 8) {
        throw const FormatException('Invalid MP4 box.');
      }
      final size32 = data.getUint32(pos);
      final type = String.fromCharCodes(bytes.sublist(pos + 4, pos + 8));
      final header = size32 == 1 ? 16 : 8;
      if (end - pos < header) {
        throw const FormatException('Invalid MP4 header.');
      }
      final size = size32 == 0
          ? end - pos
          : size32 == 1
          ? data.getUint64(pos + 8)
          : size32;
      if (size < header || size > end - pos) {
        throw const FormatException('Invalid MP4 box size.');
      }
      final payload = pos + header;
      final boxEnd = pos + size;
      if (const {
        'cmov',
        'mvex',
        'saio',
        'iloc',
        'tfhd',
        'trun',
      }.contains(type)) {
        throw const FormatException('Unsupported MP4 offsets.');
      }
      if (type == 'stco' || type == 'co64') {
        final entrySize = type == 'stco' ? 4 : 8;
        if (boxEnd - payload < 8 || bytes[payload] != 0) {
          throw const FormatException('Invalid MP4 offset table.');
        }
        final count = data.getUint32(payload + 4);
        if (count * entrySize != boxEnd - payload - 8) {
          throw const FormatException('Truncated MP4 offset table.');
        }
        for (var n = 0; n < count; n++) {
          if (n % 4096 == 0) {
            token?.checkVideoCancellation();
            await Future<void>.delayed(Duration.zero);
          }
          final entry = payload + 8 + n * entrySize;
          final old = entrySize == 4
              ? data.getUint32(entry)
              : data.getUint64(entry);
          final matching = mdats.where(
            (m) => old >= m.offset + m.header && old < m.offset + m.size,
          );
          if (matching.isEmpty) {
            throw const FormatException('MP4 offset is outside media data.');
          }
          final mdat = matching.first;
          final updated = old + relocated[mdat.offset]! - mdat.offset;
          if (updated < 0 || (entrySize == 4 && updated > 0xffffffff)) {
            throw const FormatException('MP4 offset overflow.');
          }
          if (entrySize == 4) {
            data.setUint32(entry, updated);
          } else {
            data.setUint64(entry, updated);
          }
        }
        tables++;
      } else if (_containers.contains(type)) {
        tables += await _patch(
          bytes,
          payload + (type == 'meta' ? 4 : 0),
          boxEnd,
          mdats,
          relocated,
          depth + 1,
          token,
        );
      }
      pos = boxEnd;
      if (boxCount % 64 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return tables;
  }
}

class _Mp4Box {
  const _Mp4Box(this.type, this.offset, this.size, this.header, this.toEnd);
  final String type;
  final int offset;
  final int size;
  final int header;
  final bool toEnd;
}
