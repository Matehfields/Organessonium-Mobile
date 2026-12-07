import 'dart:typed_data';

/// Ephemeral playback data. Never stored in a serial or a transfer checkpoint.
class VideoStreamChunk {
  const VideoStreamChunk({
    required this.messageId,
    required this.name,
    required this.url,
    required this.attachmentBytes,
    required this.plaintextBytes,
    this.attachmentId = '',
    this.sha256,
  });
  final String messageId;
  final String name;
  final String url;
  final int attachmentBytes;
  final int plaintextBytes;
  final String attachmentId;
  final String? sha256;
  Map<String, Object> toPlatform() => {
    'messageId': messageId,
    if (attachmentId.isNotEmpty) 'attachmentId': attachmentId,
    'name': name,
    'url': url,
    'attachmentBytes': attachmentBytes,
    'plaintextBytes': plaintextBytes,
    'sha256': ?sha256,
  };
}

class VideoStreamSource {
  VideoStreamSource({
    required this.fileId,
    required this.threadId,
    required this.chunks,
    required this.mimeType,
    this.role = 1,
    this.key,
    this.salt,
  }) {
    if (chunks.isEmpty || chunks.any((c) => c.plaintextBytes <= 0)) {
      throw const FormatException('Video has an invalid chunk index.');
    }
  }
  final String fileId;
  final String threadId;
  final List<VideoStreamChunk> chunks;
  final String mimeType;
  final int role;
  final Uint8List? key;
  final Uint8List? salt;
  Future<void> Function()? releaseRead;
  Future<void>? _closing;
  Future<void> close() => _closing ??= () async {
    clearKey();
    await releaseRead?.call();
  }();
  int get length => chunks.fold(0, (sum, c) => sum + c.plaintextBytes);
  Map<String, Object> toPlatform(int prefetch) => {
    'chunks': chunks.map((c) => c.toPlatform()).toList(),
    'mimeType': mimeType,
    'role': role,
    'prefetch': prefetch.clamp(0, 6),
    'key': ?key,
    'salt': ?salt,
  };
  void clearKey() => key?.fillRange(0, key!.length, 0);
}
