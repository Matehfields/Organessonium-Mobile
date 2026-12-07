import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/app_settings.dart';

void main() {
  test('transfer notification preference defaults to enabled', () {
    final restored = AppSettings.fromPreferences(const {});

    expect(restored.transferNotificationsEnabled, isTrue);
  });

  test('transfer notification preference persists when disabled', () {
    const settings = AppSettings(transferNotificationsEnabled: false);

    final restored = AppSettings.fromPreferences(settings.toPreferences());

    expect(restored.transferNotificationsEnabled, isFalse);
  });
}
