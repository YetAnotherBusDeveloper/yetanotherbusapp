import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/trip_monitor_notifications.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/announcements_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final status in [
    AuthorizationStatus.notDetermined,
    AuthorizationStatus.denied,
  ]) {
    test(
      'no prompt or token access on launch, refresh or resume: $status',
      () async {
        final fake = _Push()..permission = status;
        final registration = fake.registration;
        await registration.reconcile();
        await registration.reconcile(refreshedToken: 'unsolicited');
        await registration.reconcile();
        expect(registration.value, AnnouncementPushStatus.needsPermission);
        expect(fake.requests, 0);
        expect(fake.tokenReads, 0);
        expect(fake.uploads, isEmpty);
      },
    );
  }

  for (final status in [
    AuthorizationStatus.authorized,
    AuthorizationStatus.provisional,
  ]) {
    test(
      'keeps existing $status grants and handles token rotation in order',
      () async {
        final fake = _Push()..permission = status;
        final registration = fake.registration;
        await Future.wait([
          registration.reconcile(),
          registration.reconcile(refreshedToken: 'new'),
          registration.reconcile(refreshedToken: 'new'),
        ]);
        expect(registration.value, AnnouncementPushStatus.enabled);
        expect(fake.requests, 0);
        expect(fake.uploads, ['original', 'new']);

        fake.permission = AuthorizationStatus.denied;
        await registration.reconcile(refreshedToken: 'revoked');
        expect(registration.value, AnnouncementPushStatus.needsPermission);
        expect(fake.uploads, ['original', 'new']);
        fake.permission = status;
        await registration.reconcile(refreshedToken: 'new');
        expect(fake.uploads, ['original', 'new', 'new']);
        expect(fake.requests, 0);
      },
    );
  }

  test(
    'denial and repeated taps cannot trigger another system prompt',
    () async {
      final fake = _Push()..prompt = Completer<void>();
      final registration = fake.registration;
      await registration.reconcile();
      final first = registration.enable();
      final second = registration.enable();
      fake.prompt!.complete();
      await Future.wait([first, second]);
      await registration.reconcile();
      expect(fake.requests, 1);
      expect(fake.tokenReads, 0);
      expect(fake.uploads, isEmpty);
      expect(registration.value, AnnouncementPushStatus.needsPermission);
    },
  );

  test(
    'failed registration retries without asking for permission again',
    () async {
      final fake = _Push()
        ..permission = AuthorizationStatus.authorized
        ..online = false;
      await fake.registration.reconcile();
      expect(fake.registration.value, AnnouncementPushStatus.retry);
      fake.online = true;
      await fake.registration.enable();
      expect(fake.registration.value, AnnouncementPushStatus.enabled);
      expect(fake.uploads, ['original', 'original']);
      expect(fake.requests, 0);
    },
  );

  testWidgets('only the explicit confirmation can enable push', (tester) async {
    final fake = _Push()..grant = true;
    final registration = fake.registration;
    const locale = Locale('zh', 'TW');
    final l10n = lookupAppLocalizations(locale);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          appBar: AppBar(
            actions: [
              AnnouncementNotificationButton(registration: registration),
            ],
          ),
        ),
      ),
    );
    final bell = find.byTooltip(l10n.announcementEnableNotifications);
    expect(
      bell,
      findsNothing,
      reason: 'No action before platform support is known',
    );
    await registration.reconcile();
    await tester.pumpAndSettle();
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.text(l10n.announcementNotificationDescription), findsOneWidget);
    await tester.tap(find.text(l10n.commonNotNow));
    await tester.pumpAndSettle();
    expect(fake.requests, 0);
    expect(fake.uploads, isEmpty);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.commonEnable));
    await tester.pumpAndSettle();
    expect(fake.requests, 1);
    expect(fake.uploads, ['original']);
    expect(bell, findsNothing);
    expect(find.text(l10n.announcementNotificationsEnabled), findsOneWidget);
  });

  test(
    'Android cancels no Flutter alerts and requests via the trip channel',
    () async {
      const android = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/trip_monitor',
      );
      final calls = _record(android);
      final local = _record(_notifications);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await TripMonitorNotifications.cancelBoardingCheckPrompt();
      expect(calls, isEmpty);
      expect(local, isEmpty);
      expect(await TripMonitorNotifications.requestPermission(), isTrue);
      expect(calls.single.method, 'requestNotificationPermission');
      expect(local, isEmpty);
    },
  );

  test('iOS cancels silently and asks only on explicit opt-in', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    IOSFlutterLocalNotificationsPlugin.registerWith();
    final calls = _record(_notifications);
    await TripMonitorNotifications.cancelBoardingCheckPrompt();
    expect(calls.map((call) => call.method), ['initialize', 'cancel']);
    final arguments = calls.first.arguments as Map;
    expect(arguments['requestAlertPermission'], isFalse);
    expect(arguments['requestSoundPermission'], isFalse);
    expect(arguments['requestBadgePermission'], isFalse);
    expect(await TripMonitorNotifications.requestPermission(), isTrue);
    expect(calls.last.method, 'requestPermissions');
  });

  test('iOS only counts an authorized, accepted boarding prompt', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    IOSFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    var allowed = false;
    var fail = false;
    messenger.setMockMethodCallHandler(_notifications, (call) async {
      calls.add(call.method);
      if (call.method == 'checkPermissions') return {'isEnabled': allowed};
      if (call.method == 'show' && fail) {
        throw PlatformException(code: 'failed');
      }
      return call.method == 'initialize' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_notifications, null));
    Future<bool> send() => TripMonitorNotifications.showBoardingCheckPrompt(
      routeName: '500',
      boardingStopName: 'City Hall',
    );

    expect(await send(), isFalse);
    expect(calls, ['checkPermissions']);
    allowed = true;
    fail = true;
    expect(await send(), isFalse);
    fail = false;
    expect(await send(), isTrue);
    expect(calls.where((name) => name == 'show'), hasLength(2));
    expect(calls, isNot(contains('requestPermissions')));
  });
}

const _notifications = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);

List<MethodCall> _record(MethodChannel channel) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    return call.method == 'cancel' ? null : true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

class _Push {
  AuthorizationStatus permission = AuthorizationStatus.notDetermined;
  bool grant = false;
  bool online = true;
  int requests = 0;
  int tokenReads = 0;
  final uploads = <String>[];
  Completer<void>? prompt;

  late final registration = AnnouncementPushRegistration(
    checkPermission: () async => permission,
    requestPermission: () async {
      requests++;
      await prompt?.future;
      permission = grant
          ? AuthorizationStatus.authorized
          : AuthorizationStatus.denied;
    },
    getToken: () async {
      tokenReads++;
      return 'original';
    },
    registerToken: (token) async {
      uploads.add(token);
      return online;
    },
  );
}
