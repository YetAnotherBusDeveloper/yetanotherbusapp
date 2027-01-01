import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/meetup_api.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/screens/meetup_screen.dart';
import 'package:taiwanbus_flutter/screens/social_screen.dart';

const _session = AuthSession(
  token: 'fake-session',
  accountId: 'A',
  deviceId: 'phone',
  role: 'user',
  provider: 'test',
  displayName: 'A',
);

class _Controller extends ChangeNotifier implements AppController {
  @override
  AuthSession? authSession = _session;

  @override
  bool get isAuthenticated => authSession != null;

  void signOut() {
    authSession = null;
    AuthTokenStore.token = null;
    notifyListeners();
  }

  @override
  Future<List<StopRouteSearchResult>> searchRoutesByStopFromApi(
    String query, {
    Iterable<BusProvider>? providers,
  }) async => [
    StopRouteSearchResult(
      route: RouteSummary.fromMap({'route_id': 'R1', 'route_name': '35'}),
      matchedStop: const StopInfo(
        routeKey: 9,
        pathId: 0,
        stopId: 999,
        rawStopId: 'S0005',
        sequence: 1,
        stopName: '公園',
        lat: 0,
        lon: 0,
      ),
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Fixture {
  final controller = _Controller();
  final requests = <http.Request>[];
  var mutual = true;
  var hasContact = true;
  var sharing = false;
  var readStatus = 200;
  var approvalStatus = 200;
  http.Response? revokeFailure;
  var ttl = 300;
  Completer<void>? heldRead;
  final key = GlobalKey<NavigatorState>();

  http.Response json(Object data) =>
      http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

  Future<http.Response> respond(http.Request request) async {
    requests.add(request);
    expect(request.headers['Authorization'], 'Bearer fake-session');
    expect(request.followRedirects, isFalse);
    expect(request.url.query, isEmpty);
    final action = request.url.pathSegments.last;
    if (action == 'code') {
      return json({'code': 'A' * 22, 'expires_at': 1300, 'server_time': 1000});
    }
    if (action == 'approve') {
      if (approvalStatus != 200) return http.Response('', approvalStatus);
      hasContact = true;
      mutual = false;
      return json({'mutual': false});
    }
    if (action == 'share') {
      sharing = true;
      return json({'revision': 8});
    }
    if (action == 'stop' || action == 'stop-all' || action == 'disconnect') {
      if (revokeFailure case final failure?) return failure;
      sharing = false;
      if (action == 'disconnect') hasContact = false;
      return http.Response('', 204);
    }
    expect(request.method, 'GET');
    expect(action, 'meetups');
    if (readStatus != 200) return http.Response('', readStatus);
    final snapshot = {
      'route_id': 'R1',
      'route_name': '35',
      'stop_name': '公園',
      'expires_at': 1000 + ttl,
    };
    final result = json({
      'server_time': 1000,
      'contacts': [
        if (hasContact)
          {
            'link_id': 'H' * 22,
            'fingerprint': mutual ? 'BC012345EF' : null,
            'mutual': mutual,
            'pending_until': mutual ? null : 1300,
            'revision': 7,
            'theirs': snapshot,
            'mine': sharing ? snapshot : null,
          },
      ],
    });
    await heldRead?.future;
    return result;
  }

  Future<void> pump(WidgetTester tester, {bool social = false}) async {
    AuthTokenStore.token = _session.token;
    addTearDown(() {
      AuthTokenStore.token = null;
      controller.dispose();
    });
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          navigatorKey: key,
          navigatorObservers: [appRouteObserver],
          home: social
              ? const SocialScreen()
              : MeetupScreen(
                  createApi: (token) =>
                      MeetupApi(token, client: MockClient(respond)),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('meetup entry needs the build opt-in and an account', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.pump(tester, social: true);
    expect(find.text('好友會合'), meetupsEnabled ? findsOneWidget : findsNothing);
    if (meetupsEnabled) {
      await http.runWithClient(
        () => tap(tester, '好友會合'),
        () => MockClient(fixture.respond),
      );
      expect(find.byType(MeetupScreen), findsOneWidget);
      fixture.key.currentState!.pop();
      await tester.pumpAndSettle();
    }
    fixture.controller.signOut();
    await tester.pumpAndSettle();
    expect(find.text('好友會合'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('code exchange alone cannot share or read a pending contact', (
    tester,
  ) async {
    final fixture = _Fixture()..hasContact = false;
    await fixture.pump(tester);
    await tap(tester, '產生配對碼');
    expect(find.text('A' * 22), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'B' * 22);
    await tap(tester, '同意配對');
    expect(find.textContaining('等好友輸入'), findsOneWidget);
    expect(find.text('選擇站牌或路線'), findsNothing);
    expect(find.textContaining('公園'), findsNothing);
    expect(fixture.requests.where((r) => r.method == 'PUT'), isEmpty);
    await tap(tester, '取消配對');
    expect(find.textContaining('等好友輸入'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rejected code cannot hide another active share', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..sharing = true
      ..approvalStatus = 404;
    await fixture.pump(tester);
    expect(find.text('停止分享'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'C' * 22);
    await tap(tester, '同意配對');
    expect(find.textContaining('配對碼已失效'), findsOneWidget);
    expect(find.text('停止分享'), findsOneWidget);
    expect(find.textContaining('我：35 · 公園'), findsOneWidget);
    expect(fixture.requests.map((r) => r.method), ['GET', 'POST', 'GET']);

    await tap(tester, '停止分享');
    expect(fixture.sharing, isFalse);
    expect(find.textContaining('我：35 · 公園'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rechecking a rejected pairing never restores a removed friend', (
    tester,
  ) async {
    final fixture = _Fixture()..approvalStatus = 409;
    await fixture.pump(tester);
    expect(find.textContaining('好友：35'), findsOneWidget);
    fixture.hasContact = false;
    fixture.heldRead = Completer<void>();
    await tester.enterText(find.byType(TextField), 'C' * 22);
    await tester.tap(find.text('同意配對'));
    await tester.pump();
    expect(fixture.requests.map((r) => r.method), ['GET', 'POST', 'GET']);
    expect(find.textContaining('好友：35'), findsNothing);
    fixture.heldRead!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('好友：35'), findsNothing);
    expect(find.text('選擇站牌或路線'), findsNothing);
    expect(find.textContaining('已同意配對。'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an unavailable list after a bad code still allows stop-all', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..sharing = true
      ..approvalStatus = 422;
    await fixture.pump(tester);
    fixture.readStatus = 503;
    await tester.enterText(find.byType(TextField), 'invalid');
    await tap(tester, '同意配對');
    expect(fixture.requests.map((r) => r.method), ['GET', 'POST', 'GET']);
    expect(find.textContaining('公園'), findsNothing);
    expect(find.textContaining('無法確認結果'), findsOneWidget);
    await tap(tester, '停止全部');
    expect(fixture.sharing, isFalse);
    expect(find.textContaining('已停止全部分享。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editing a station clears the selection and consent', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.pump(tester);
    await tap(tester, '選擇站牌或路線');
    await tester.enterText(find.byType(TextField).last, '公園');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tap(tester, '35 · 公園');
    await tap(tester, '一併分享「公園」站');
    await tap(tester, '已和好友核對 BC012345EF');
    await tester.enterText(find.byType(TextField).last, '車站');
    await tester.pumpAndSettle();
    expect(find.text('分享路線和站牌'), findsNothing);
    expect(find.text('只分享路線'), findsNothing);
    expect(fixture.requests.where((r) => r.method == 'PUT'), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final includeStop in [false, true]) {
    testWidgets(
      'verified selection includes raw station only if chosen ($includeStop)',
      (tester) async {
        final fixture = _Fixture();
        await fixture.pump(tester);
        expect(find.textContaining('好友：35 · 公園'), findsOneWidget);
        await tap(tester, '選擇站牌或路線');
        await tester.enterText(find.byType(TextField).last, '公園');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tap(tester, '35 · 公園');
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '只分享路線'))
              .onPressed,
          isNull,
        );
        if (includeStop) await tap(tester, '一併分享「公園」站');
        await tap(tester, '15 分鐘');
        await tap(tester, '已和好友核對 BC012345EF');
        expect(fixture.requests.where((r) => r.method == 'PUT'), isEmpty);
        await tap(tester, includeStop ? '分享路線和站牌' : '只分享路線');
        final write = fixture.requests.singleWhere((r) => r.method == 'PUT');
        expect(jsonDecode(write.body), {
          'link_id': 'H' * 22,
          'revision': 7,
          'minutes': 15,
          'route_id': 'R1',
          if (includeStop) 'stop_id': 'S0005',
        });
        await tap(tester, '停止分享');
        expect(fixture.sharing, isFalse);
        await tap(tester, '解除配對');
        await tap(tester, '確定解除雙方配對');
        expect(fixture.hasContact, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'a throttled stop and immediate stop-all remain unconfirmed until retry',
    (tester) async {
      final fixture = _Fixture()
        ..sharing = true
        ..revokeFailure = http.Response(
          '',
          429,
          headers: {'retry-after': '95'},
        );
      await fixture.pump(tester);
      final earliest = DateTime.now().add(const Duration(seconds: 95));
      await tap(tester, '停止分享');
      expect(find.textContaining('未確認停止分享'), findsOneWidget);
      final message = tester.widget<Text>(find.textContaining('未確認停止分享')).data!;
      final retry = RegExp(
        r'\d{4}-\d\d-\d\d \d\d:\d\d:\d\d',
      ).firstMatch(message)![0]!;
      expect(DateTime.parse(retry).isBefore(earliest), isFalse);
      expect(
        DateTime.parse(
          retry,
        ).isAfter(DateTime.now().add(const Duration(seconds: 96))),
        isFalse,
      );
      expect(find.textContaining('仍可停止'), findsNothing);

      await tap(tester, '停止全部');
      expect(find.textContaining('未確認停止全部分享'), findsOneWidget);
      expect(find.textContaining(retry), findsOneWidget);
      expect(find.textContaining('已停止'), findsNothing);
      expect(find.textContaining('公園'), findsNothing);
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.sharing, isTrue);
      expect(fixture.requests.map((r) => r.url.pathSegments.last), [
        'meetups',
        'stop',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a limited disconnect is not a confirmed unpairing', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..sharing = true
      ..revokeFailure = http.Response('', 429);
    await fixture.pump(tester);
    await tap(tester, '解除配對');
    await tap(tester, '確定解除雙方配對');
    expect(find.textContaining('未確認解除配對'), findsOneWidget);
    expect(fixture.hasContact, isTrue);
    expect(fixture.sharing, isTrue);
    expect(fixture.requests.last.url.pathSegments.last, 'disconnect');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only an acknowledged manual retry confirms stop-all', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..sharing = true
      ..revokeFailure = http.Response('', 429, headers: {'retry-after': '0'});
    await fixture.pump(tester);
    await tap(tester, '停止全部');
    expect(find.textContaining('未確認停止全部分享'), findsOneWidget);
    expect(fixture.sharing, isTrue);
    fixture.revokeFailure = null;
    await tester.pump(const Duration(seconds: 10));
    expect(fixture.sharing, isTrue);
    await tap(tester, '停止全部');
    expect(fixture.sharing, isFalse);
    expect(find.text('已停止全部分享。'), findsOneWidget);
    expect(find.textContaining('未確認'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'poll cooldown still allows stopping all, without a loaded contact list',
    (tester) async {
      final fixture = _Fixture()
        ..sharing = true
        ..readStatus = 429;
      await fixture.pump(tester);
      await tap(tester, '停止全部');
      expect(fixture.sharing, isFalse);
      expect(fixture.requests.last.url.pathSegments.last, 'stop-all');
      expect(find.textContaining('已停止全部分享'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'no polling under another page; reject late response and clear on logout',
    (tester) async {
      final fixture = _Fixture();
      await fixture.pump(tester);
      fixture.heldRead = Completer<void>();
      await tester.pump(const Duration(seconds: 11));
      expect(fixture.requests, hasLength(2));
      unawaited(
        fixture.key.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('other')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      fixture.heldRead!.complete();
      fixture.heldRead = null;
      fixture.hasContact = false;
      await tester.pump(const Duration(seconds: 35));
      expect(fixture.requests, hasLength(2));
      expect(find.textContaining('公園', skipOffstage: false), findsNothing);
      fixture.key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(fixture.requests, hasLength(3));
      expect(find.textContaining('公園'), findsNothing);
      fixture.controller.signOut();
      await tester.pumpAndSettle();
      expect(find.text('請先登入'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final status in [429, 503]) {
    testWidgets('a failed poll keeps what was typed and retries ($status)', (
      tester,
    ) async {
      final fixture = _Fixture()..sharing = true;
      await fixture.pump(tester);
      await tap(tester, '產生配對碼');
      await tester.enterText(find.byType(TextField).first, 'B' * 22);
      await tap(tester, '選擇站牌或路線');
      await tester.enterText(find.byType(TextField).last, '公園');
      await tester.pump();

      fixture.readStatus = status;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.textContaining('稍後會自動重試'), findsOneWidget);
      expect(find.text('A' * 22), findsOneWidget);
      expect(find.text('B' * 22), findsOneWidget);
      expect(find.widgetWithText(TextField, '公園'), findsOneWidget);
      expect(find.text('停止分享'), findsOneWidget);
      // A share the friend may have withdrawn is not shown as current.
      expect(find.textContaining('好友：35'), findsNothing);
      expect(find.text('好友尚未分享'), findsNothing);

      if (status == 503) {
        fixture.readStatus = 200;
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        expect(find.textContaining('稍後會自動重試'), findsNothing);
        expect(find.textContaining('好友：35'), findsOneWidget);
        expect(find.text('B' * 22), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a new code stays visible when the list cannot be read', (
    tester,
  ) async {
    final fixture = _Fixture()..hasContact = false;
    await fixture.pump(tester);
    fixture.readStatus = 503;
    await tap(tester, '產生配對碼');
    expect(find.text('A' * 22), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rejected friend code leaves your own code up', (tester) async {
    final fixture = _Fixture()..approvalStatus = 422;
    await fixture.pump(tester);
    await tap(tester, '產生配對碼');
    await tester.enterText(find.byType(TextField), 'invalid');
    await tap(tester, '同意配對');
    expect(find.textContaining('配對碼格式不正確'), findsOneWidget);
    expect(find.text('A' * 22), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('local deadline, background and failed refresh clear snapshots', (
    tester,
  ) async {
    final fixture = _Fixture()..ttl = 3;
    await fixture.pump(tester);
    expect(find.textContaining('好友：35'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('好友：35'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 1));
    expect(fixture.requests, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(fixture.requests, hasLength(2));
    await tester.enterText(find.byType(TextField), 'temporary-code');
    fixture.readStatus = 401;
    await tester.tap(find.byTooltip('重新整理'));
    await tester.pumpAndSettle();
    expect(find.text('temporary-code'), findsNothing);
    expect(find.textContaining('好友：35'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
