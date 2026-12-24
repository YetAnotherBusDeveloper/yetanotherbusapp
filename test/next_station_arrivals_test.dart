import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/widgets/nearby_station_picker.dart';

import 'support/memory_bus_repository.dart';

void main() {
  String clock(Duration fromNow) {
    final time = DateTime.now().toUtc().add(const Duration(hours: 8) + fromNow);
    return '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
  }

  List<String> order(List<(String, int?, String?)> buses) => [
    for (final arrival in nextStationArrivals(
      StationPassbyData(
        provider: BusProvider.tpe,
        stationId: 'station',
        stationName: '站',
        lat: 25,
        lon: 121,
        sides: [
          StationSideData(
            sideId: 'A',
            label: 'A',
            stopUid: '1',
            rawStopId: '1',
            lat: 25,
            lon: 121,
            routes: [
              for (final (index, (name, sec, msg)) in buses.indexed)
                StationRouteArrival(
                  sideLabel: 'A',
                  result: StopRouteSearchResult(
                    route: testRoute(index, name, ''),
                    matchedStop: testStop(index, '站', sec: sec, msg: msg),
                  ),
                ),
            ],
          ),
        ],
      ),
    ))
      arrival.result.route.routeName,
  ];

  test('buses known only by their schedule count too, soonest first', () {
    expect(
      order([
        ('晚', null, clock(const Duration(hours: 3))),
        ('慢', 5400, null),
        ('早', null, clock(const Duration(minutes: 20))),
        ('快', 120, null),
        // Tomorrow morning is after today, whatever the clock says.
        ('明天', null, clock(const Duration(hours: 20))),
        ('末班已過', null, '末班已過'),
        ('沒有', null, null),
      ]),
      ['快', '早', '慢', '晚', '明天'],
    );
  });
}
