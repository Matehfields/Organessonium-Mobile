import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/discord_rate_limiter.dart';

void main() {
  test(
    'navigation uses the first eligible REST slot ahead of maintenance',
    () async {
      final dio = Dio()..interceptors.add(DiscordRateLimiter('fixture-quota'));
      addTearDown(dio.close);
      final started = Completer<void>();
      final release = Completer<void>();
      final calls = <String>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final operation = options.queryParameters['fixture'] as String;
            calls.add(operation);
            if (operation == 'in-flight') {
              started.complete();
              await release.future;
            }
            handler.resolve(
              Response<void>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap({
                  'x-ratelimit-limit': ['10'],
                  'x-ratelimit-remaining': ['9'],
                  'x-ratelimit-reset-after': ['1'],
                }),
              ),
              true,
            );
          },
        ),
      );

      Future<Response<void>> request(
        String operation,
        DiscordRequestPriority priority,
      ) => DiscordRateLimiter.withPriority(
        priority,
        () => dio.get<void>(
          'https://discord.test/channels/12/messages',
          queryParameters: {'fixture': operation},
        ),
      );
      final inFlight = request('in-flight', DiscordRequestPriority.operation);
      await started.future;
      final maintenance = request(
        'maintenance',
        DiscordRequestPriority.maintenance,
      );
      final navigation = request(
        'navigation',
        DiscordRequestPriority.navigation,
      );
      await Future<void>.delayed(Duration.zero);
      release.complete();
      await Future.wait([inFlight, maintenance, navigation]);
      expect(calls, ['in-flight', 'navigation', 'maintenance']);
    },
  );
}
