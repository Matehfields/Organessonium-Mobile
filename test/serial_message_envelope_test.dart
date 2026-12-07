import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/serial_message_envelope.dart';

void main() {
  const hash =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  test('encodes in a stable compact schema and parses it', () {
    const envelope = SerialMessageEnvelope(
      folderId: 'root',
      folderName: 'Álbuns da família',
      sha256: hash,
    );

    expect(
      envelope.encode(),
      '{"schema":1,"entryType":"folderSerial","folderId":"root",'
      '"folderName":"Álbuns da família","sha256":"$hash"}',
    );
    final parsed = SerialMessageEnvelope.tryParse(envelope.encode());
    expect(parsed?.folderId, 'root');
    expect(parsed?.folderName, 'Álbuns da família');
    expect(parsed?.sha256, hash);
  });

  test('accepts legacy messages without a folder name', () {
    final parsed = SerialMessageEnvelope.tryParse(
      '{"schema":1,"entryType":"folderSerial","folderId":"root",'
      '"sha256":"$hash"}',
    );

    expect(parsed?.folderId, 'root');
    expect(parsed?.folderName, isEmpty);
    expect(parsed?.sha256, hash);
  });

  test('fits a Unicode folder name inside Discord message content', () {
    final folderName = SerialMessageEnvelope.folderNameForMessage(
      folderId: 'root',
      folderName: List.filled(2100, 'á').join(),
      sha256: hash,
    );
    final encoded = SerialMessageEnvelope(
      folderId: 'root',
      folderName: folderName,
      sha256: hash,
    ).encode();

    expect(
      encoded.length,
      lessThanOrEqualTo(SerialMessageEnvelope.maxDiscordContentLength),
    );
    expect(folderName, isNotEmpty);
  });

  test('rejects unrelated, incomplete and malformed messages', () {
    expect(SerialMessageEnvelope.tryParse('not-json'), isNull);
    expect(
      SerialMessageEnvelope.tryParse(
        '{"schema":1,"entryType":"file","folderId":"root",'
        '"sha256":"$hash"}',
      ),
      isNull,
    );
    expect(
      SerialMessageEnvelope.tryParse(
        '{"schema":1,"entryType":"folderSerial","folderId":"root",'
        '"sha256":"short"}',
      ),
      isNull,
    );
  });
}
