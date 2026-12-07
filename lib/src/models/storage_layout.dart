/// Physical storage layout. Independent of metadata and encryption versions.
class StorageLayout {
  const StorageLayout.shared(this.storageId) : mode = 'shared';
  const StorageLayout.dedicated({this.storageId}) : mode = 'dedicated';

  final String mode;
  final String? storageId;
  int get version => 2;
  bool get isShared => mode == 'shared';

  void validate() {
    if ((mode != 'shared' && mode != 'dedicated') ||
        (isShared && !RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(storageId ?? ''))) {
      throw const FormatException('Invalid or unsupported storage layout.');
    }
  }

  Map<String, Object?> toJson() {
    validate();
    return {
      'version': 2,
      'mode': mode,
      if (storageId != null) 'storageId': storageId,
    };
  }

  factory StorageLayout.fromJson(Object? value) {
    if (value is! Map ||
        value['version'] != 2 ||
        value['version'] is! int ||
        (value['storageId'] != null && value['storageId'] is! String)) {
      throw const FormatException('Invalid or unsupported storage layout.');
    }
    final result = switch (value['mode']) {
      'shared' => StorageLayout.shared(value['storageId'] as String?),
      'dedicated' => StorageLayout.dedicated(
        storageId: value['storageId'] as String?,
      ),
      _ => throw const FormatException('Unsupported storage mode.'),
    };
    result.validate();
    return result;
  }

  static StorageLayout? read(Map json) => json.containsKey('storage')
      ? StorageLayout.fromJson(json['storage'])
      : null;

  @override
  bool operator ==(Object other) =>
      other is StorageLayout &&
      mode == other.mode &&
      storageId == other.storageId;
  @override
  int get hashCode => Object.hash(mode, storageId);
}

/// Exact attachment identity inside a payload thread.
class AttachmentReference {
  const AttachmentReference({
    required this.messageId,
    required this.attachmentId,
  });
  final String messageId;
  final String attachmentId;

  void validate() {
    if (messageId.trim().isEmpty || attachmentId.trim().isEmpty) {
      throw const FormatException('Incomplete attachment reference.');
    }
  }

  Map<String, Object> toJson() {
    validate();
    return {'messageId': messageId, 'attachmentId': attachmentId};
  }

  factory AttachmentReference.fromJson(Object? value) {
    if (value is! Map ||
        value['messageId'] is! String ||
        value['attachmentId'] is! String) {
      throw const FormatException('Invalid attachment reference.');
    }
    final result = AttachmentReference(
      messageId: value['messageId'] as String,
      attachmentId: value['attachmentId'] as String,
    );
    result.validate();
    return result;
  }

  static AttachmentReference? read(Map json, String field) =>
      json.containsKey(field)
      ? AttachmentReference.fromJson(json[field])
      : null;

  @override
  bool operator ==(Object other) =>
      other is AttachmentReference &&
      messageId == other.messageId &&
      attachmentId == other.attachmentId;
  @override
  int get hashCode => Object.hash(messageId, attachmentId);
}
