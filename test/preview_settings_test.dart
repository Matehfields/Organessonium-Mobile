import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';

void main() {
  test(
    'preview concurrency defaults to one and persists values from one to eight',
    () {
      expect(const AppSettings().previewLoadConcurrency, 1);

      for (var concurrency = 1; concurrency <= 8; concurrency++) {
        final settings = AppSettings(previewLoadConcurrency: concurrency);
        final restored = AppSettings.fromPreferences(
          settings.toPreferences(),
          botToken: '',
        );
        expect(restored.previewLoadConcurrency, concurrency);
      }
    },
  );

  test('preview concurrency is clamped when preferences are invalid', () {
    final low = AppSettings.fromPreferences(const {
      'previewLoadConcurrency': '0',
    }, botToken: '');
    final high = AppSettings.fromPreferences(const {
      'previewLoadConcurrency': '99',
    }, botToken: '');
    final malformed = AppSettings.fromPreferences(const {
      'previewLoadConcurrency': 'fast',
    }, botToken: '');

    expect(low.previewLoadConcurrency, 1);
    expect(high.previewLoadConcurrency, 8);
    expect(malformed.previewLoadConcurrency, 1);
  });
}
