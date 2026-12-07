import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/discord_limits.dart';

class ArchivePart {
  const ArchivePart({
    required this.file,
    required this.index,
    required this.isTemporary,
  });

  final File file;
  final int index;
  final bool isTemporary;
}

class ArchiveSplitResult {
  const ArchiveSplitResult({required this.parts, this.tempDirectory});

  final List<ArchivePart> parts;
  final Directory? tempDirectory;

  Future<void> cleanup() async {
    final dir = tempDirectory;
    if (dir == null) {
      return;
    }
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}

class ArchiveSplitter {
  static const splitBytes = discordMaxChunkSizeBytes;

  Future<ArchiveSplitResult> split(
    File source, {
    int maxPartBytes = splitBytes,
  }) async {
    if (maxPartBytes <= 0 || maxPartBytes > splitBytes) {
      throw ArgumentError.value(maxPartBytes, 'maxPartBytes');
    }
    final length = await source.length();
    if (length <= maxPartBytes) {
      return ArchiveSplitResult(
        parts: [ArchivePart(file: source, index: 1, isTemporary: false)],
      );
    }

    final baseTemp = await getTemporaryDirectory();
    final tempDir = await Directory(
      p.join(
        baseTemp.path,
        'organessonium_split_${DateTime.now().microsecondsSinceEpoch}',
      ),
    ).create(recursive: true);

    final parts = <ArchivePart>[];
    final input = await source.open();
    var index = 1;
    var remaining = length;
    try {
      while (remaining > 0) {
        final partLength = remaining < maxPartBytes ? remaining : maxPartBytes;
        final buffer = Uint8List(partLength);
        var offset = 0;
        while (offset < partLength) {
          final read = await input.readInto(buffer, offset, partLength);
          if (read == 0) {
            break;
          }
          offset += read;
        }
        if (offset == 0) {
          break;
        }
        final bytes = offset == partLength
            ? buffer
            : Uint8List.sublistView(buffer, 0, offset);
        parts.add(await _writePart(source, tempDir, index++, bytes));
        remaining -= offset;
      }
    } finally {
      await input.close();
    }

    if (parts.isEmpty) {
      await tempDir.delete(recursive: true);
      throw FileSystemException(
        'Nao foi possivel ler o arquivo para dividir em partes.',
        source.path,
      );
    }
    return ArchiveSplitResult(parts: parts, tempDirectory: tempDir);
  }

  Future<ArchivePart> _writePart(
    File source,
    Directory tempDir,
    int index,
    List<int> bytes,
  ) async {
    final name =
        '${p.basename(source.path)}.${index.toString().padLeft(3, '0')}';
    final file = File(p.join(tempDir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return ArchivePart(file: file, index: index, isTemporary: true);
  }
}
