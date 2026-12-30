part of '../route_detail_screen_loading_test.dart';

/// Share the real launch, request, foreground, map and monitor harness with
/// the unmodified route scenarios. Never stand up a second Studio controller.
void _routePackScenarios() {
  Finder key(String name) => find.byKey(ValueKey(name));
  Finder tile(int stop, [int path = 1]) => key('route-detail-stop-$path-$stop');
  Finder action(Finder parent, TransitAction action) => find.descendant(
    of: parent,
    matching: find.byWidgetPredicate(
      (w) => w is TransitActionButton && w.action == action,
    ),
  );
  AppController host(WidgetTester tester) =>
      AppControllerScope.read(tester.element(find.byType(RouteDetailScreen)));

  Future<void> install(WidgetTester tester, String name) async {
    // Avoid carrying a cached asynchronous value across fake test clocks.
    final source = await rootBundle.loadString(
      'assets/ui_packs/$name.json',
      cache: false,
    );
    final library = host(tester).uiPacks;
    final entry = await library.install(
      UiPack.decode(source),
      PackOrigin.catalog,
    );
    await library.activate(entry);
    await _frames(tester, 2);
  }

  Future<void> serve(
    WidgetTester tester,
    _Repository repository,
    RouteDetailData data,
  ) async {
    repository.topologyRequests.single.complete(data);
    repository.primaryRequests.single.complete(data);
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      repository.familyRequests.single.selected,
    );
    await _frames(tester);
  }

  group('Studio routes', () {
    _screenTest(
      'topology and live rows use one request; switching paths and restoring do not reload',
      (tester, repository) async {
        await install(tester, 'radar');
        final screen = tester.state(find.byType(RouteDetailScreen));
        repository.topologyRequests.single.complete(_detail());
        await _frames(tester, 6);
        expect(key('route-pack-strip'), findsOneWidget);
        expect(find.byType(PackFleet), findsOneWidget);
        expect(
          tester.widget<EtaBadge>(find.byType(EtaBadge).first).isLoading,
          isTrue,
        );
        final live = _detail(eta: 300, withBus: true);
        repository.primaryRequests.single.complete(live);
        await _frames(tester);
        repository.familyRequests.single.completer.complete(live);
        await _frames(tester);
        expect(key('route-pack-fleet-0'), findsOneWidget);
        expect(key('route-detail-trailing-status-1-1'), findsOneWidget);
        final badge = tester.widget<EtaBadge>(
          find.descendant(of: tile(1), matching: find.byType(EtaBadge)),
        );
        expect(badge.stop, same(live.stopsByPath[1]!.first));
        expect(badge.isLoading, isFalse);
        final old = tester.widget<TransitActionButton>(
          action(tile(1), TransitAction.favorite),
        );
        await tester.tap(key('route-pack-picker'));
        await _frames(tester);
        await tester.tap(key('route-pack-path-0'));
        await _frames(tester, 8);
        expect(tile(1, 0), findsOneWidget);
        expect(key('route-pack-fleet-0'), findsNothing);
        old.onPressed!();
        await _frames(tester, 2);
        expect(find.byType(Dialog), findsNothing);
        await tester.tap(key('route-pack-dock-nextDirection'));
        await _frames(tester);
        expect(tile(1), findsOneWidget);
        await tester.tap(key('route-pack-restore'));
        await _frames(tester);
        expect(host(tester).uiPacks.active, isNull);
        expect(tester.state(find.byType(RouteDetailScreen)), same(screen));
        expect(key('route-pack-strip'), findsNothing);
        expect(find.byType(TransitTile), findsNothing);
        expect(find.byType(TabBar), findsOneWidget);
        expect(tile(1), findsOneWidget);
        expect(
          find.byKey(const ValueKey('route-detail-trailing-status-1-1')),
          findsOneWidget,
        );
        expect(repository.primaryRequests, hasLength(1));
        expect(repository.topologyRequests, hasLength(1));
        expect(repository.familyRequests, hasLength(1));
      },
    );

    _screenTest(
      'tap expands only one stop, survives family refresh and retains native stop menu',
      (tester, repository) async {
        await install(tester, 'ticket');
        repository.topologyRequests.single.complete(_detail());
        repository.primaryRequests.single.complete(_detail(eta: 300));
        await _frames(tester);
        expect(
          tester.getTopLeft(key('route-pack-strip')).dy,
          greaterThan(tester.getTopLeft(tile(1)).dy),
        );
        expect(action(tile(1), TransitAction.favorite), findsNothing);
        await tester.tap(find.text('返程站1'));
        await _frames(tester);
        expect(action(tile(1), TransitAction.favorite), findsOneWidget);
        expect(action(tile(1), TransitAction.remind), findsNothing);
        repository.familyRequests.single.completer.complete(
          _detail(eta: 120, withBus: true),
        );
        await _frames(tester);
        expect(action(tile(1), TransitAction.favorite), findsOneWidget);
        expect(key('route-detail-trailing-status-1-1'), findsOneWidget);
        expect(
          tester.widget<EtaBadge>(find.byType(EtaBadge).first).stop.sec,
          120,
        );
        await tester.ensureVisible(tile(2));
        await tester.tap(find.text('返程站2'));
        await _frames(tester);
        expect(action(tile(1), TransitAction.favorite), findsNothing);
        expect(action(tile(2), TransitAction.favorite), findsOneWidget);
        expect(repository.primaryRequests, hasLength(1));
        await tester.tap(action(tile(2), TransitAction.open));
        await _frames(tester);
        expect(find.byType(SimpleDialog), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text('返程站2'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text('收藏此站牌'),
          ),
          findsOneWidget,
        );
      },
    );

    _screenTest(
      'map is the original live sheet, not a second template database',
      (tester, repository) async {
        await install(tester, 'radar');
        await serve(tester, repository, _detail(eta: 240, withBus: true));
        await tester.tap(key('route-pack-dock-map'));
        await _frames(tester, 8);
        final sheet = tester.widget<RouteBusMapSheet>(
          find.byType(RouteBusMapSheet),
        );
        expect(sheet.liveStopsByPathListenable!.value[1]!.first.sec, 240);
        expect(sheet.selectedPathIdListenable.value, 1);
        expect(repository.topologyRequests, hasLength(1));
        expect(repository.primaryRequests, hasLength(1));
      },
    );

    _screenTest(
      'wide map can lead the list and retains native identity on recovery',
      (tester, repository) async {
        tester.view
          ..physicalSize = const Size(1360, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await install(tester, 'radar');
        await serve(tester, repository, _detail(eta: 120));
        final map = find.byType(RouteBusMapSheet);
        final mapState = tester.state(map);
        expect(
          tester.getTopLeft(map).dx,
          lessThan(tester.getTopLeft(tile(1)).dx),
        );
        await tester.tap(key('route-pack-restore'));
        await _frames(tester);
        expect(tester.state(map), same(mapState));
        expect(
          tester.getTopLeft(map).dx,
          greaterThan(tester.getTopLeft(tile(1)).dx),
        );
        expect(repository.primaryRequests, hasLength(1));
      },
    );

    _screenTest(
      'long mixed-height route jumps to the actual anchor without eager row construction',
      (tester, repository) async {
        tester.view
          ..physicalSize = const Size(345, 675)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await install(tester, 'radar');
        final base = _detail(eta: 180, withBus: true);
        final stops = base.stopsByPath[1]!;
        final data = RouteDetailData(
          route: base.route,
          paths: base.paths,
          hasLiveData: true,
          stopsByPath: {
            0: base.stopsByPath[0]!,
            1: [
              for (int i = 1; i <= 160; i++)
                StopInfo(
                  routeKey: 500,
                  pathId: 1,
                  stopId: i,
                  sequence: i,
                  stopName: i <= 60 ? '沿河道路上比較長的轉乘站名第$i站（圖書館及轉運中心）' : '短站$i',
                  lat: 25,
                  lon: 121,
                  sec: 180,
                  buses: i == 129 ? stops.first.buses : const [],
                ),
            ],
          },
        );
        await serve(tester, repository, data);
        expect(find.byType(PackRouteStop).evaluate().length, lessThan(20));
        expect(tile(129), findsNothing);
        await tester.tap(key('route-pack-fleet-0'));
        await _frames(tester, 20);
        expect(tile(129).hitTestable(), findsOneWidget);
        expect(find.byType(PackRouteStop).evaluate().length, lessThan(24));
        expect(repository.topologyRequests, hasLength(1));
        expect(repository.primaryRequests, hasLength(1));
      },
    );

    _remoteTripTest(
      'expanding a reminder or cancelling confirmation never takes over its trip',
      reminder: true,
      (tester, repository, fake) async {
        await install(tester, 'ticket');
        await tester.ensureVisible(tile(3));
        await _frames(tester);
        await tester.tap(find.text('返程站3'));
        await _frames(tester);
        final remind = action(tile(3), TransitAction.remind);
        await tester.ensureVisible(remind);
        await tester.tap(remind);
        await _frames(tester);
        expect(key('route-pack-confirm-reminder'), findsOneWidget);
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        await tester.tap(find.text('取消'));
        await _frames(tester);
        expect(key('route-pack-confirm-reminder'), findsNothing);
        await tester.tap(key('route-pack-restore'));
        await _frames(tester);
        Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
        await _frames(tester, 8);
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
        expect(fake.reports, isEmpty);
      },
    );

    _screenTest(
      'explicit reminder confirmation hands exactly the selected stop to the monitor',
      initialStopId: 3,
      initialDestinationStopId: 8,
      (tester, repository) async {
        await install(tester, 'ticket');
        final sessions = await _watchTheTripOnScreen(tester, repository);
        await tester.ensureVisible(tile(4));
        await _frames(tester);
        await tester.tap(find.text('返程站4'));
        await _frames(tester);
        final remind = action(tile(4), TransitAction.remind);
        await tester.ensureVisible(remind);
        await tester.tap(remind);
        await _frames(tester);
        expect(sessions.last['destinationStopId'], 8);
        await tester.tap(key('route-pack-confirm-reminder'));
        await _frames(tester, 8);
        expect(sessions.last['destinationStopId'], 4);
        expect(sessions.last['boardingStopId'], 3);
      },
    );
  });
}
