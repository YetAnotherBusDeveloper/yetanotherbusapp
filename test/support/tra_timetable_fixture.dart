import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/tra_screen.dart';

import 'ad_test_controller.dart';

TraOdTrain train(
  String number, {
  String departure = '26:00',
  String arrival = '26:55',
}) => TraOdTrain.fromJson({
  'train_no': number,
  'train_type': 'Local',
  'origin_departure': departure,
  'dest_arrival': arrival,
});

class RailFixture extends TransitRepository {
  final queries = <(String, String, String)>[];
  final timetables = <Completer<List<TraOdTrain>>>[];
  final boards = <Completer<List<TraLiveBoardEntry>>>[];

  Completer<List<RailStation>>? _nextStations;
  Completer<List<RailStation>> holdStations() =>
      _nextStations = Completer<List<RailStation>>();

  @override
  Future<List<RailStation>> getTraStations() async {
    final held = _nextStations;
    _nextStations = null;
    if (held != null) return held.future;
    return [
      RailStation.fromJson({'station_id': 'A', 'name': 'North'}),
      RailStation.fromJson({'station_id': 'B', 'name': 'South'}),
    ];
  }

  @override
  Future<List<RailAlert>> getTraAlerts() async => [];

  @override
  Future<List<RailStationOfLine>> getTraStationOfLine() async => [];

  @override
  Future<List<TraTrainPosition>> getTraTrainPositions(String stationId) async =>
      [];

  @override
  Future<List<TraLiveBoardEntry>> getTraLiveBoard(String stationId) {
    final request = Completer<List<TraLiveBoardEntry>>();
    boards.add(request);
    return request.future;
  }

  @override
  Future<List<TraOdTrain>> getTraOdTimetable({
    required String origin,
    required String dest,
    String date = '',
  }) {
    queries.add((origin, dest, date));
    final request = Completer<List<TraOdTrain>>();
    timetables.add(request);
    return request.future;
  }
}

Future<RailFixture> openRail(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  Size size = const Size(800, 1200),
  bool active = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final controller = await createAdTestController();
  await controller.initializeForFirstFrame();
  await controller.storage.saveRailOdSelection('tra', origin: 'A', dest: 'B');
  final repo = RailFixture();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    AppControllerScope(
      controller: controller,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TraScreen(
          isActive: active,
          showAdBanner: false,
          repository: repo,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 480));
  await tester.pump();
  return repo;
}
