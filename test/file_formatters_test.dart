import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/utils/file_formatters.dart';

void main() {
  test('UTC and system-local representations display the same upload time', () {
    final systemTime = DateTime(2026, 9, 8, 23, 45);
    expect(FileFormatters.dateTime(systemTime.toUtc()), '08/09/2026 23:45');
    expect(FileFormatters.shortDate(systemTime.toUtc()), '08/09/2026');
    expect(FileFormatters.dateTime(systemTime), '08/09/2026 23:45');
  });
}
