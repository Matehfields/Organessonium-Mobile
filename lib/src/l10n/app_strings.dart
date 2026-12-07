import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

export '../../l10n/generated/app_localizations.dart';

/// Resolves generated messages, including for widgets hosted on their own.
abstract final class AppStrings {
  static AppLocalizations of(BuildContext context) {
    final messages = Localizations.of<AppLocalizations>(
      context,
      AppLocalizations,
    );
    if (messages != null) return messages;
    final locale = Localizations.maybeLocaleOf(context);
    return lookupAppLocalizations(
      basicLocaleListResolution([?locale], AppLocalizations.supportedLocales),
    );
  }
}

extension AppStringFormatting on AppLocalizations {
  String transferProgress(int percent, String size) => size.isEmpty
      ? transferPercent(percent)
      : transferProgressWithSize(percent, size);

  String extensionLabel(String extension) =>
      extension.isEmpty ? noFileExtension : '.$extension';
}
