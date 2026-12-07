import 'package:crypto/crypto.dart' as crypto;

/// The desktop Checksums de conteúdo V1 contract, over original plaintext.
class ContentChecksums {
  ContentChecksums({
    required this.sha256,
    required this.chunkSizeBytes,
    required List<String> chunks,
  }) : chunks = List.unmodifiable(chunks) {
    if (chunkSizeBytes <= 0 ||
        !_validHash(sha256) ||
        chunks.isEmpty ||
        chunks.any((value) => !_validHash(value))) {
      throw const FormatException('Invalid content checksums V1 manifest.');
    }
  }

  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static bool _validHash(String value) =>
      value.length == 64 && _hash.hasMatch(value);
  final String sha256;
  final int chunkSizeBytes;
  final List<String> chunks;

  void validate(int sizeBytes, {int? chunkCount}) {
    final count = sizeBytes == 0
        ? 1
        : (sizeBytes + chunkSizeBytes - 1) ~/ chunkSizeBytes;
    if (sizeBytes < 0 ||
        chunks.length != count ||
        (chunkCount != null && count != chunkCount)) {
      throw const FormatException(
        'Content checksums do not match the file layout.',
      );
    }
    if (sizeBytes == 0) {
      final empty = crypto.sha256.convert(const <int>[]).toString();
      if (sha256 != empty || chunks.single != empty) {
        throw const FormatException('Invalid empty-file content checksums.');
      }
    }
  }

  int chunkLength(int index, int sizeBytes) {
    validate(sizeBytes);
    if (index < 0 || index >= chunks.length) {
      throw RangeError.index(index, chunks);
    }
    return index == chunks.length - 1
        ? sizeBytes - index * chunkSizeBytes
        : chunkSizeBytes;
  }

  Map<String, Object> toJson() => {
    'version': 1,
    'algorithm': 'SHA-256',
    'sha256': sha256,
    'chunkSizeBytes': chunkSizeBytes,
    'chunks': chunks,
  };

  factory ContentChecksums.fromJson(Object? value) {
    if (value is! Map ||
        value['version'] is! int ||
        value['version'] != 1 ||
        value['algorithm'] != 'SHA-256' ||
        value['sha256'] is! String ||
        value['chunkSizeBytes'] is! int ||
        value['chunks'] is! List ||
        (value['chunks'] as List).any((hash) => hash is! String)) {
      throw const FormatException('Invalid or unsupported content checksums.');
    }
    return ContentChecksums(
      sha256: value['sha256'] as String,
      chunkSizeBytes: value['chunkSizeBytes'] as int,
      chunks: (value['chunks'] as List).cast<String>(),
    );
  }

  static ContentChecksums? read(Map json) => json.containsKey('checksums')
      ? ContentChecksums.fromJson(json['checksums'])
      : null;

  static void verifyBytes(List<int> bytes, String expected) {
    if (crypto.sha256.convert(bytes).toString() != expected) {
      throw const ContentChecksumMismatch(part: true);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ContentChecksums &&
      sha256 == other.sha256 &&
      chunkSizeBytes == other.chunkSizeBytes &&
      chunks.length == other.chunks.length &&
      List.generate(
        chunks.length,
        (i) => chunks[i] == other.chunks[i],
      ).every((same) => same);
  @override
  int get hashCode =>
      Object.hash(sha256, chunkSizeBytes, Object.hashAll(chunks));
}

/// Never carries expected/actual hashes or plaintext into logs.
class ContentChecksumMismatch implements Exception {
  const ContentChecksumMismatch({required this.part});
  final bool part;
  @override
  String toString() => part
      ? 'Checksum do chunk divergente. / Chunk checksum mismatch.'
      : 'Checksum do arquivo divergente. / File checksum mismatch.';
}
