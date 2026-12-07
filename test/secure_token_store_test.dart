import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/storage/secure_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'an Android token authentication failure leaves the saved entry until reconnection',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final methods = <String>[];
      String? replacement;
      var failure = 'javax.crypto.AEADBadTagException';
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == 'write') {
          replacement = call.arguments['value'] as String;
          return null;
        }
        if (call.method == 'read' && replacement != null) return replacement;
        throw PlatformException(
          code: 'Exception encountered',
          details: failure,
        );
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final store = SecureTokenStore();
      expect(await store.readBotToken(), isEmpty);
      expect(store.needsReentry, isTrue);
      expect(methods, ['read']);

      failure = 'java.io.IOException';
      await expectLater(
        store.readBotToken(),
        throwsA(isA<PlatformException>()),
      );
      await store.writeBotToken('replacement-token');
      expect(store.needsReentry, isFalse);
      expect(await SecureTokenStore().readBotToken(), 'replacement-token');
      expect(methods, ['read', 'read', 'write', 'read']);
    },
  );
}
