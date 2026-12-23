import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/widgets/bus_approach.dart';
import 'package:taiwanbus_flutter/widgets/fill_above.dart';
import 'package:taiwanbus_flutter/widgets/street_map.dart';
import 'package:taiwanbus_flutter/widgets/welcome_footage.dart';

import 'support/memory_bus_repository.dart';

/// Six stops from south to north, 1.1 kilometres apart.
class _Line extends MemoryBusRepository {
  static const south = 25.0;

  StopInfo stopAt(int index) => StopInfo(
    routeKey: 1,
    pathId: 0,
    stopId: index,
    stopName: '站$index',
    sequence: index,
    lat: south + index * .01,
    lon: 121.5,
  );

  @override
  Future<List<RoutePathPoint>> getRoutePathPoints(
    String routeId, {
    required int pathId,
  }) async => const [
    RoutePathPoint(lat: south, lon: 121.5),
    RoutePathPoint(lat: south + .025, lon: 121.5),
    RoutePathPoint(lat: south + .05, lon: 121.5),
  ];

  @override
  Future<List<StopInfo>> getStopsByRoute(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
  }) async => [for (var index = 5; index >= 0; index--) stopAt(index)];
}

RouteRealtimeBus _bus(
  String id,
  double lat, {
  double lon = 121.5,
  int minutesOld = 0,
}) => RouteRealtimeBus(
  id: id,
  routeId: 'TPE1',
  pathId: 0,
  lat: lat,
  lon: lon,
  updatedAt: DateTime.now().subtract(Duration(minutes: minutesOld)),
);

void main() {
  late StopApproach approach;

  setUp(() async {
    final line = _Line();
    approach = await StopApproach.load(
      line,
      provider: BusProvider.tpe,
      route: testRoute(1, '307', '撫遠街'),
      stop: line.stopAt(4),
    );
  });

  test('the next bus is the last one that has not passed the stop', () {
    expect(approach.stops.map((stop) => stop.name), [
      '站0',
      '站1',
      '站2',
      '站3',
      '站4',
    ]);
    final buses = [
      _bus('far', 25.004),
      _bus('next', 25.015),
      _bus('gone', 25.045),
      // On another street.
      _bus('lost', 25.035, lon: 121.52),
      _bus('old', 25.035, minutesOld: 9),
    ];
    final next = approach.nextOf(buses)!;
    expect(next.id, 'next');
    expect(next.stopsLeft, 3);
    expect(approach.stopBefore(next.at)!.name, '站1');

    // The time on the screen may be that of another one.
    expect(approach.nextOf(buses, vehicleId: 'FAR')!.id, 'far');
    expect(approach.nextOf([_bus('gone', 25.045)]), isNull);
  });

  test('a bus at the stop has one stop to go, or none', () {
    expect(approach.nextOf([_bus('a', 25.0395)])!.stopsLeft, 1);
    expect(approach.nextOf([_bus('a', 25.04)])!.stopsLeft, 0);
  });

  test('the camera shows every place inside the padding', () {
    const size = Size(400, 500);
    const padding = EdgeInsets.fromLTRB(40, 130, 50, 90);
    const places = [LatLng(24.10, 120.66), LatLng(24.13, 120.69)];
    final camera = StreetCamera.fit(places, size: size, padding: padding);
    final free = padding.deflateRect(Offset.zero & size).inflate(.5);
    for (final place in places) {
      expect(free.contains(camera.project(place)), isTrue);
    }
    // North is up, and one of the two sides is used entirely.
    final (south, north) = (
      camera.project(places.first),
      camera.project(places.last),
    );
    expect(north.dy, lessThan(south.dy));
    // As large as the lower one of both sides lets it be.
    expect(
      math.max((north.dx - south.dx) / 310, (south.dy - north.dy) / 280),
      closeTo(1, .01),
    );

    final alone = StreetCamera.fit([places.first], size: size);
    expect(alone.zoom, 16.2);
    expect(alone.project(places.first).dx, closeTo(200, .01));
  });

  testWidgets('the map gets what the list does not need', (tester) async {
    Future<(double, double)> heights(double list) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            child: FillAbove(
              height: 600,
              minTop: 250,
              top: const SizedBox.expand(key: ValueKey('map')),
              bottom: SizedBox(key: const ValueKey('list'), height: list),
            ),
          ),
        ),
      );
      return (
        tester.getSize(find.byKey(const ValueKey('map'))).height,
        tester.getTopLeft(find.byKey(const ValueKey('list'))).dy,
      );
    }

    expect(await heights(150), (450, 450));
    expect(await heights(900), (250, 250));
  });

  test('a turn of the phone moves the footage, and is forgotten again', () {
    final tilt = PhoneTilt();
    addTearDown(tilt.dispose);
    var time = DateTime(2026);
    void turn(double speed, int milliseconds) {
      for (var passed = 0; passed < milliseconds; passed += 20) {
        time = time.add(const Duration(milliseconds: 20));
        tilt.follow(0, speed, time);
      }
    }

    turn(.6, 300);
    expect(tilt.value.dx, inExclusiveRange(.5, 1));
    expect(tilt.value.dy, 0);
    turn(6, 2000);
    expect(tilt.value.dx, inInclusiveRange(.9, 1));
    turn(0, 20000);
    expect(tilt.value.dx, closeTo(0, .02));
  });
}
