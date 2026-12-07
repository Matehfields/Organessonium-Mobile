import 'dart:convert';

class SerialMessageEnvelope {
  const SerialMessageEnvelope({
    required this.folderId,
    this.folderName = '',
    required this.sha256,
  });

  factory SerialMessageEnvelope.named({
    required String folderId,
    required String folderName,
    required String sha256,
  }) => SerialMessageEnvelope(
    folderId: folderId,
    folderName: folderNameForMessage(
      folderId: folderId,
      folderName: folderName.trim().isEmpty ? folderId : folderName.trim(),
      sha256: sha256,
    ),
    sha256: sha256,
  );

  static const int schemaVersion = 1;
  static const String entryType = 'folderSerial';
  static const int maxDiscordContentLength = 2000;

  final String folderId;
  final String folderName;
  final String sha256;

  static String folderNameForMessage({
    required String folderId,
    required String folderName,
    required String sha256,
  }) {
    final codePoints = folderName.runes.toList(growable: false);
    var lower = 0;
    var upper = codePoints.length;
    while (lower < upper) {
      final candidateLength = (lower + upper + 1) ~/ 2;
      final candidate = String.fromCharCodes(codePoints.take(candidateLength));
      final encoded = SerialMessageEnvelope(
        folderId: folderId,
        folderName: candidate,
        sha256: sha256,
      ).encode();
      if (encoded.length <= maxDiscordContentLength) {
        lower = candidateLength;
      } else {
        upper = candidateLength - 1;
      }
    }
    return String.fromCharCodes(codePoints.take(lower));
  }

  String encode() {
    return jsonEncode({
      'schema': schemaVersion,
      'entryType': entryType,
      'folderId': folderId,
      if (folderName.isNotEmpty) 'name': folderName,
      if (folderName.isNotEmpty) 'folderName': folderName,
      'sha256': sha256,
    });
  }

  static SerialMessageEnvelope? tryParse(String content) {
    try {
      final decoded = jsonDecode(content);
      if (decoded is! Map) return null;
      if (decoded['schema'] != schemaVersion ||
          decoded['entryType'] != entryType) {
        return null;
      }
      final folderId = decoded['folderId']?.toString().trim() ?? '';
      final folderName =
          (decoded['name'] ?? decoded['folderName'])?.toString() ?? '';
      final hash = decoded['sha256']?.toString().trim().toLowerCase() ?? '';
      if (folderId.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
        return null;
      }
      return SerialMessageEnvelope(
        folderId: folderId,
        folderName: folderName,
        sha256: hash,
      );
    } on FormatException {
      return null;
    }
  }
}
