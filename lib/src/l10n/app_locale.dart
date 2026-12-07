import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/widgets.dart' show basicLocaleListResolution;

import '../../l10n/generated/app_localizations.dart';

final _messageCatalogs = <Locale, AppLocalizations>{};

/// Reads a saved language tag against the generated locale list.
Locale? preferredAppLocale(String? preference) => AppLocalizations
    .supportedLocales
    .where(
      (locale) =>
          locale.toLanguageTag() == preference ||
          appLanguagePreference(locale) == preference,
    )
    .firstOrNull;

/// Keeps the saved Brazilian Portuguese tag while using the generic pt bundle.
String appLanguagePreference(Locale locale) =>
    locale == const Locale('pt') ? 'pt-BR' : locale.toLanguageTag();

/// Resolves the same preference and system fallback as MaterialApp.
AppLocalizations appMessages(String? preference) {
  final locale =
      preferredAppLocale(preference) ??
      basicLocaleListResolution(
        PlatformDispatcher.instance.locales,
        AppLocalizations.supportedLocales,
      );
  return _messageCatalogs.putIfAbsent(
    locale,
    () => lookupAppLocalizations(locale),
  );
}
