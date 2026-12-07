import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../../models/folder_serial.dart';
import '../folder_serial_codec.dart';
import 'metadata_codec.dart';

class SerialMetadataTransport {
  SerialMetadataTransport(this.codec);

  static const _backgroundDecodeThreshold = 64 * 1024;
  final MetadataCodec codec;

  Future<Uint8List> encode(List<int> serial) async => Uint8List.fromList(
    utf8.encode(
      await codec.encode(
        jsonEncode({
          'schemaVersion': 1,
          'entryType': 'folderSerialData',
          'data': base64.encode(serial),
        }),
      ),
    ),
  );

  Future<Uint8List> decode(Uint8List stored) async {
    if (_isRaw(stored)) return stored;
    final plaintext = await _decrypt(stored);
    return plaintext.length >= _backgroundDecodeThreshold
        ? compute(_validatedSerialBytes, plaintext, debugLabel: 'decode-serial')
        : _validatedSerialBytes(plaintext);
  }

  Future<FolderSerial> decodeFolder(
    Uint8List stored, [
    FolderSerialCodec folderCodec = const FolderSerialCodec(),
  ]) async {
    if (_isRaw(stored)) {
      return stored.length >= _backgroundDecodeThreshold
          ? compute(
              folderCodec.decodeFolder,
              stored,
              debugLabel: 'decode-folder-serial',
            )
          : folderCodec.decodeFolder(stored);
    }
    final plaintext = await _decrypt(stored);
    final input = (plaintext, folderCodec);
    // Large serials need JSON parsing and canonical Base64 validation before
    // the OSER parser. Run all three on the same worker.
    return plaintext.length >= _backgroundDecodeThreshold
        ? compute(
            _decodeFolderPlaintext,
            input,
            debugLabel: 'decode-folder-serial',
          )
        : _decodeFolderPlaintext(input);
  }

  bool _isRaw(Uint8List stored) =>
      stored.length >= 4 &&
      stored[0] == 0x4f &&
      stored[1] == 0x53 &&
      stored[2] == 0x45 &&
      stored[3] == 0x52;

  Future<String> _decrypt(Uint8List stored) async {
    String text;
    try {
      text = utf8.decode(stored, allowMalformed: false);
    } on FormatException {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    return codec.decode(text, requireEncrypted: true);
  }

  static Uint8List _serialBytes(String plaintext) {
    final json = MetadataCodec.parseObject(plaintext);
    if (json['schemaVersion'] != 1 ||
        json['entryType'] != 'folderSerialData' ||
        json['data'] is! String) {
      throw const MetadataCodecException(MetadataError.invalidFormat);
    }
    return decodeCanonicalBase64(json['data'] as String);
  }

  static Uint8List _validatedSerialBytes(String plaintext) {
    final bytes = _serialBytes(plaintext);
    _decodeAuthenticatedFolder(bytes, const FolderSerialCodec());
    return bytes;
  }

  static FolderSerial _decodeFolderPlaintext(
    (String, FolderSerialCodec) input,
  ) => _decodeAuthenticatedFolder(_serialBytes(input.$1), input.$2);

  static FolderSerial _decodeAuthenticatedFolder(
    Uint8List bytes,
    FolderSerialCodec folderCodec,
  ) {
    try {
      return folderCodec.decodeFolder(bytes);
    } on FormatException {
      throw const MetadataCodecException(MetadataError.invalidPlaintextJson);
    }
  }
}
