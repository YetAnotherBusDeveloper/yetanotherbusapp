part of '../route_detail_screen_loading_test.dart';

class _ToolRequests extends _Repository {
  final calls = <String>[];

  @override
  Future<List<RouteSummary>> getRouteFamily(
    RouteSummary route, {
    required BusProvider provider,
  }) async => [route];

  @override
  Future<Map<String, bool>> fetchHolidaysForYear(int year) async => {};

  @override
  Future<List<RouteOperator>> fetchRouteOperators(String routeId) async {
    calls.add('operator:$routeId');
    return const [RouteOperator(operatorId: 'fixture', name: '測試客運')];
  }

  @override
  Future<List<RouteScheduleEntry>> fetchStopEstimatedTimes(
    String routeId,
  ) async {
    calls.add('stop:$routeId');
    return const [];
  }

  @override
  Future<List<RouteScheduleEntry>> fetchRouteSchedule(String routeId) async {
    calls.add('line:$routeId');
    return const [];
  }
}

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
    for (final usePack in [true, false]) {
      _screenTest(
        'family path reorder retains the chosen direction and destination (pack: $usePack)',
        initialStopId: 1,
        initialDestinationStopId: 3,
        (tester, repository) async {
          if (usePack) await install(tester, 'ticket');
          final primary = _detail(eta: 180, outboundStops: false);
          repository.topologyRequests.single.complete(
            _detail(outboundStops: false),
          );
          repository.primaryRequests.single.complete(primary);
          await _frames(tester, 10);
          void expectTrip() {
            expect(tile(3), findsOneWidget);
            if (usePack) {
              final bound = tester.widget<PackRouteStop>(tile(3)).data;
              expect(bound.states, contains(TransitTest.destination));
              expect(bound.direction, '返程');
              expect(bound.eta, isNotNull);
              expect(
                tester
                    .widget<EtaBadge>(
                      find.descendant(
                        of: tile(3),
                        matching: find.byType(EtaBadge),
                      ),
                    )
                    .size,
                66,
              );
            } else {
              expect(
                find.descendant(of: tile(3), matching: find.text('下車站')),
                findsOneWidget,
              );
            }
          }

          expectTrip();
          repository.familyRequests.single.completer.complete(
            RouteDetailData(
              route: primary.route,
              paths: primary.paths.reversed.toList(),
              stopsByPath: primary.stopsByPath,
              hasLiveData: true,
            ),
          );
          await _frames(tester, 10);
          expectTrip();
          expect(repository.primaryRequests, hasLength(1));
        },
      );
    }

    for (final reuse in [false, true]) {
      _screenTest(
        'a confirmation from a retired layout cannot replace the current trip (reactivate: $reuse)',
        initialStopId: 3,
        initialDestinationStopId: 8,
        (tester, repository) async {
          await install(tester, 'ticket');
          final sessions = await _watchTheTripOnScreen(tester, repository);
          await tester.ensureVisible(tile(4));
          await _frames(tester);
          await tester.tap(find.text('返程站4'));
          await _frames(tester);
          final button = action(tile(4), TransitAction.remind);
          await tester.ensureVisible(button);
          await tester.tap(button);
          await _frames(tester);
          expect(key('route-pack-confirm-reminder'), findsOneWidget);
          final library = host(tester).uiPacks;
          final entry = library.active!;
          await library.useOriginal();
          // No intermediate paint: a key based on the installed record would
          // now be valid again even though this gesture has been revoked.
          if (reuse) await library.activate(entry);
          await _frames(tester, 2);
          await tester.tap(key('route-pack-confirm-reminder'));
          await _frames(tester, 8);
          expect(sessions.last['destinationStopId'], 8);
          expect(button, findsNothing);
          expect(find.byType(TransitTile), reuse ? findsWidgets : findsNothing);
        },
      );
    }

    for (final staleAtLoad in [true, false]) {
      _screenTest(
        'an expired vehicle leaves fleet, selector and conditions together (already stale: $staleAtLoad)',
        (tester, repository) async {
          final library = host(tester).uiPacks;
          final layout = UiPack.decode(
            jsonEncode({
              'schema': 1,
              'id': 'rider.expiry',
              'name': 'Expiry',
              'author': 'QA',
              'version': 1,
              'pages': [
                {
                  'id': 'go',
                  'title': 'Go',
                  'blocks': [
                    {'type': 'departures'},
                  ],
                },
              ],
              'surfaces': {
                'route': {
                  'header': {
                    'type': 'column',
                    'children': [
                      {
                        'type': 'button',
                        'action': 'info',
                        'when': 'hasVehicles',
                      },
                      {'type': 'fleet'},
                    ],
                  },
                  'item': {
                    'type': 'row',
                    'children': [
                      {'type': 'field', 'bind': 'stop'},
                      {
                        'type': 'button',
                        'action': 'favorite',
                        'when': 'hasVehicles',
                      },
                      {'type': 'vehicles'},
                      {'type': 'eta'},
                    ],
                  },
                },
              },
            }),
          );
          await library.activate(
            await library.install(layout, PackOrigin.local),
          );
          await serve(
            tester,
            repository,
            _detail(
              eta: 300,
              withBus: true,
              updatedAt: DateTime.now()
                  .subtract(maxRealtimeStopAge)
                  .add(Duration(seconds: staleAtLoad ? -60 : 6)),
            ),
          );
          if (!staleAtLoad) {
            expect(key('route-pack-fleet-0'), findsOneWidget);
            expect(key('route-detail-trailing-status-1-1'), findsOneWidget);
            expect(find.byType(TransitActionButton), findsNWidgets(2));
            await tester.pump(const Duration(seconds: 7));
          }
          expect(key('route-pack-fleet-0'), findsNothing);
          expect(find.byType(TransitActionButton), findsNothing);
          expect(key('route-detail-trailing-status-1-1'), findsNothing);
          expect(tile(1), findsOneWidget);
          expect(find.byType(EtaBadge), findsWidgets);
          expect(repository.primaryRequests, hasLength(1));
        },
      );
    }

    _screenTest(
      'layers change a whole direction without changing the trip, request or export',
      (tester, repository) async {
        await install(tester, 'layers');
        await serve(tester, repository, _detail(eta: 180));
        final state = tester.state(find.byType(RouteDetailScreen));
        final book = host(tester).uiPacks;
        final entry = book.active!;
        final original = entry.pack.source;
        Future<void> toggle(String name) async {
          await tester.tap(key('route-layers'));
          await _frames(tester, 2);
          await tester.tap(key('route-layer-$name'));
          await _frames(tester, 2);
        }

        List<EtaBadge> times() =>
            tester.widgetList<EtaBadge>(find.byType(EtaBadge)).toList();
        expect(times().length, greaterThan(1));
        expect(times().every((b) => b.size == 66), isTrue);
        await toggle('compact');
        expect(times().every((b) => b.size == 48), isTrue);
        expect(find.byTooltip('收藏此站牌'), findsNothing);
        await toggle('tools');
        expect(find.byTooltip('收藏此站牌'), findsWidgets);
        final list = find
            .ancestor(of: tile(2), matching: find.byType(ListView))
            .first;
        await tester.drag(list, const Offset(0, -430));
        await _frames(tester);
        final anchor = find.byType(PackRouteStop).hitTestable().first;
        final kept = tester.widget<PackRouteStop>(anchor).key!;
        await toggle('compact');
        expect(times().every((b) => b.size == 66), isTrue);
        expect(find.byKey(kept), findsOneWidget);
        await tester.tap(find.text('去程'));
        await _frames(tester, 7);
        expect(tile(1, 0), findsOneWidget);
        expect(find.byTooltip('收藏此站牌'), findsWidgets);
        expect(book.active!.pack.source, original);
        expect(tester.state(find.byType(RouteDetailScreen)), same(state));
        expect(repository.primaryRequests, hasLength(1));
        expect(repository.topologyRequests, hasLength(1));
        expect(repository.familyRequests, hasLength(1));
        await book.useOriginal();
        await _frames(tester, 2);
        await book.activate(entry);
        await _frames(tester, 2);
        expect(find.byTooltip('收藏此站牌'), findsNothing);
        expect(times().every((b) => b.size == 66), isTrue);
      },
    );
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

    for (final usePack in [false, true]) {
      _screenTest(
        'vehicle slot opens a scrollable native sheet on short screens (pack: $usePack)',
        (tester, repository) async {
          if (usePack) await install(tester, 'radar');
          await serve(tester, repository, _detail(eta: 120, withBus: true));
          await tester.tap(key('route-detail-trailing-status-1-1'));
          await _frames(tester, 7);
          expect(find.text('TEST-001'), findsOneWidget);
          final pin = key('route-detail-pin-bus-button');
          expect(pin, findsOneWidget);
          tester.view
            ..physicalSize = const Size(640, 320)
            ..devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _frames(tester);
          await tester.ensureVisible(pin);
          await _frames(tester);
          expect(pin.hitTestable(), findsOneWidget);
          expect(find.byType(SimpleDialog), findsNothing);
          expect(repository.primaryRequests, hasLength(1));
        },
      );
    }

    for (final route in [false, true]) {
      _screenTest(
        'favorite button requires the native group choice and keeps exact ids (route: $route)',
        (tester, repository) async {
          await install(tester, 'radar');
          final controller = host(tester);
          await controller.addFavoriteGroup(
            '測試分組',
            kind: route ? FavoriteGroupKind.route : FavoriteGroupKind.boarding,
          );
          await serve(tester, repository, _detail(eta: 240));
          final button = route
              ? action(find.byType(TransitTile), TransitAction.saveRoute)
              : action(tile(2), TransitAction.favorite);
          await tester.ensureVisible(button);
          await _frames(tester);
          await tester.tap(button);
          await _frames(tester, 7);
          expect(controller.favoriteGroups['測試分組'], isEmpty);
          expect(find.text('選擇最愛群組'), findsOneWidget);
          await tester.tap(find.text('測試分組'));
          await _frames(tester, 7);
          final result = controller.favoriteGroups['測試分組']!.single;
          if (route) {
            final saved = result as FavoriteRoute;
            expect(saved.routeId, 'TPE500');
            expect(saved.routeKey, 500);
          } else {
            final saved = result as FavoriteStop;
            expect(saved.routeKey, 500);
            expect(saved.pathId, 1);
            expect(saved.stopId, 2);
            expect(saved.destinationStopId, isNull);
            expect(find.byType(AlertDialog), findsOneWidget);
          }
        },
      );
    }

    _screenTest(
      'the composed stop schedule opens the native timetable for the tapped stop',
      repositoryFactory: _ToolRequests.new,
      (tester, repository) async {
        await install(tester, 'ticket');
        await serve(tester, repository, _detail(eta: 240));
        final calls = (repository as _ToolRequests).calls;
        expect(calls, isEmpty);
        await tester.tap(find.text('返程站2'));
        await _frames(tester);
        final schedule = action(tile(2), TransitAction.schedule);
        await tester.ensureVisible(schedule);
        await tester.tap(schedule);
        await _frames(tester, 7);
        expect(calls, ['stop:TPE500']);
        final sheet = find.byType(DraggableScrollableSheet);
        expect(
          find.descendant(of: sheet, matching: find.text('返程站2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('測試路線・預計時刻')),
          findsOneWidget,
        );
        expect(find.byType(SimpleDialog), findsNothing);
      },
    );

    _screenTest(
      'the composed route information control still opens the native route dialog',
      repositoryFactory: _ToolRequests.new,
      (tester, repository) async {
        await install(tester, 'ticket');
        await serve(tester, repository, _detail(eta: 240));
        final calls = (repository as _ToolRequests).calls;
        expect(calls, isEmpty);
        await tester.tap(key('route-pack-dock-info'));
        await _frames(tester, 7);
        expect(calls, unorderedEquals(['operator:TPE500', 'line:TPE500']));
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(of: dialog, matching: find.text('測試路線')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialog, matching: find.text('收藏路線')),
          findsOneWidget,
        );
      },
    );

    _screenTest(
      'jump and trip buttons focus the original target and drawer without editing the trip',
      initialStopId: 3,
      initialDestinationStopId: 8,
      (tester, repository) async {
        await install(tester, 'radar');
        final sessions = await _watchTheTripOnScreen(tester, repository);
        final list = find
            .ancestor(of: tile(3), matching: find.byType(ListView))
            .first;
        await tester.drag(list, const Offset(0, 800));
        await _frames(tester, 7);
        await tester.tap(
          action(find.byType(TransitTile), TransitAction.jumpDestination),
        );
        await _frames(tester, 12);
        expect(tile(8).hitTestable(), findsOneWidget);
        await tester.tap(key('route-pack-dock-trip'));
        await _frames(tester, 7);
        expect(find.byType(Drawer), findsOneWidget);
        expect(find.text('背景乘車提醒'), findsOneWidget);
        expect(sessions.last['boardingStopId'], 3);
        expect(sessions.last['destinationStopId'], 8);
        expect(repository.primaryRequests, hasLength(1));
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
