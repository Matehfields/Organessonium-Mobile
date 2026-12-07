import '../config/discord_limits.dart';
import 'storage_layout.dart';

const storageJournalFolderId = 'storage-v2';

class SharedStorageRecord {
  SharedStorageRecord(
    this.json, {
    required this.messageId,
    required this.channelId,
  }) {
    validate();
  }
  final Map<String, dynamic> json;
  final String messageId;
  final String channelId;
  String get type => json['entryType'] as String;
  BigInt get order =>
      BigInt.parse((json['legacyNamesMessageId'] ?? messageId) as String);
  String text(String key) => json[key] as String;

  void validate() {
    if (json['schemaVersion'] != 1 ||
        json['schemaVersion'] is! int ||
        BigInt.tryParse(messageId) == null ||
        (json.containsKey('legacyNamesMessageId') &&
            (json['legacyNamesMessageId'] is! String ||
                BigInt.tryParse(json['legacyNamesMessageId']) == null))) {
      throw const FormatException('Unsupported storage journal record.');
    }
    void requiredText(String key) {
      if (json[key] is! String || (json[key] as String).trim().isEmpty) {
        throw FormatException('Invalid storage record field: $key.');
      }
    }

    switch (json['entryType']) {
      case 'storageControl':
        requiredText('storageId');
        requiredText('ownerId');
        StorageLayout.shared(json['storageId']).validate();
        if (json['layoutVersion'] != 2) {
          throw const FormatException('Unsupported pool control.');
        }
      case 'storageThread':
        for (final key in [
          'storageId',
          'ownerId',
          'threadId',
          'controlMessageId',
        ]) {
          requiredText(key);
        }
        StorageLayout.shared(json['storageId']).validate();
        if (json['layoutVersion'] != 2 ||
            !['open', 'closed'].contains(json['state']) ||
            json['revision'] is! int ||
            json['members'] is! List) {
          throw const FormatException('Invalid shared storage catalog.');
        }
        final members = json['members'] as List;
        final ids = <String>{};
        if (members.length > DiscordLimits.maxFilesPerSharedThread) {
          throw const FormatException('Shared storage capacity exceeded.');
        }
        for (final member in members) {
          if (member is! Map ||
              member['fileId'] is! String ||
              (member['fileId'] as String).trim().isEmpty ||
              !ids.add(member['fileId']) ||
              member['pendingVersions'] is! List ||
              (member['pendingVersions'] as List).any(
                (v) => v is! String || v.trim().isEmpty,
              )) {
            throw const FormatException('Invalid shared storage member.');
          }
        }
      case 'storageReference':
        for (final key in ['scope', 'fileId', 'ownerId']) {
          requiredText(key);
        }
        if (!['live', 'released'].contains(json['state'])) {
          throw const FormatException('Invalid reference state.');
        }
        _validatePayloads(json['payloads']);
      case 'storageCleanup':
        for (final key in ['operationId', 'fileId', 'scope']) {
          requiredText(key);
        }
        _validatePayloads(json['payloads']);
      case 'storageCleanupApplied':
        requiredText('operationId');
      case 'storageMutation':
        for (final key in ['operationId', 'fileId', 'ownerId']) {
          requiredText(key);
        }
        if (!['pending', 'completed'].contains(json['state'])) {
          throw const FormatException('Invalid mutation state.');
        }
      case 'storageBatchPlan':
        requiredText('batchId');
        requiredText('threadId');
        final parts = json['parts'];
        if (parts is! List || parts.isEmpty || parts.length > 10) {
          throw const FormatException('Invalid batch plan.');
        }
        final names = <String>{};
        for (final part in parts) {
          if (part is! Map ||
              [
                'fileId',
                'versionId',
                'filename',
              ].any((k) => part[k] is! String || (part[k] as String).isEmpty) ||
              !names.add(part['filename']) ||
              !['original', 'preview', 'video480p'].contains(part['role']) ||
              part['index'] is! int ||
              part['count'] is! int ||
              part['index'] < 0 ||
              part['index'] >= part['count'] ||
              part['sizeBytes'] is! int ||
              part['sizeBytes'] <= 0 ||
              part['sizeBytes'] > DiscordLimits.attachmentBytes) {
            throw const FormatException('Invalid planned attachment.');
          }
        }
      case 'storageBatchReceipt':
        requiredText('batchId');
        requiredText('threadId');
        requiredText('messageId');
        final attachments = json['attachments'];
        if (attachments is! List ||
            attachments.isEmpty ||
            attachments.length > 10) {
          throw const FormatException('Invalid batch receipt.');
        }
        final ids = <String>{}, names = <String>{};
        for (final a in attachments) {
          if (a is! Map ||
              a['filename'] is! String ||
              a['attachmentId'] is! String ||
              (a['attachmentId'] as String).isEmpty ||
              !ids.add(a['attachmentId']) ||
              !names.add(a['filename']) ||
              a['sizeBytes'] is! int ||
              a['sizeBytes'] <= 0) {
            throw const FormatException('Invalid batch receipt attachment.');
          }
        }
      default:
        throw const FormatException(
          'Unknown storage journal record; writes and cleanup blocked.',
        );
    }
  }
}

void _validatePayloads(Object? value) {
  if (value is! List) {
    throw const FormatException('Missing payload references.');
  }
  for (final item in value) {
    if (item is! Map ||
        item['fileId'] is! String ||
        item['threadId'] is! String ||
        (item['threadId'] as String).isEmpty ||
        item['attachments'] is! List) {
      throw const FormatException('Invalid payload reference.');
    }
    if (item['storage'] != null) {
      StorageLayout.fromJson(item['storage']);
    }
    for (final ref in item['attachments'] as List) {
      AttachmentReference.fromJson(ref);
    }
  }
}

/// Replay uses logical snowflakes, while callers paginate by physical IDs.
class SharedStorageJournal {
  final catalog = <String, SharedStorageRecord>{};
  final references = <String, SharedStorageRecord>{};
  final cleanups = <String, SharedStorageRecord>{};
  final applied = <String>{};
  final mutations = <String, SharedStorageRecord>{};
  final plans = <String, SharedStorageRecord>{};
  final receipts = <String, SharedStorageRecord>{};

  void apply(Iterable<SharedStorageRecord> records) {
    final sorted = records.toList()
      ..sort((a, b) {
        final logical = a.order.compareTo(b.order);
        return logical != 0
            ? logical
            : BigInt.parse(a.messageId).compareTo(BigInt.parse(b.messageId));
      });
    for (final r in sorted) {
      switch (r.type) {
        case 'storageThread':
          catalog[r.text('storageId')] = r;
        case 'storageReference':
          references[r.text('scope')] = r;
        case 'storageCleanup':
          cleanups[r.text('operationId')] = r;
        case 'storageCleanupApplied':
          applied.add(r.text('operationId'));
        case 'storageMutation':
          if (r.json['state'] == 'completed') {
            mutations.remove(r.text('operationId'));
          } else {
            mutations.putIfAbsent(r.text('operationId'), () => r);
          }
        case 'storageBatchPlan':
          plans[r.text('batchId')] = r;
        case 'storageBatchReceipt':
          receipts[r.text('batchId')] = r;
      }
    }
  }

  bool fenced(String fileId) => cleanups.values.any(
    (r) => r.json['fileId'] == fileId && r.json['scope'] == 'file:$fileId',
  );
}
