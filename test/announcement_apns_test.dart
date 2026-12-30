import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iOS handles launch, taps, APNs token retry and rotation without FCM',
    () async {
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/announcement_push',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // Signed in: an account's trip requests are pushed through FCM only.
      AuthTokenStore.token = 'account-token';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'start');
        return 'cold-start';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        channel.setMethodCallHandler(null);
        AuthTokenStore.token = null;
        debugDefaultTargetPlatformOverride = null;
      });
      Future<void> fromIos(String method, String value) async {
        final reply = await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, value)),
          null,
        );
        channel.codec.decodeEnvelope(reply!);
      }

      final uploads = <http.Request>[];
      await http.runWithClient(
        () async {
          final push = AnnouncementPushService.instance;
          await push.initialize();
          expect(push.takePendingAnnouncementId(), 'cold-start');
          expect(push.takePendingAnnouncementId(), isNull);

          final opened = push.announcementOpens.first;
          await fromIos('onOpen', 'announcement-2');
          expect(await opened, 'announcement-2');
          expect(push.takePendingAnnouncementId(), isNull);

          await fromIos('onToken', '');
          await fromIos('onToken', 'ab' * 32); // HTTP 503
          await fromIos('onToken', 'ab' * 32); // retries on activation
          await fromIos('onToken', 'ab' * 32); // already registered
          await fromIos('onToken', 'cd' * 40); // rotated
          await push.syncAccountPushRegistration(); // nothing to bind
        },
        () => MockClient((request) async {
          uploads.add(request);
          return http.Response('{}', uploads.length == 1 ? 503 : 200);
        }),
      );
      expect(uploads, hasLength(3));
      for (final request in uploads) {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/push/apns-token');
        expect(request.headers['User-Agent'], endsWith('(ios)'));
        expect(jsonDecode(request.body), {
          'token': request == uploads.last ? 'cd' * 40 : 'ab' * 32,
          'environment': const String.fromEnvironment(
            'YABUS_APNS_ENVIRONMENT',
            defaultValue: 'sandbox',
          ),
        });
      }
    },
  );
}
