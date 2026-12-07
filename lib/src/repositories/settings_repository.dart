import '../models/app_settings.dart';
import '../storage/local_database.dart';
import '../storage/secure_token_store.dart';

class SettingsRepository {
  SettingsRepository(this._database, this._tokenStore);

  final LocalDatabase _database;
  final SecureTokenStore _tokenStore;

  Future<AppSettings> load() async {
    final prefs = await _database.loadPreferences();
    final token = await _tokenStore.readBotToken();
    return AppSettings.fromPreferences(prefs, botToken: token);
  }

  Future<void> save(AppSettings settings) async {
    await _database.savePreferences(settings.toPreferences());
    if (settings.botToken.trim().isNotEmpty) {
      await _tokenStore.writeBotToken(settings.botToken);
    }
  }

  Future<void> clearToken() {
    return _tokenStore.deleteBotToken();
  }
}
