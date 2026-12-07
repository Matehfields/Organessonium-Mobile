import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/crypto/custom_encryption_key_manager.dart';

/// An empty result confirms a legacy import. A null result cancels the action.
Future<String?> requestRecoveryPassword(
  BuildContext context, {
  bool export = false,
  bool legacy = false,
}) {
  final strings = AppStrings.of(context);
  var password = '';
  var confirmation = '';
  final title = export ? strings.exportRecoveryKey : strings.importRecoveryKey;
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(title),
        content: legacy
            ? Text(strings.recoveryKeyWarning)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLength: CustomEncryptionKeyManager
                        .maximumRecoveryPasswordLength,
                    decoration: InputDecoration(
                      labelText: strings.passphrase,
                      counterText: '',
                    ),
                    onChanged: (value) => update(() => password = value),
                  ),
                  if (export)
                    TextField(
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      maxLength: CustomEncryptionKeyManager
                          .maximumRecoveryPasswordLength,
                      decoration: InputDecoration(
                        labelText: strings.confirmPassphrase,
                        counterText: '',
                      ),
                      onChanged: (value) => update(() => confirmation = value),
                    ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed:
                legacy ||
                    (password.trim().isNotEmpty &&
                        (!export || password == confirmation))
                ? () => Navigator.pop(dialogContext, password)
                : null,
            child: Text(title),
          ),
        ],
      ),
    ),
  );
}

Future<String?> requestCustomPassphrase(BuildContext context) async {
  final strings = AppStrings.of(context);
  final passphrase = TextEditingController();
  final confirmation = TextEditingController();
  var understood = false;
  var mismatch = false;
  try {
    return await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(strings.customKeyWarningTitle),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(strings.customKeyWarningMessage),
                    const SizedBox(height: 16),
                    TextField(
                      controller: passphrase,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: strings.passphrase,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: confirmation,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: strings.confirmPassphrase,
                        errorText: mismatch ? strings.passphraseMismatch : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: understood,
                      title: Text(strings.customKeyConfirmation),
                      onChanged: (value) {
                        setDialogState(() => understood = value == true);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(strings.cancel),
                ),
                FilledButton(
                  onPressed: !understood
                      ? null
                      : () {
                          if (passphrase.text.isEmpty ||
                              passphrase.text != confirmation.text) {
                            setDialogState(() => mismatch = true);
                            return;
                          }
                          Navigator.pop(dialogContext, passphrase.text);
                        },
                  child: Text(strings.enableCustomProtection),
                ),
              ],
            );
          },
        );
      },
    );
  } finally {
    passphrase.dispose();
    confirmation.dispose();
  }
}
