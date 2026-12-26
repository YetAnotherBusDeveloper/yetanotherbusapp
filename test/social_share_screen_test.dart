import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/screens/social_screen.dart';

class _SignedInController extends ChangeNotifier implements AppController {
  String accountId = 'original-rider';

  void switchAccount(String id) {
    accountId = id;
    notifyListeners();
  }

  @override
  bool get isAuthenticated => true;

  @override
  AuthSession? get authSession => AuthSession(
    token: 'local-test-session',
    accountId: accountId,
    deviceId: 'local-test-device',
    role: 'student',
    provider: 'test',
    displayName: 'Test rider',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingLocation extends GeolocatorPlatform {
  final fix = Completer<Position>();
  bool requested = false;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    requested = true;
    return fix.future;
  }

  void complete() => fix.complete(
    Position(
      latitude: 25.033,
      longitude: 121.5654,
      timestamp: DateTime(2026, 9, 21),
      altitude: 0,
      altitudeAccuracy: 0,
      accuracy: 20,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    ),
  );
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pump();
}

void main() {
  late _SignedInController controller;
  late _PendingLocation location;
  late List<MethodCall> calls;
  late List<String> copied;
  String? response;
  var shareFails = false;

  Future<void> pumpScreen(WidgetTester tester) async {
    controller = _SignedInController();
    addTearDown(controller.dispose);
    final original = GeolocatorPlatform.instance;
    location = _PendingLocation();
    GeolocatorPlatform.instance = location;
    addTearDown(() => GeolocatorPlatform.instance = original);
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    calls = [];
    copied = [];
    response = 'completed';
    shareFails = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (shareFails) {
        throw PlatformException(code: 'launch_failed', message: 'no handler');
      }
      return response;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: const MaterialApp(home: SocialScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'share uses a visible button anchor and leaves GPS off by default',
    (tester) async {
      await pumpScreen(tester);
      await _tap(tester, '分享動態');
      await tester.pumpAndSettle();

      final call = calls.single;
      expect(call.method, 'share');
      final arguments = call.arguments as Map<Object?, Object?>;
      final origin = Rect.fromLTWH(
        arguments['originX'] as double,
        arguments['originY'] as double,
        arguments['originWidth'] as double,
        arguments['originHeight'] as double,
      );
      expect(origin.isEmpty, isFalse);
      expect(origin.contains(tester.getCenter(find.text('分享動態'))), isTrue);
      expect(origin.intersect(tester.getRect(find.byType(Scaffold))), origin);
      expect(arguments['text'], contains('Test rider'));
      expect(arguments['text'], isNot(contains('google.com/maps')));
      expect(location.requested, isFalse);
      expect(copied, isEmpty);
    },
  );

  testWidgets(
    'a GPS fix arriving behind another route cannot open the share sheet',
    (tester) async {
      await pumpScreen(tester);
      await _tap(tester, '附上目前位置');
      await _tap(tester, '分享動態');
      expect(location.requested, isTrue);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('next page')),
          ),
        ),
      );
      await tester.pump();
      location.complete();
      await tester.pumpAndSettle();

      expect(find.text('next page'), findsOneWidget);
      expect(calls, isEmpty);
      expect(copied, isEmpty);
      // The rider is told why, and can still copy the finished update from
      // the root messenger's SnackBar while the other page is on top.
      expect(find.textContaining('分享面板未開啟'), findsOneWidget);
      await tester.tap(find.text('複製動態'));
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      expect(copied.single, contains('google.com/maps'));
      expect(find.text('已將動態複製到剪貼簿。'), findsOneWidget);
    },
  );

  testWidgets('a GPS fix arriving after the page closed does nothing', (
    tester,
  ) async {
    await pumpScreen(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => const SocialScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, '附上目前位置');
    await _tap(tester, '分享動態');
    expect(location.requested, isTrue);
    navigator.pop();
    await tester.pumpAndSettle();
    location.complete();
    await tester.pumpAndSettle();

    expect(calls, isEmpty);
    expect(copied, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('copying a previous rider\'s update is refused', (tester) async {
    await pumpScreen(tester);
    shareFails = true;
    await _tap(tester, '分享動態');
    await tester.pumpAndSettle();
    controller.switchAccount('new-rider');
    await tester.pumpAndSettle();

    await tester.tap(find.text('複製動態'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    expect(find.textContaining('帳號已切換'), findsOneWidget);
  });

  testWidgets('an account switch cancels a pending GPS share', (tester) async {
    await pumpScreen(tester);
    await _tap(tester, '附上目前位置');
    await _tap(tester, '分享動態');
    expect(location.requested, isTrue);
    controller.accountId = 'new-rider';
    location.complete();
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(copied, isEmpty);
  });

  testWidgets('an account switch frees the share button at once', (
    tester,
  ) async {
    await pumpScreen(tester);
    await _tap(tester, '附上目前位置');
    await _tap(tester, '分享動態');
    expect(find.text('分享動態'), findsNothing);
    controller.switchAccount('new-rider');
    await tester.pumpAndSettle();

    // The old GPS request is still pending, yet the new rider can share.
    expect(location.fix.isCompleted, isFalse);
    await _tap(tester, '分享動態');
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));

    // When the previous rider's fix finally arrives it shares nothing.
    location.complete();
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(copied, isEmpty);
  });

  testWidgets('a share sheet that throws still offers an explicit copy', (
    tester,
  ) async {
    await pumpScreen(tester);
    shareFails = true;
    await _tap(tester, '分享動態');
    await tester.pumpAndSettle();

    final text = (calls.single.arguments as Map)['text'] as String;
    expect(find.textContaining('無法開啟分享'), findsOneWidget);
    expect(copied, isEmpty);
    await tester.tap(find.text('複製動態'));
    await tester.pumpAndSettle();
    expect(copied, [text]);
  });

  testWidgets('switching accounts clears the previous rider\'s draft', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.widgetWithText(TextField, '想說什麼？（選填）'),
      'meet at exit 2',
    );
    // Let the editor record the note in its undo history.
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, '附上目前位置');
    controller.switchAccount('new-rider');
    await tester.pumpAndSettle();

    expect(find.textContaining('meet at exit 2'), findsNothing);
    // Undo in the new rider's editor must not bring the old note back. The
    // precision options collapse on the switch, so scroll the field back into
    // view before tapping it, and make sure the editor really has focus.
    final field = find.widgetWithText(TextField, '想說什麼？（選填）');
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.textContaining('meet at exit 2'), findsNothing);
    await _tap(tester, '分享動態');
    await tester.pumpAndSettle();
    final text = (calls.single.arguments as Map)['text'] as String;
    expect(text, isNot(contains('meet at exit 2')));
    expect(location.requested, isFalse);
  });

  testWidgets(
    'an unknown platform result only copies location on explicit request',
    (tester) async {
      await pumpScreen(tester);
      response = null;
      await _tap(tester, '附上目前位置');
      await _tap(tester, '分享動態');
      location.complete();
      await tester.pumpAndSettle();

      final text = (calls.single.arguments as Map)['text'] as String;
      expect(text, contains('google.com/maps'));
      expect(copied, isEmpty);
      await tester.tap(find.text('複製動態'));
      await tester.pumpAndSettle();
      expect(copied, [text]);
    },
  );
}
