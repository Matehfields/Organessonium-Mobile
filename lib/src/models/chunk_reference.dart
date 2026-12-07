/// Persistent Discord payload identity. Indices are zero-based; ORGAESGC
/// remains one-based at the encryption boundary.
class ChunkReference {
  const ChunkReference({
    required this.index,
    required this.messageId,
    required this.attachmentId,
  });

  final int index;
  final String messageId;
  final String attachmentId;

  Map<String, Object> toJson() => {
    'index': index,
    'messageId': messageId,
    'attachmentId': attachmentId,
  };

  factory ChunkReference.fromJson(Object? value) {
    if (value is! Map ||
        value['index'] is! int ||
        value['messageId'] is! String ||
        value['attachmentId'] is! String) {
      throw const FormatException('Invalid chunkRefs reference.');
    }
    return ChunkReference(
      index: value['index'] as int,
      messageId: value['messageId'] as String,
      attachmentId: value['attachmentId'] as String,
    );
  }

  /// Presence, including JSON null, selects the new layout and must validate.
  static List<ChunkReference>? read(Map json) {
    if (!json.containsKey('chunkRefs')) return null;
    final value = json['chunkRefs'];
    if (value is! List) {
      throw const FormatException('chunkRefs must be an array.');
    }
    final legacy = json['chunks'];
    if (legacy is List && legacy.any((id) => id is! String)) {
      throw const FormatException('Invalid legacy chunks beside chunkRefs.');
    }
    return validate(
      value.map(ChunkReference.fromJson).toList(),
      legacyMessages: legacy is List ? legacy.cast<String>() : null,
    );
  }

  static List<ChunkReference> validate(
    List<ChunkReference> references, {
    List<String>? legacyMessages,
    int? totalChunks,
    bool partial = false,
  }) {
    if (!partial && references.isEmpty) {
      throw const FormatException('chunkRefs is empty.');
    }
    final ordered = List<ChunkReference>.of(references)
      ..sort((a, b) => a.index.compareTo(b.index));
    final indices = <int>{};
    final identities = <String>{};
    for (var position = 0; position < ordered.length; position++) {
      final ref = ordered[position];
      if (ref.index < 0 ||
          (!partial && ref.index != position) ||
          (totalChunks != null && ref.index >= totalChunks) ||
          ref.messageId.trim().isEmpty ||
          ref.attachmentId.trim().isEmpty ||
          !indices.add(ref.index) ||
          !identities.add(ref.attachmentId)) {
        throw const FormatException(
          'Invalid chunkRefs index or attachment identity.',
        );
      }
    }
    if (legacyMessages != null && legacyMessages.isNotEmpty) {
      if (legacyMessages.length != ordered.length ||
          legacyMessages.toSet().length != legacyMessages.length) {
        throw const FormatException(
          'chunks and chunkRefs describe different layouts.',
        );
      }
      for (var i = 0; i < ordered.length; i++) {
        if (legacyMessages[i] != ordered[i].messageId) {
          throw const FormatException(
            'chunks and chunkRefs describe different layouts.',
          );
        }
      }
    }
    return List.unmodifiable(ordered);
  }

  @override
  bool operator ==(Object other) =>
      other is ChunkReference &&
      other.index == index &&
      other.messageId == messageId &&
      other.attachmentId == attachmentId;
  @override
  int get hashCode => Object.hash(index, messageId, attachmentId);
}
