import 'dart:convert';

enum EncryptionMode { standard, custom }

class EncryptionMetadata {
  const EncryptionMetadata({
    required this.version,
    required this.mode,
    required this.salt,
    this.keyId,
  });

  const EncryptionMetadata.legacy()
    : version = 0,
      mode = EncryptionMode.standard,
      salt = '',
      keyId = null;

  final int version;
  final EncryptionMode mode;
  final String salt;
  final String? keyId;

  bool get isLegacy => version == 0;

  bool get isValid {
    if (isLegacy) {
      return true;
    }
    final cleanKeyId = keyId?.trim() ?? '';
    return version == 1 &&
        hasValidSalt &&
        (mode == EncryptionMode.custom || cleanKeyId.isEmpty);
  }

  bool get hasValidSalt {
    final value = salt.trim();
    if (value.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(value)) {
      return false;
    }
    try {
      return base64Url.decode(base64Url.normalize(value)).length == 16;
    } on FormatException {
      return false;
    }
  }

  Map<String, Object?> toJson() {
    if (isLegacy) {
      return const <String, Object?>{};
    }
    if (!isValid) {
      throw const FormatException('Invalid encryption metadata.');
    }
    final cleanKeyId = keyId?.trim();
    return <String, Object?>{
      'version': version,
      'mode': mode.name,
      'salt': salt.trim(),
      if (mode == EncryptionMode.custom &&
          cleanKeyId != null &&
          cleanKeyId.isNotEmpty)
        'keyId': cleanKeyId,
    };
  }

  factory EncryptionMetadata.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('Invalid encryption metadata object.');
    }
    final rawVersion = value['version'];
    if (rawVersion == null) {
      throw const FormatException('Missing encryption version.');
    }
    if (rawVersion is! int) {
      throw const FormatException('Invalid encryption version.');
    }
    final version = rawVersion;
    if (version != 1) {
      throw const FormatException('Unsupported encryption version.');
    }

    final modeName = value['mode']?.toString().trim().toLowerCase() ?? '';
    final mode = EncryptionMode.values.where((item) => item.name == modeName);
    if (mode.isEmpty) {
      throw const FormatException('Invalid encryption mode.');
    }
    final metadata = EncryptionMetadata(
      version: version,
      mode: mode.first,
      salt: value['salt']?.toString().trim() ?? '',
      keyId: _nullableString(value['keyId']),
    );
    if (!metadata.isValid) {
      throw const FormatException('Invalid encryption metadata.');
    }
    return metadata;
  }

  @override
  bool operator ==(Object other) {
    return other is EncryptionMetadata &&
        other.version == version &&
        other.mode == mode &&
        other.salt == salt &&
        other.keyId == keyId;
  }

  @override
  int get hashCode => Object.hash(version, mode, salt, keyId);
}

String? _nullableString(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}
