import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../config/app_links.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/localized_error.dart';
import '../../services/discord_rest_storage_service.dart';
import '../splash/splash_screen.dart';
import '../widgets/custom_passphrase_dialog.dart';
import '../widgets/opening_logo_target.dart';
import '../widgets/organessonium_logo.dart';
import 'android_token_input.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  static const _githubUrl = 'https://github.com/Matehfields/Organessonium';

  final _formKey = GlobalKey<FormState>();
  final _token = TextEditingController();
  final _names = TextEditingController();
  final _forum = TextEditingController();
  final _foldersForum = TextEditingController();
  final _serial = TextEditingController();
  final _logoKey = GlobalKey();
  bool _saving = false;
  bool _securityStep = false;
  bool _keyBusy = false;
  bool _obscure = true;
  _ManualChannelMode? _manualMode;

  @override
  void dispose() {
    _token.dispose();
    _names.dispose();
    _forum.dispose();
    _foldersForum.dispose();
    _serial.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final strings = AppStrings.of(context);
    final theme = Theme.of(context);
    if (_saving) {
      return LoadingScreen(message: strings.connectingBot, logoKey: _logoKey);
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.fromLTRB(36, 38, 36, 34),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.24),
                      blurRadius: 34,
                      offset: const Offset(0, 18),
                    ),
                  ],
                ),
                child: RepaintBoundary(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: OpeningLogoTarget(
                            child: OrganessoniumLogo(size: 64, key: _logoKey),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          strings.appName,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _securityStep
                              ? strings.setupSecurity
                              : state.needsBotTokenReentry
                              ? strings.setupTokenRecovery
                              : strings.setupSubtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: theme.hintColor),
                        ),
                        const SizedBox(height: 28),
                        if (!_securityStep) ...[
                          _DesktopLabel(text: strings.botToken),
                          _buildTokenField(context),
                          _FieldHint(strings.tokenHint),
                          const SizedBox(height: 10),
                          Text(
                            strings.automaticChannels,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: theme.hintColor,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (_manualMode != null) ...[
                            Center(
                              child: SegmentedButton<_ManualChannelMode>(
                                showSelectedIcon: false,
                                selected: {_manualMode!},
                                segments: [
                                  ButtonSegment(
                                    value: _ManualChannelMode.id,
                                    label: Text(strings.channelIds),
                                  ),
                                  ButtonSegment(
                                    value: _ManualChannelMode.name,
                                    label: Text(strings.channelNames),
                                  ),
                                ],
                                onSelectionChanged: (value) {
                                  _setManualMode(value.first);
                                },
                              ),
                            ),
                            const SizedBox(height: 16),
                            _DesktopLabel(
                              text: _manualMode == _ManualChannelMode.id
                                  ? strings.namesChannelId
                                  : strings.namesChannelName,
                              badge: 'NAMES',
                            ),
                            TextFormField(
                              controller: _names,
                              validator: _required,
                              keyboardType: _manualMode == _ManualChannelMode.id
                                  ? TextInputType.number
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                hintText: _manualMode == _ManualChannelMode.id
                                    ? '123456789012345678'
                                    : 'names',
                              ),
                            ),
                            _FieldHint(
                              _manualMode == _ManualChannelMode.id
                                  ? strings.namesHint
                                  : strings.namesNameHint,
                            ),
                            const SizedBox(height: 16),
                            _DesktopLabel(
                              text: _manualMode == _ManualChannelMode.id
                                  ? strings.appsForumId
                                  : strings.appsForumName,
                              badge: 'FILES',
                            ),
                            TextFormField(
                              controller: _forum,
                              validator: _required,
                              keyboardType: _manualMode == _ManualChannelMode.id
                                  ? TextInputType.number
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                hintText: _manualMode == _ManualChannelMode.id
                                    ? '123456789012345678'
                                    : 'files',
                              ),
                            ),
                            _FieldHint(
                              _manualMode == _ManualChannelMode.id
                                  ? strings.forumHint
                                  : strings.forumNameHint,
                            ),
                            const SizedBox(height: 16),
                            _DesktopLabel(
                              text: _manualMode == _ManualChannelMode.id
                                  ? strings.foldersForumId
                                  : strings.foldersForumName,
                              badge: 'FOLDERS',
                            ),
                            TextFormField(
                              controller: _foldersForum,
                              validator: _required,
                              keyboardType: _manualMode == _ManualChannelMode.id
                                  ? TextInputType.number
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                hintText: _manualMode == _ManualChannelMode.id
                                    ? '123456789012345678'
                                    : 'folders',
                              ),
                            ),
                            _FieldHint(
                              _manualMode == _ManualChannelMode.id
                                  ? strings.foldersForumHint
                                  : strings.foldersForumNameHint,
                            ),
                            const SizedBox(height: 16),
                            _DesktopLabel(
                              text: _manualMode == _ManualChannelMode.id
                                  ? strings.serialChannelId
                                  : strings.serialChannelName,
                              badge: 'SERIAL',
                            ),
                            TextFormField(
                              controller: _serial,
                              validator: _required,
                              keyboardType: _manualMode == _ManualChannelMode.id
                                  ? TextInputType.number
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                hintText: _manualMode == _ManualChannelMode.id
                                    ? '123456789012345678'
                                    : 'serial',
                              ),
                            ),
                            _FieldHint(
                              _manualMode == _ManualChannelMode.id
                                  ? strings.serialHint
                                  : strings.serialNameHint,
                            ),
                          ] else ...[
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      _setManualMode(_ManualChannelMode.id),
                                  child: Text(strings.manualChannelIds),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      _setManualMode(_ManualChannelMode.name),
                                  child: Text(strings.manualChannelNames),
                                ),
                              ],
                            ),
                          ],
                        ] else
                          _buildSecurityOptions(
                            context,
                            state.settings.fileEncryptionMode,
                            standardAvailable:
                                state.standardFileProtectionAvailable,
                          ),
                        const SizedBox(height: 22),
                        SizedBox(
                          height: 48,
                          child: FilledButton(
                            onPressed: _keyBusy
                                ? null
                                : _securityStep
                                ? () => _connect(context)
                                : _advanceToSecurity,
                            child: Text(
                              _securityStep
                                  ? strings.connect
                                  : strings.setupNext,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextButton(
                          onPressed: _keyBusy
                              ? null
                              : _securityStep
                              ? () => setState(() => _securityStep = false)
                              : state.enterDemoMode,
                          child: Text(
                            _securityStep ? strings.back : strings.demoMode,
                          ),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: () => _openGuide(context),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(strings.guideLink),
                                const SizedBox(width: 4),
                                const Icon(Icons.arrow_forward, size: 16),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        TextButton(
                          key: const Key('setup_privacy_policy'),
                          onPressed: () => _openPrivacyPolicy(context),
                          child: Text(
                            strings.privacyPolicy,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _advanceToSecurity() {
    if (_formKey.currentState?.validate() != true) return;
    FocusScope.of(context).unfocus();
    setState(() => _securityStep = true);
  }

  Widget _buildSecurityOptions(
    BuildContext context,
    String mode, {
    required bool standardAvailable,
  }) {
    final strings = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DesktopLabel(text: strings.fileProtection),
        if (standardAvailable)
          Material(
            type: MaterialType.transparency,
            child: RadioGroup<String>(
              groupValue: mode,
              onChanged: (value) {
                if (value != null && !_keyBusy) _setProtection(value);
              },
              child: Column(
                children: [
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    enabled: !_keyBusy,
                    value: 'standard',
                    title: Text(strings.standardProtection),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    enabled: !_keyBusy,
                    value: 'custom',
                    title: Text(strings.customProtection),
                  ),
                ],
              ),
            ),
          )
        else
          OutlinedButton.icon(
            onPressed: _keyBusy ? null : () => _setProtection('custom'),
            icon: const Icon(Icons.key_outlined),
            label: Text(strings.customProtection),
          ),
        _FieldHint(
          !standardAvailable || mode == 'custom'
              ? strings.customProtectionDescription
              : strings.standardProtectionDescription,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _keyBusy
              ? null
              : () => _withKeyChange(() async {
                  await AppScope.read(context).importCustomEncryptionKey(
                    authorize: (protected) => mounted
                        ? requestRecoveryPassword(context, legacy: !protected)
                        : Future<String?>.value(),
                  );
                }),
          icon: const Icon(Icons.file_open_outlined),
          label: Text(strings.importRecoveryKey),
        ),
        if (_keyBusy) const LinearProgressIndicator(),
      ],
    );
  }

  Future<void> _setProtection(String mode) => _withKeyChange(() async {
    final state = AppScope.read(context);
    if (mode == 'custom' && !await state.hasActiveCustomEncryptionKey()) {
      if (!mounted) return;
      final passphrase = await requestCustomPassphrase(context);
      if (mounted && passphrase != null) {
        await state.createCustomEncryptionKey(passphrase);
      }
    } else {
      await state.setFileEncryptionMode(mode);
    }
  });

  Future<void> _withKeyChange(Future<void> Function() change) async {
    setState(() => _keyBusy = true);
    try {
      await change();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(localizedError(error, AppStrings.of(context))),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _keyBusy = false);
    }
  }

  String? _required(String? value) {
    final strings = AppStrings.of(context);
    return value == null || value.trim().isEmpty ? strings.requiredField : null;
  }

  Widget _buildTokenField(BuildContext context) {
    final strings = AppStrings.of(context);
    final decoration = InputDecoration(
      hintText: 'MTIzNDU2Nzg5...',
      suffixIcon: IconButton(
        tooltip: _obscure ? strings.showToken : strings.hideToken,
        onPressed: () => setState(() => _obscure = !_obscure),
        icon: Icon(
          _obscure ? Icons.visibility : Icons.visibility_off,
          size: 18,
        ),
      ),
    );
    if (kIsWeb || !Platform.isAndroid) {
      return TextFormField(
        controller: _token,
        obscureText: _obscure,
        validator: _required,
        decoration: decoration,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
      );
    }
    return FormField<String>(
      validator: (_) => _required(_token.text),
      builder: (field) => AndroidTokenInput(
        initialValue: _token.text,
        obscureText: _obscure,
        decoration: decoration.copyWith(errorText: field.errorText),
        onChanged: (value) => _token.text = value,
      ),
    );
  }

  void _setManualMode(_ManualChannelMode mode) {
    setState(() {
      _securityStep = false;
      final previous = _manualMode;
      _manualMode = mode;
      if (mode == _ManualChannelMode.name) {
        if (_names.text.trim().isEmpty || _looksLikeDiscordId(_names.text)) {
          _names.text = 'names';
        }
        if (_forum.text.trim().isEmpty || _looksLikeDiscordId(_forum.text)) {
          _forum.text = 'files';
        }
        if (_serial.text.trim().isEmpty || _looksLikeDiscordId(_serial.text)) {
          _serial.text = 'serial';
        }
      } else if (previous == _ManualChannelMode.name) {
        if (_names.text.trim() == 'names') {
          _names.clear();
        }
        if (_forum.text.trim() == 'files') {
          _forum.clear();
        }
        if (_serial.text.trim() == 'serial') {
          _serial.clear();
        }
      }
    });
  }

  bool _looksLikeDiscordId(String value) {
    final trimmed = value.trim();
    return trimmed.length >= 15 && RegExp(r'^\d+$').hasMatch(trimmed);
  }

  Future<void> _openGuide(BuildContext context) async {
    final strings = AppStrings.of(context);
    final opened = await launchUrl(
      Uri.parse(_githubUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.guideOpenError)));
    }
  }

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    final strings = AppStrings.of(context);
    try {
      final opened = await launchUrl(
        AppLinks.privacyPolicy,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.couldNotOpenPrivacyPolicy)),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.couldNotOpenPrivacyPolicy)),
        );
      }
    }
  }

  Future<void> _connect(
    BuildContext context, {
    bool createMissingChannels = false,
  }) async {
    setState(() => _saving = true);
    final state = AppScope.read(context);
    try {
      if ((!state.standardFileProtectionAvailable ||
              state.settings.fileEncryptionMode == 'custom') &&
          !await state.hasActiveCustomEncryptionKey()) {
        if (context.mounted) {
          throw StateError(AppStrings.of(context).customKeyUnavailable);
        }
        return;
      }
      if (!context.mounted) return;
      await state.configureDiscordFromToken(
        _token.text,
        createMissingChannels: createMissingChannels,
        namesChannelId: _manualMode == _ManualChannelMode.id ? _names.text : '',
        appsForumId: _manualMode == _ManualChannelMode.id ? _forum.text : '',
        foldersForumId: _manualMode == _ManualChannelMode.id
            ? _foldersForum.text
            : '',
        serialChannelId: _manualMode == _ManualChannelMode.id
            ? _serial.text
            : '',
        namesChannelName: _manualMode == _ManualChannelMode.name
            ? _names.text
            : '',
        appsForumName: _manualMode == _ManualChannelMode.name
            ? _forum.text
            : '',
        foldersForumName: _manualMode == _ManualChannelMode.name
            ? _foldersForum.text
            : '',
        serialChannelName: _manualMode == _ManualChannelMode.name
            ? _serial.text
            : '',
      );
      if (createMissingChannels && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.of(context).channelsCreated)),
        );
      }
    } catch (error) {
      if (context.mounted) {
        if (error is DiscordChannelsNotFoundException && _manualMode == null) {
          await _showMissingChannelsDialog(context);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(localizedError(error, AppStrings.of(context))),
            ),
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _showMissingChannelsDialog(BuildContext context) async {
    final strings = AppStrings.of(context);
    final action = await showDialog<_SetupRecoveryAction>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.channelsNotFoundTitle),
          content: Text(strings.channelsNotFoundMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.cancel),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(_SetupRecoveryAction.manualIds),
              child: Text(strings.manualChannelIds),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(_SetupRecoveryAction.manualNames),
              child: Text(strings.manualChannelNames),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(_SetupRecoveryAction.create),
              child: Text(strings.createChannels),
            ),
          ],
        );
      },
    );
    if (!mounted || !context.mounted || action == null) {
      return;
    }
    if (action == _SetupRecoveryAction.manualIds) {
      _setManualMode(_ManualChannelMode.id);
      return;
    }
    if (action == _SetupRecoveryAction.manualNames) {
      _setManualMode(_ManualChannelMode.name);
      return;
    }
    await _connect(context, createMissingChannels: true);
  }
}

enum _SetupRecoveryAction { create, manualIds, manualNames }

enum _ManualChannelMode { id, name }

class _DesktopLabel extends StatelessWidget {
  const _DesktopLabel({required this.text, this.badge});

  final String text;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Text(
            text.toUpperCase(),
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0,
            ),
          ),
          if (badge != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                badge!,
                style: TextStyle(
                  color: theme.hintColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FieldHint extends StatelessWidget {
  const _FieldHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
      ),
    );
  }
}
