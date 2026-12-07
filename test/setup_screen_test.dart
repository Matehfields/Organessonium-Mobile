import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/setup/setup_screen.dart';

void main() {
  testWidgets('exposes privacy policy before Discord configuration', (
    tester,
  ) async {
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          supportedLocales: [Locale('pt', 'BR'), Locale('en')],
          localizationsDelegates: [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: SetupScreen(),
        ),
      ),
    );

    expect(find.byKey(const Key('setup_privacy_policy')), findsOneWidget);
  });

  testWidgets('shows the current channel name defaults', (tester) async {
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          supportedLocales: [Locale('pt', 'BR'), Locale('en')],
          localizationsDelegates: [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: SetupScreen(),
        ),
      ),
    );

    await tester.tap(find.text('Informar nomes manualmente'));
    await tester.pump();

    final fields = tester
        .widgetList<TextFormField>(find.byType(TextFormField))
        .toList();
    expect(fields, hasLength(5));
    expect(fields[1].controller?.text, 'names');
    expect(fields[2].controller?.text, 'files');
    expect(fields[3].controller?.text, isEmpty);
    expect(fields[4].controller?.text, 'serial');
  });

  testWidgets(
    'chooses protection before connecting and keeps the token on back',
    (tester) async {
      final state = _SetupFlowState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(
          notifier: state,
          child: const MaterialApp(
            locale: Locale('pt', 'BR'),
            supportedLocales: [Locale('pt', 'BR'), Locale('en')],
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            home: SetupScreen(),
          ),
        ),
      );

      await tester.enterText(find.byType(TextFormField), 'fixture-token');
      await tester.ensureVisible(find.text('Avançar'));
      await tester.tap(find.text('Avançar'));
      await tester.pumpAndSettle();
      expect(find.text('Segurança'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(state.connectedWith, isNull);
      await tester.ensureVisible(find.text('Importar chave'));
      await tester.tap(find.text('Importar chave'));
      await tester.pumpAndSettle();
      expect(state.connectedWith, isNull);
      expect(
        tester
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        'custom',
      );

      await tester.ensureVisible(find.text('Voltar'));
      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller
            ?.text,
        'fixture-token',
      );
      await tester.ensureVisible(find.text('Avançar'));
      await tester.tap(find.text('Avançar'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Conectar'));
      await tester.tap(find.text('Conectar'));
      await tester.pumpAndSettle();
      expect(state.connectedWith, ('fixture-token', 'custom'));
    },
  );

  testWidgets('uses the long-press context menu for token paste', (
    tester,
  ) async {
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          supportedLocales: [Locale('pt', 'BR'), Locale('en')],
          localizationsDelegates: [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: SetupScreen(),
        ),
      ),
    );

    final editableTokenField = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(TextFormField).first,
        matching: find.byType(EditableText),
      ),
    );
    expect(editableTokenField.contextMenuBuilder, isNotNull);
    expect(find.byKey(const Key('setup_token_actions')), findsNothing);
  });
}

class _SetupFlowState extends AppState {
  String _mode = 'standard';
  (String, String)? connectedWith;

  @override
  AppSettings get settings => AppSettings(fileEncryptionMode: _mode);

  @override
  Future<bool> importCustomEncryptionKey({
    Future<String?> Function(bool protected)? authorize,
  }) async {
    _mode = 'custom';
    return true;
  }

  @override
  Future<bool> hasActiveCustomEncryptionKey() async => _mode == 'custom';

  @override
  Future<void> configureDiscordFromToken(
    String botToken, {
    bool createMissingChannels = false,
    String namesChannelId = '',
    String appsForumId = '',
    String foldersForumId = '',
    String serialChannelId = '',
    String namesChannelName = '',
    String appsForumName = '',
    String foldersForumName = '',
    String serialChannelName = '',
  }) async {
    connectedWith = (botToken, _mode);
  }

  @override
  Future<void> refreshFromDiscord({
    bool scanSerialCatalog = true,
    bool countEntireLibrary = false,
    Set<String> verifyDeletedIds = const {},
    bool publishPendingDeletionChanges = false,
    bool awaitSerialSync = false,
  }) async {}
}
