import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/bus_pk_matcher.dart';
import 'package:taiwanbus_flutter/core/models.dart';

StopInfo _stop({
  required int stopId,
  required String name,
  required int sequence,
  double lat = 25.0478,
  double lon = 121.5170,
  String? rawStopId,
  int? sec,
  String? msg,
  String? t,
  String? etaReferenceAt,
  List<StopEta> etas = const [],
}) {
  return StopInfo(
    routeKey: 1,
    pathId: 0,
    stopId: stopId,
    rawStopId: rawStopId,
    stopName: name,
    sequence: sequence,
    lat: lat,
    lon: lon,
    sec: sec,
    msg: msg,
    t: t,
    etaReferenceAt: etaReferenceAt,
    etas: etas,
  );
}

RouteSummary _summary(int routeKey, String name) {
  return RouteSummary(
    sourceProvider: 'tpe',
    hashMd5: '',
    routeKey: routeKey,
    routeId: 'TPE$routeKey',
    routeName: name,
    officialRouteName: name,
    description: '',
    category: '',
    sequence: 0,
    rtrip: 0,
  );
}

void main() {
  test('PK never treats out-of-range feed timestamps as a countdown', () {
    final now = DateTime.utc(2026, 12, 13);
    final stop = _stop(
      stopId: 1,
      name: 'City Hall',
      sequence: 1,
      t: '8640000000000001',
      etas: [
        const StopEta(sec: 50, vehicleId: 'A'),
        StopEta(
          sec: 40,
          vehicleId: 'B',
          etaReferenceAt: '99999999999999999',
          updatedAt: now
              .subtract(const Duration(seconds: 10))
              .toIso8601String(),
        ),
      ],
    );
    expect(extractBusPkSideEta(stop, now: now).etaSeconds, [30, 50]);
  });

  group('matchCommonStops', () {
    test('matches exact rawStopId first and extracts multi-bus ETAs', () {
      final now = DateTime(2026, 12, 11, 10, 0, 0);
      final stopsA = [
        _stop(
          stopId: 1,
          rawStopId: 'TPE-1001',
          name: '台北車站(忠孝)',
          sequence: 1,
          lat: 25.0462,
          lon: 121.5175,
          etas: const [
            StopEta(sec: 180, vehicleId: 'EAA-001'),
            StopEta(sec: 720, vehicleId: 'EAA-002'),
          ],
        ),
        _stop(
          stopId: 2,
          rawStopId: 'TPE-1002',
          name: '捷運西門站',
          sequence: 2,
          lat: 25.0421,
          lon: 121.5081,
          sec: 660,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 11,
          rawStopId: 'TPE-1001',
          name: '臺北車站(忠孝)',
          sequence: 5,
          lat: 25.0462,
          lon: 121.5175,
          sec: 420,
        ),
        _stop(
          stopId: 12,
          rawStopId: 'TPE-1002',
          name: '捷運西門站',
          sequence: 6,
          lat: 25.0421,
          lon: 121.5081,
          etas: const [
            StopEta(sec: 300, vehicleId: 'EBB-001'),
            StopEta(sec: 1080, vehicleId: 'EBB-002'),
          ],
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB, now: now);
      expect(common, hasLength(2));

      expect(common[0].matchKind, BusPkStopMatchKind.exactStopId);
      expect(common[0].etaA.etaSeconds, [180, 720]);
      expect(common[0].etaB.etaSeconds, [420]);
      expect(common[0].winner, BusPkWinner.routeA);

      expect(common[1].matchKind, BusPkStopMatchKind.exactStopId);
      expect(common[1].etaA.etaSeconds, [660]);
      expect(common[1].etaB.etaSeconds, [300, 1080]);
      expect(common[1].winner, BusPkWinner.routeB);
    });

    test(
      'a reused cross-provider stop ID cannot drive direction selection',
      () {
        final taichung = _stop(
          stopId: 1,
          rawStopId: '1268',
          name: '頂何厝(專用道)',
          sequence: 1,
          lat: 24.161,
          lon: 120.651,
        );
        final taoyuan = _stop(
          stopId: 2,
          rawStopId: '1268',
          name: '桃園公車站',
          sequence: 1,
          lat: 24.990,
          lon: 121.313,
        );
        final nearby = _stop(
          stopId: 3,
          rawStopId: '3012',
          name: '頂何厝(專用道)',
          sequence: 1,
          lat: 24.1611,
          lon: 120.651,
        );
        expect(
          matchCommonStops([taichung], [taoyuan], sameStopIdNamespace: false),
          isEmpty,
        );
        expect(
          matchCommonStops(
            [taichung],
            [nearby],
            sameStopIdNamespace: false,
          ).single.matchKind,
          BusPkStopMatchKind.exactName,
        );

        final unknownLocation = _stop(
          stopId: 4,
          rawStopId: '1268',
          name: taichung.stopName,
          sequence: 1,
          lat: 0,
          lon: 0,
        );
        expect(
          matchCommonStops(
            [taichung],
            [unknownLocation],
            sameStopIdNamespace: false,
          ),
          isEmpty,
        );
        expect(
          matchCommonStops([taichung], [unknownLocation]).single.matchKind,
          BusPkStopMatchKind.exactStopId,
        );

        final a = RouteDetailData(
          route: _summary(1, '307'),
          paths: const [PathInfo(routeKey: 1, pathId: 0, name: '甲')],
          stopsByPath: {
            0: [taichung],
          },
          hasLiveData: false,
        );
        final b = RouteDetailData(
          route: _summary(2, '1'),
          paths: const [
            PathInfo(routeKey: 2, pathId: 0, name: '乙'),
            PathInfo(routeKey: 2, pathId: 1, name: '丙'),
          ],
          stopsByPath: {
            0: [taoyuan],
            1: [nearby],
          },
          hasLiveData: false,
        );
        expect(
          bestMatchingPathIdForRouteB(
            detailA: a,
            pathIdA: 0,
            detailB: b,
            sameStopIdNamespace: false,
          ),
          1,
        );
        expect(
          findBestCommonDirectionPair(
            a,
            b,
            sameStopIdNamespace: false,
          )?.pathIdB,
          1,
        );
      },
    );

    test('rejects same-name stops that are far apart (#50)', () {
      final stopsA = [
        _stop(
          stopId: 1,
          name: '中山路口',
          sequence: 1,
          lat: 25.0500,
          lon: 121.5200,
          sec: 120,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 2,
          name: '中山路口',
          sequence: 1,
          // ~550m away
          lat: 25.0550,
          lon: 121.5200,
          sec: 180,
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB);
      expect(common, isEmpty);
    });

    test('matches parenthetical base-name variants within 150m', () {
      final stopsA = [
        _stop(
          stopId: 1,
          name: '台北車站(忠孝)',
          sequence: 1,
          lat: 25.0462,
          lon: 121.5175,
          sec: 240,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 2,
          name: '臺北車站',
          sequence: 3,
          // ~30m away
          lat: 25.0464,
          lon: 121.5177,
          sec: 240,
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB);
      expect(common, hasLength(1));
      expect(common.first.matchKind, BusPkStopMatchKind.baseName);
      expect(common.first.winner, BusPkWinner.tie);
    });

    test('matches co-located stops with different names within 80m', () {
      final stopsA = [
        _stop(
          stopId: 1,
          name: '捷運西門站',
          sequence: 2,
          lat: 25.0421,
          lon: 121.5081,
          sec: 300,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 2,
          name: '西門市場',
          sequence: 4,
          // ~35m away
          lat: 25.0424,
          lon: 121.5082,
          sec: 120,
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB);
      expect(common, hasLength(1));
      expect(common.first.matchKind, BusPkStopMatchKind.nearbyDifferentName);
      expect(common.first.hasDifferentNames, isTrue);
      expect(common.first.distanceMeters, lessThan(80));
      expect(common.first.winner, BusPkWinner.routeB);
    });

    test('prefers closer pole when multiple same-name stops exist', () {
      final stopsA = [
        _stop(
          stopId: 1,
          name: '捷運南屯站(文心路)',
          sequence: 1,
          lat: 24.1400,
          lon: 120.6460,
          sec: 180,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 2,
          name: '捷運南屯站(文心路)',
          sequence: 1,
          // ~90m away (opposite side)
          lat: 24.1408,
          lon: 120.6460,
          sec: 600,
        ),
        _stop(
          stopId: 3,
          name: '捷運南屯站(文心路)',
          sequence: 2,
          // ~11m away (same side)
          lat: 24.1401,
          lon: 120.6460,
          sec: 120,
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB);
      expect(common, hasLength(1));
      expect(common.first.stopB.stopId, 3);
      expect(common.first.winner, BusPkWinner.routeB);
    });

    test('handles one side having status message and no live ETA', () {
      final stopsA = [
        _stop(
          stopId: 1,
          name: '市政府',
          sequence: 1,
          sec: 300,
        ),
      ];
      final stopsB = [
        _stop(
          stopId: 2,
          name: '市政府',
          sequence: 1,
          msg: '末班已過',
        ),
      ];

      final common = matchCommonStops(stopsA, stopsB);
      expect(common, hasLength(1));
      expect(common.first.winner, BusPkWinner.routeA);
      expect(common.first.etaB.hasLiveEta, isFalse);
      expect(common.first.etaB.statusMessage, '末班已過');
    });

    test('bestMatchingPathIdForRouteB and findBestCommonDirectionPair pick overlapping direction', () {
      final detailA = RouteDetailData(
        route: _summary(1, '307'),
        paths: const [
          PathInfo(routeKey: 1, pathId: 0, name: '撫遠街'),
          PathInfo(routeKey: 1, pathId: 1, name: '板橋'),
        ],
        stopsByPath: {
          0: [
            _stop(stopId: 1, name: '台北車站', sequence: 1, lat: 25.0462, lon: 121.5175),
            _stop(stopId: 2, name: '中華路北站', sequence: 2, lat: 25.0445, lon: 121.5095),
          ],
          1: [
            _stop(stopId: 3, name: '南京三民', sequence: 1, lat: 25.0515, lon: 121.5640),
          ],
        },
        hasLiveData: true,
      );

      final detailB = RouteDetailData(
        route: _summary(2, '265'),
        paths: const [
          PathInfo(routeKey: 2, pathId: 0, name: '土城'),
          PathInfo(routeKey: 2, pathId: 1, name: '行政院'),
        ],
        stopsByPath: {
          0: [
            _stop(stopId: 21, name: '板橋車站', sequence: 1, lat: 25.0140, lon: 121.4637),
          ],
          1: [
            _stop(stopId: 22, name: '台北車站', sequence: 1, lat: 25.0462, lon: 121.5175),
            _stop(stopId: 23, name: '中華路北站', sequence: 2, lat: 25.0445, lon: 121.5095),
          ],
        },
        hasLiveData: true,
      );

      expect(
        bestMatchingPathIdForRouteB(
          detailA: detailA,
          pathIdA: 0,
          detailB: detailB,
        ),
        1,
      );

      final bestPair = findBestCommonDirectionPair(detailA, detailB);
      expect(bestPair, isNotNull);
      expect(bestPair!.pathIdA, 0);
      expect(bestPair.pathIdB, 1);
      expect(bestPair.commonStopCount, 2);
    });

    test('equal overlap prefers the direction sharing physical stop IDs', () {
      // TXG 300 / 301 at 第二市場: same name on both sides, only 19 m apart.
      StopInfo market(int id, int sequence) => _stop(
        stopId: id,
        rawStopId: '$id',
        name: '第二市場(臺灣大道)',
        sequence: sequence,
        lat: id == 1754 ? 24.141998 : 24.141863,
        lon: id == 1754 ? 120.680134 : 120.680019,
      );
      final a = RouteDetailData(
        route: _summary(300, '300'),
        paths: const [PathInfo(routeKey: 300, pathId: 1, name: '靜宜大學')],
        stopsByPath: {
          1: [market(1754, 2)],
        },
        hasLiveData: false,
      );
      final b = RouteDetailData(
        route: _summary(301, '301'),
        paths: const [
          PathInfo(routeKey: 301, pathId: 0, name: '新光里(新福路)'),
          PathInfo(routeKey: 301, pathId: 1, name: '靜宜大學'),
        ],
        stopsByPath: {
          0: [market(13530, 23)],
          1: [market(1754, 12)],
        },
        hasLiveData: false,
      );
      expect(
        bestMatchingPathIdForRouteB(detailA: a, pathIdA: 1, detailB: b),
        1,
      );
      final pair = findBestCommonDirectionPair(a, b);
      expect(pair?.pathIdA, 1);
      expect(pair?.pathIdB, 1);
      expect(pair?.commonStopCount, 1);
      // Matching numbers across providers must not override stable order.
      expect(
        bestMatchingPathIdForRouteB(
          detailA: a,
          pathIdA: 1,
          detailB: b,
          sameStopIdNamespace: false,
        ),
        0,
      );
    });

    test('a status alone does not mean the other bus is out of service', () {
      const known = BusPkSideEta(etaSeconds: [300]);
      for (final message in [
        '進站中',
        '即將進站',
        '末班車即將進站',
        '末班車尚未駛離',
        'Arriving',
        'Bus approaching',
        '資料更新中',
      ]) {
        final other = BusPkSideEta(
          etaSeconds: const [],
          statusMessage: message,
        );
        expect(
          determineBusPkWinner(known, other),
          BusPkWinner.none,
          reason: message,
        );
        expect(
          determineBusPkWinner(other, known),
          BusPkWinner.none,
          reason: message,
        );
      }

      for (final message in [
        ' 末班車：已經駛離。 ',
        '尚未發車',
        '今日未營運',
        '交管不停靠',
        'Not departed',
        'Last bus departed',
      ]) {
        final other = BusPkSideEta(
          etaSeconds: const [],
          statusMessage: message,
        );
        expect(
          determineBusPkWinner(known, other),
          BusPkWinner.routeA,
          reason: message,
        );
        expect(
          determineBusPkWinner(other, known),
          BusPkWinner.routeB,
          reason: message,
        );
      }
    });

    test('an explicit arriving flag still beats a five-minute ETA', () {
      final arriving = extractBusPkSideEta(
        _stop(
          stopId: 1,
          name: '共同站',
          sequence: 1,
          msg: '進站中',
          etas: const [StopEta(isArriving: true)],
        ),
      );
      const known = BusPkSideEta(etaSeconds: [300]);
      expect(arriving.soonestSeconds, 0);
      expect(determineBusPkWinner(arriving, known), BusPkWinner.routeA);
    });

    test('does not award a winner when the other route ETA is unknown', () {
      const known = BusPkSideEta(etaSeconds: [180]);
      const unknown = BusPkSideEta(etaSeconds: []);
      const departed = BusPkSideEta(
        etaSeconds: [],
        statusMessage: '末班駛離',
      );

      expect(determineBusPkWinner(known, unknown), BusPkWinner.none);
      expect(determineBusPkWinner(unknown, known), BusPkWinner.none);
      expect(determineBusPkWinner(known, departed), BusPkWinner.routeA);
      expect(determineBusPkWinner(departed, known), BusPkWinner.routeB);
    });
  });
}
