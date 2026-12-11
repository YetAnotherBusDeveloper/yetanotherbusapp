import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  test(
    'finds actual Taipei Main Station transfers via the API and downloaded DB',
    () async {
      final directory = await Directory.systemTemp.createTemp('live-transfer');
      final client = http.Client();
      addTearDown(() async {
        client.close();
        await directory.delete(recursive: true);
      });
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.setDatabasesPath(directory.path);
      final repository = BusRepository(client: client);
      final route = await repository.getRouteTopology(
        repository.routeKeyForRouteId('TPE102620'),
        provider: BusProvider.tpe,
        routeIdHint: 'TPE102620',
      );
      final stop = route.stopsByPath[0]!.singleWhere(
        (stop) => stop.stopName == '臺北車站(鄭州)',
      );
      Future<List<NearbyStopResult>> nearby() => repository.fetchNearbyStops(
        provider: BusProvider.tpe,
        latitude: stop.lat,
        longitude: stop.lon,
        radiusMeters: 250,
        limit: 80,
      );

      void expectTransfers(List<NearbyStopResult> results) {
        expect(results, isNotEmpty);
        expect(results.every((item) => item.distanceMeters <= 250), isTrue);
        expect(results.any((item) => item.distanceMeters > 0), isTrue);
        final transfer = results.firstWhere(
          (item) =>
              item.route.routeId == 'TPE102780' &&
              item.stop.pathId == 0 &&
              item.stop.stopName == stop.stopName,
        );
        expect(transfer.route.description, '市政府');
        expect(transfer.distanceMeters, closeTo(0, 1));
      }

      final api = await nearby();
      expect(api.length, lessThanOrEqualTo(50));
      expectTransfers(api);

      await repository.downloadDatabase(BusProvider.tpe);
      final local = await nearby();
      expect(local.length, greaterThan(50));
      expectTransfers(local);
    },
    skip: Platform.environment['YABUS_TEST_LIVE_TRANSFERS'] != '1'
        ? 'Set YABUS_TEST_LIVE_TRANSFERS=1 to use the real Taipei API and DB.'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
