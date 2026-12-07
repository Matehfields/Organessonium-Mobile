import 'dart:convert';
import 'dart:typed_data';

import '../models/encryption_metadata.dart';
import '../models/folder_serial.dart';
import '../models/organessonium_file.dart';

class FolderSerialCodec {
  const FolderSerialCodec();

  static const _folderMagic = <int>[0x4f, 0x53, 0x45, 0x52]; // OSER

  Uint8List encodeFolder(FolderSerial serial, {int schemaVersion = 3}) {
    if (schemaVersion < 1 || schemaVersion > folderSerialSchemaVersion) {
      throw FormatException(
        'Unsupported folder serial version: $schemaVersion',
      );
    }
    final writer = _BinaryWriter()..bytes(_folderMagic);
    writer.uint16(schemaVersion);
    writer.uint8(serial.kind.index);
    writer.int64(serial.generatedAt.toUtc().millisecondsSinceEpoch);
    writer.string(serial.folderId);
    writer.string(serial.parentFolderId);
    writer.string(serial.folderName);
    _writeAggregate(writer, serial.aggregate);
    writer.uint32(serial.children.length);
    for (final child in serial.children) {
      var flags = child.isFolder ? 1 : 0;
      if (child.favorite) flags |= 1 << 1;
      if (schemaVersion >= 2) {
        if (child.deviceType == OrganessoniumDeviceType.phone) flags |= 1 << 2;
        if (child.deviceType == OrganessoniumDeviceType.pc) flags |= 1 << 3;
      }
      writer.uint8(flags);
      writer.string(child.id);
      writer.string(child.namesMessageId);
      writer.string(child.parentFolderId);
      writer.string(child.name);
      writer.string(child.threadId);
      writer.string(child.mimeType);
      writer.int64(child.uploadedAt.toUtc().millisecondsSinceEpoch);
      writer.string(child.previewMessageId);
      if (schemaVersion >= 3) {
        _writeEncryption(writer, child.encryption);
      }
      writer.string(child.folderColor);
      if (schemaVersion >= 4) {
        writer.int64(child.sizeBytes);
      }
    }
    return writer.takeBytes();
  }

  FolderSerial decodeFolder(Uint8List bytes) {
    final reader = _BinaryReader(bytes)..expect(_folderMagic);
    final version = reader.uint16();
    if (version < 1 || version > folderSerialSchemaVersion) {
      throw FormatException('Unsupported folder serial version: $version');
    }
    final kindIndex = reader.uint8();
    if (kindIndex >= FolderSerialKind.values.length) {
      throw const FormatException('Invalid folder serial kind.');
    }
    final generatedAt = DateTime.fromMillisecondsSinceEpoch(
      reader.int64(),
      isUtc: true,
    );
    final folderId = reader.string();
    final parentFolderId = reader.string();
    final folderName = reader.string();
    final aggregate = _readAggregate(reader);
    final childCount = reader.uint32();
    final children = <FolderSerialEntry>[];
    for (var index = 0; index < childCount; index++) {
      final flags = reader.uint8();
      children.add(
        FolderSerialEntry(
          id: reader.string(),
          namesMessageId: reader.string(),
          parentFolderId: reader.string(),
          name: reader.string(),
          threadId: reader.string(),
          mimeType: reader.string(),
          uploadedAt: DateTime.fromMillisecondsSinceEpoch(
            reader.int64(),
            isUtc: true,
          ),
          previewMessageId: reader.string(),
          encryption: version >= 3
              ? _readEncryption(reader)
              : const EncryptionMetadata.legacy(),
          folderColor: reader.string(),
          sizeBytes: version >= 4 ? reader.int64() : 0,
          type: flags & 1 == 1
              ? OrganessoniumEntryType.folder
              : OrganessoniumEntryType.file,
          deviceType: version < 2
              ? null
              : flags & (1 << 2) != 0
              ? OrganessoniumDeviceType.phone
              : flags & (1 << 3) != 0
              ? OrganessoniumDeviceType.pc
              : null,
          favorite: flags & (1 << 1) != 0,
        ),
      );
    }
    reader.expectEnd();
    return FolderSerial(
      folderId: folderId,
      parentFolderId: parentFolderId,
      folderName: folderName,
      generatedAt: generatedAt,
      aggregate: aggregate,
      children: List.unmodifiable(children),
      kind: FolderSerialKind.values[kindIndex],
    );
  }

  ({String folderId, String folderName}) decodeFolderIdentity(Uint8List bytes) {
    final reader = _BinaryReader(bytes)..expect(_folderMagic);
    final version = reader.uint16();
    if (version < 1 || version > folderSerialSchemaVersion) {
      throw FormatException('Unsupported folder serial version: $version');
    }
    final kindIndex = reader.uint8();
    if (kindIndex >= FolderSerialKind.values.length) {
      throw const FormatException('Invalid folder serial kind.');
    }
    reader.int64();
    final folderId = reader.string();
    reader.string();
    final folderName = reader.string();
    return (folderId: folderId, folderName: folderName);
  }

  void _writeEncryption(_BinaryWriter writer, EncryptionMetadata encryption) {
    if (!encryption.isValid) {
      throw const FormatException('Invalid encryption metadata.');
    }
    writer.uint16(encryption.version);
    if (encryption.isLegacy) {
      return;
    }
    writer.uint8(encryption.mode.index);
    writer.string(encryption.salt.trim());
    if (encryption.mode == EncryptionMode.custom) {
      writer.string(encryption.keyId?.trim() ?? '');
    }
  }

  EncryptionMetadata _readEncryption(_BinaryReader reader) {
    final version = reader.uint16();
    if (version == 0) {
      return const EncryptionMetadata.legacy();
    }
    if (version != 1) {
      throw const FormatException('Unsupported encryption version.');
    }
    final modeIndex = reader.uint8();
    if (modeIndex >= EncryptionMode.values.length) {
      throw const FormatException('Invalid encryption mode.');
    }
    final mode = EncryptionMode.values[modeIndex];
    final salt = reader.string();
    final keyId = mode == EncryptionMode.custom ? reader.string().trim() : '';
    final metadata = EncryptionMetadata(
      version: version,
      mode: mode,
      salt: salt,
      keyId: keyId.isEmpty ? null : keyId,
    );
    if (!metadata.isValid) {
      throw const FormatException('Invalid encryption metadata.');
    }
    return metadata;
  }

  void _writeAggregate(_BinaryWriter writer, FolderSerialAggregate aggregate) {
    writer.int64(aggregate.totalItems);
    writer.int64(aggregate.fileCount);
    writer.int64(aggregate.folderCount);
    writer.int64(aggregate.totalBytes);
    writer.int64(aggregate.imageCount);
    writer.int64(aggregate.videoCount);
    final keys = aggregate.typeCounts.keys.toList()..sort();
    writer.uint32(keys.length);
    for (final key in keys) {
      writer.string(key);
      writer.int64(aggregate.typeCounts[key] ?? 0);
    }
  }

  FolderSerialAggregate _readAggregate(_BinaryReader reader) {
    final totalItems = reader.int64();
    final fileCount = reader.int64();
    final folderCount = reader.int64();
    final totalBytes = reader.int64();
    final imageCount = reader.int64();
    final videoCount = reader.int64();
    final typeCount = reader.uint32();
    final types = <String, int>{};
    for (var index = 0; index < typeCount; index++) {
      types[reader.string()] = reader.int64();
    }
    return FolderSerialAggregate(
      totalItems: totalItems,
      fileCount: fileCount,
      folderCount: folderCount,
      totalBytes: totalBytes,
      imageCount: imageCount,
      videoCount: videoCount,
      typeCounts: Map.unmodifiable(types),
    );
  }
}

class _BinaryWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void bytes(List<int> value) => _builder.add(value);

  void uint8(int value) => _builder.add(<int>[value & 0xff]);

  void uint16(int value) {
    final data = ByteData(2)..setUint16(0, value, Endian.little);
    _builder.add(data.buffer.asUint8List());
  }

  void uint32(int value) {
    final data = ByteData(4)..setUint32(0, value, Endian.little);
    _builder.add(data.buffer.asUint8List());
  }

  void int64(int value) {
    final data = ByteData(8)..setInt64(0, value, Endian.little);
    _builder.add(data.buffer.asUint8List());
  }

  void string(String value) {
    final encoded = utf8.encode(value);
    uint32(encoded.length);
    _builder.add(encoded);
  }

  Uint8List takeBytes() => _builder.takeBytes();
}

class _BinaryReader {
  _BinaryReader(this._bytes);

  final Uint8List _bytes;
  int _offset = 0;

  void expect(List<int> expected) {
    final actual = _read(expected.length);
    for (var index = 0; index < expected.length; index++) {
      if (actual[index] != expected[index]) {
        throw const FormatException('Invalid serial signature.');
      }
    }
  }

  int uint8() => _read(1).first;

  int uint16() {
    final data = _byteData(2);
    return data.getUint16(0, Endian.little);
  }

  int uint32() {
    final data = _byteData(4);
    return data.getUint32(0, Endian.little);
  }

  int int64() {
    final data = _byteData(8);
    return data.getInt64(0, Endian.little);
  }

  String string() {
    final length = uint32();
    return utf8.decode(_read(length), allowMalformed: false);
  }

  void expectEnd() {
    if (_offset != _bytes.length) {
      throw const FormatException('Unexpected trailing serial data.');
    }
  }

  ByteData _byteData(int length) {
    final data = _read(length);
    return ByteData.sublistView(data);
  }

  Uint8List _read(int length) {
    if (length < 0 || _offset + length > _bytes.length) {
      throw const FormatException('Truncated serial data.');
    }
    final value = Uint8List.sublistView(_bytes, _offset, _offset + length);
    _offset += length;
    return value;
  }
}
