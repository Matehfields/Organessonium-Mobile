import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/l10n/app_locale.dart';
import 'package:organessonium/src/l10n/app_strings.dart';
import 'package:organessonium/src/l10n/localized_error.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/ui/files/files_home_screen.dart';
import 'package:organessonium/src/ui/settings/settings_screen.dart';

import '../tool/stage00_fixture.dart';

Map<String, dynamic> _catalog(String tag) =>
    jsonDecode(File('lib/l10n/app_$tag.arb').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  test(
    'English and Brazilian Portuguese cover the same messages and arguments',
    () {
      final en = _catalog('en');
      final pt = _catalog('pt');
      Iterable<String> messages(Map<String, dynamic> catalog) =>
          catalog.keys.where((key) => !key.startsWith('@'));
      expect(messages(pt), unorderedEquals(messages(en)));
      for (final key in messages(en)) {
        final meta = en['@$key'] as Map<String, dynamic>;
        expect(meta['description'], isNotEmpty, reason: key);
        for (final entry
            in (meta['placeholders'] as Map<String, dynamic>? ??
                    const <String, dynamic>{})
                .entries) {
          final name = entry.key;
          final occurrence = RegExp('\\{${RegExp.escape(name)}\\s*[,}]');
          expect(en[key], matches(occurrence), reason: 'EN $key/$name');
          expect(pt[key], matches(occurrence), reason: 'PT-BR $key/$name');
          expect(
            (entry.value as Map)['type'],
            isNotEmpty,
            reason: '$key/$name',
          );
        }
      }
      final english = appMessages('en');
      final portuguese = appMessages('pt-BR');
      expect(english.itemCount(12103), '12,103 items');
      expect(portuguese.itemCount(12103), '12.103 itens');
      expect(portuguese.itemCount(1), '1 item');
      expect(portuguese.itemCount(0), '0 itens');
      expect(english.selectedAlbums(0), 'All albums');
      expect(portuguese.selectedAlbums(1), '1 álbum selecionado');
      expect(english.transferComplete('download'), 'Download complete');
      expect(portuguese.transferComplete('other'), 'Concluído');
    },
  );

  test('Discord failures keep their status and are translated for display', () {
    final request = RequestOptions(path: '/fixture');
    final error = DiscordRestException.fromDio(
      DioException(
        requestOptions: request,
        response: Response<void>(requestOptions: request, statusCode: 401),
      ),
    );
    expect(error.statusCode, 401);
    expect(
      localizedError(error, appMessages('en')),
      'Invalid or expired token.',
    );
    expect(
      localizedError(error, appMessages('pt-BR')),
      'Token inválido ou expirado.',
    );
    expect(error.toString(), 'Invalid or expired token.');
  });

  testWidgets(
    'system locale follows Android and unsupported locales fall back',
    (tester) async {
      final platform = tester.binding.platformDispatcher;
      platform.localesTestValue = [const Locale('pt', 'BR')];
      addTearDown(platform.clearLocalesTestValue);
      final state = _LanguageFixture('system');
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(notifier: state, child: const OrganessoniumApp()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Arquivos'), findsWidgets);

      platform.localesTestValue = [const Locale('fr', 'CA')];
      await tester.pumpAndSettle();
      expect(find.text('Files'), findsWidgets);

      await state.setLanguage('pt-BR');
      platform.localesTestValue = [const Locale('en', 'US')];
      await tester.pumpAndSettle();
      expect(find.text('Arquivos'), findsWidgets);
    },
  );

  testWidgets(
    'manual language change keeps route, library scroll and transfer',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = _LanguageFixture('pt-BR');
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(notifier: state, child: const OrganessoniumApp()),
      );
      await tester.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byType(FilesHomeScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(scroll, const Offset(0, -320));
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(scroll).position.pixels;
      expect(position, greaterThan(0));
      final transfers = state.transfers;
      final brightness = Theme.of(
        tester.element(find.byType(FilesHomeScreen)),
      ).brightness;

      await tester.tap(find.byTooltip('Menu').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Configurações').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inglês').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('Language').hitTestable(), findsOneWidget);
      expect(state.settings.language, 'en');
      expect(state.transfers, same(transfers));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scroll).position.pixels,
        closeTo(position, 0.01),
      );
      expect(
        Theme.of(tester.element(find.byType(FilesHomeScreen))).brightness,
        brightness,
      );
      await tester.tap(find.text('Transfers').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Envio de teste').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('settings with enlarged text fit phone portrait and landscape', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    platform.textScaleFactorTestValue = 1.7;
    addTearDown(platform.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = _LanguageFixture('pt-BR');
    addTearDown(state.dispose);
    for (final size in [const Size(360, 640), const Size(640, 360)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: const MaterialApp(
            locale: Locale('pt'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Português'));
      await tester.pumpAndSettle();
      expect(find.text('Português').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

class _LanguageFixture extends Stage00Fixture {
  _LanguageFixture(String language)
    : super(fileCount: 50, simultaneousTransfers: true, transferTick: null) {
    _preferences = super.settings.copyWith(
      language: language,
      themeMode: 'light',
    );
    showHome();
  }

  late AppSettings _preferences;

  @override
  AppSettings get settings => _preferences;

  @override
  Future<void> setLanguage(String value) async {
    _preferences = _preferences.copyWith(language: value);
    notifyListeners();
  }

  @override
  Future<int> previewCacheSizeBytes() async => 0;
}
