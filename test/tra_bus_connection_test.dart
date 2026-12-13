import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/tra_bus_connection.dart';
import 'package:taiwanbus_flutter/core/tra_station_provider.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';

const dest = RailStation(
  stationId: '3300',
  name: '臺中',
  nameEn: 'Taichung',
  stationClass: '',
  lat: 24.136,
  lon: 120.685,
);
TraOdTrain train({String depart = '07:20', String arrive = '08:05'}) =>
    TraOdTrain(
      trainNo: '123',
      trainType: '',
      direction: 1,
      startStation: '臺北',
      endStation: '高雄',
      originDeparture: depart,
      destArrival: arrive,
    );
TraLiveBoardEntry board({
  String station = '3300',
  String trainNo = '123',
  int dir = 1,
  String time = '08:05:00',
  String end = '高雄',
  int delay = 3,
}) => TraLiveBoardEntry(
  trainNo: trainNo,
  trainType: '',
  stationId: station,
  stationName: '',
  endStation: end,
  direction: dir,
  scheduledArrival: time,
  scheduledDeparture: '',
  delayMinutes: delay,
);

NearbyStopResult nearby(
  int stopId, {
  int path = 1,
  int routePath = 1,
  double meters = 120,
}) => NearbyStopResult(
  route: RouteSummary.fromMap({
    'provider': 'txg',
    'route_key': 101,
    'route_id': 'TXG101',
    'route_name': '101',
    'sequence': routePath,
  }),
  stop: StopInfo(
    routeKey: 101,
    pathId: path,
    stopId: stopId,
    stopName: '站',
    sequence: 2,
    lon: 120.685,
    lat: 24.136,
  ),
  distanceMeters: meters,
);

void main() {
  final now = DateTime.utc(2026, 12, 13);
  final service = DateTime(2026, 12, 13);
  final scheduled = now.add(const Duration(minutes: 5));
  TraArrival? arrival(List<TraLiveBoardEntry> entries) =>
      traArrivalForConnection(
        train: train(),
        destination: dest,
        scheduled: scheduled,
        board: entries,
        now: now,
      );
  test(
    'TRA provider keeps leading zeros and falls back only for new stations',
    () {
      RailStation station(String id) => RailStation.fromJson({
        'station_id': id,
        'name': '百福',
        'lat': 25.07795,
        'lon': 121.69379,
      });
      expect(traStationBusProvider(station('0940')), BusProvider.kee);
      expect(traStationBusProvider(station('new')), BusProvider.nwt);
    },
  );

  test('Taiwan clock, overnight service including 24-hour notation', () {
    expect(traScheduledArrival(train(), service), scheduled);
    for (final stamp in ['00:05:00', '24:05']) {
      expect(
        traScheduledArrival(train(depart: '23:10', arrive: stamp), service),
        DateTime.utc(2026, 12, 13, 16, 5),
      );
    }
    expect(traScheduledArrival(train(arrive: 'bad'), service), isNull);
    expect(canCheckTraConnection(null, now), isFalse);
    expect(
      canCheckTraConnection(scheduled.add(const Duration(days: 1)), now),
      isFalse,
    );
    expect(
      canCheckTraConnection(scheduled.subtract(const Duration(days: 1)), now),
      isFalse,
    );
  });

  test('Taiwan clocks stay fixed across overseas DST changes', () {
    for (final day in [DateTime.utc(2026, 3, 29), DateTime.utc(2026, 10, 25)]) {
      final service = train(arrive: '09:05');
      final scheduled = traScheduledArrival(service, day)!;
      final clock = day.add(const Duration(hours: 1));
      expect(scheduled, clock.add(const Duration(minutes: 5)));
      expect(canCheckTraConnection(scheduled, clock), isTrue);
      final actual = traArrivalForConnection(
        train: service,
        destination: dest,
        scheduled: scheduled,
        board: [board(time: '09:05:00')],
        now: clock,
      );
      expect(actual?.at, clock.add(const Duration(minutes: 8)));
    }
  });

  test('only a matching arrival board can contribute a delay', () {
    expect(arrival([board()]), (
      at: now.add(const Duration(minutes: 8)),
      delayMinutes: 3,
    ));
    for (final entries in [
      <TraLiveBoardEntry>[],
      [board(trainNo: '999')],
      [board(delay: 0)],
    ]) {
      expect(arrival(entries), (at: scheduled, delayMinutes: null));
    }
    for (final entries in [
      [board(station: '1000')],
      [board(dir: 0)],
      [board(end: '臺南')],
      [board(time: '08:15:00')],
      [board(time: '')],
      [board(time: '08:05:80')],
      [board(delay: -1)],
      [board(delay: 999)],
      [board(), board()],
    ]) {
      expect(arrival(entries), isNull);
    }
  });

  test(
    'one bounded batch, no duplicates, foreign provider or incorrect direction',
    () {
      final stops = traConnectionStops([
        nearby(1),
        nearby(1),
        nearby(2, path: 0),
        nearby(3, meters: 501),
        nearby(4, meters: double.nan),
        for (var n = 5; n < 45; n++) nearby(n),
      ], BusProvider.txg);
      expect(stops.length, 25);
      expect(stops[1].stop.stopId, 5);
      expect(traConnectionStops([nearby(1)], BusProvider.tpe), isEmpty);
    },
  );

  LiveStopPayload live(
    int sec, {
    int age = 0,
    String? msg,
    List<StopEta> etas = const [],
    List<BusVehicle> buses = const [],
    String? stamp,
  }) => LiveStopPayload(
    sec: sec,
    msg: msg,
    t: stamp ?? now.subtract(Duration(seconds: age)).toIso8601String(),
    buses: buses,
    etas: etas,
  );

  List<TraBusConnection> compare(
    Map<String, LiveStopPayload> data, {
    int delay = 0,
  }) => traBusConnections(
    trainArrival: arrival([board(delay: delay)])!.at,
    stops: [nearby(1), nearby(2), nearby(3)],
    live: {'TXG101': data},
    now: now,
  );
  test(
    'delay can turn a comfortable handoff into a miss; no rounding up a countdown',
    () {
      final data = {
        '1:1': live(740, age: 20),
        '1:2': live(719),
        '1:3': live(599),
      };
      final result = compare(data);
      expect(result.map((c) => c.rank), [0, 1, 2]);
      expect(result.first.walkMinutes, 5);
      expect(result.first.margin.inSeconds, 120);
      expect(compare(data, delay: 3).every((c) => c.rank == 2), isTrue);
    },
  );
  test('TRA arrival seconds count at the two-minute transfer boundary', () {
    final clock = DateTime.utc(2026, 12, 13, 4);
    final trip = train(depart: '11:30:00', arrive: '12:10:50');
    final arrival = traScheduledArrival(trip, service)!;
    final buses = traBusConnections(
      trainArrival: arrival,
      stops: [nearby(1, meters: 60), nearby(2, meters: 60)],
      live: {
        'TXG101': {
          '1:1': live(960, stamp: clock.toIso8601String()),
          '1:2': live(1010, stamp: clock.toIso8601String()),
        },
      },
      now: clock,
    );
    expect(arrival, DateTime.utc(2026, 12, 13, 4, 10, 50));
    expect(buses.map((bus) => bus.margin.inSeconds), [120, 70]);
    expect(buses.map((bus) => bus.rank), [0, 1]);
    expect(
      traScheduledArrival(train(depart: '23:45', arrive: '24:07:35'), service),
      DateTime.utc(2026, 12, 13, 16, 7, 35),
    );
  });

  test('an out-of-range observation skips only the affected bus', () {
    final buses = compare({
      '1:1': live(710, stamp: '8640000000000001'),
      '1:2': live(720),
    });
    expect(buses.single.item.stop.stopId, 2);
  });

  test('a later identified service can be boarded instead', () {
    final result = compare({
      '1:1': live(
        80,
        etas: const [
          StopEta(sec: 610, vehicleId: 'CAA-0001', estimated: true),
          StopEta(
            sec: 620,
            vehicleId: 'CAA-0002',
            source: backfillBusesDataSource,
          ),
          StopEta(sec: 720, vehicleId: 'CAA-0003'),
        ],
      ),
    });
    expect(result.single.followingBus, isTrue);
    expect(result.single.margin.inMinutes, 2);
  });
  test('rank before picking one bus per stop, then prefer the earliest', () {
    final result = compare({
      '1:1': live(
        660,
        etas: const [
          StopEta(sec: 660, vehicleId: 'A'),
          StopEta(sec: 820, vehicleId: 'B'),
          StopEta(sec: 720, vehicleId: 'C'),
        ],
      ),
      '1:2': live(
        540,
        etas: const [
          StopEta(sec: 540, vehicleId: 'D'),
          StopEta(sec: 719, vehicleId: 'E'),
        ],
      ),
    });
    expect(result.map((c) => c.margin.inSeconds), [120, 119]);
    expect(result.map((c) => c.rank), [0, 1]);
    expect(result.every((c) => c.followingBus), isTrue);
  });
  test('an arriving vehicle cannot double as a later service', () {
    const atStop = BusVehicle(
      id: 'caa-0001',
      type: '',
      note: '',
      full: false,
      carOnStop: true,
    );
    const arriving = StopEta(vehicleId: ' CAA-0001 ', isArriving: true);
    const repeated = StopEta(sec: 720, vehicleId: 'CAA-0001');
    const next = StopEta(sec: 840, vehicleId: 'CAA-0002');
    for (final byBus in [true, false]) {
      LiveStopPayload sample({required bool withNext}) => live(
        0,
        buses: [if (byBus) atStop],
        etas: [repeated, if (!byBus) arriving, if (withNext) next],
      );
      expect(compare({'1:1': sample(withNext: false)}), isEmpty);
      final result = compare({'1:1': sample(withNext: true)}).single;
      expect(result.followingBus, isTrue);
      expect(result.arrival.difference(now).inSeconds, 840);
    }
  });
  test('no advice for wrong platform, stale, missing or synthetic service', () {
    for (final data in [
      {'0:1': live(750), '1:4': live(750)},
      {'1:1': live(750, age: 91)},
      {'1:1': live(750, msg: '今日未營運')},
      {'1:1': live(750, stamp: '')},
      {
        '1:1': live(750, etas: const [StopEta(sec: 750, estimated: true)]),
      },
      {
        '1:1': live(750, etas: const [StopEta(sec: 750, isArriving: true)]),
      },
    ]) {
      expect(compare(data), isEmpty);
    }
  });
}
