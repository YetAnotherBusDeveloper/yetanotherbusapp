import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/catchability_estimator.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';
import 'package:taiwanbus_flutter/widgets/nearby_catchability_label.dart';

const station = StopInfo(
  routeKey: 307,
  pathId: 0,
  stopId: 10,
  stopName: 'City Hall',
  sequence: 1,
  lon: 121.5,
  lat: 25,
);

// Exercise both real parsers: the old receipt-time fallback is invisible
// when constructing an untimed StopInfo directly.
Future<LiveStopPayload> parseRoute(
  Map<String, Object?> observation, {
  bool batch = false,
}) async {
  final client = MockClient((request) async {
    final route = {
      'routeid': 'TXG307',
      'paths': [
        {
          'pathid': 0,
          'stops': [
            {'stopid': '10', ...observation},
          ],
        },
      ],
    };
    final body = batch
        ? {
            'routes': {'TXG307': route},
          }
        : route;
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final repository = BusRepository(client: client);
  final result = batch
      ? (await repository.getBatchLiveStopMaps(['TXG307']))['TXG307']!
      : await repository.getLiveStopMap('TXG307');
  return result.values.single;
}

void main() {
  test('an equal observation time does not erase an existing ETA', () async {
    final at = DateTime.now().toUtc().toIso8601String();
    final stop = station.copyWith(sec: 180, t: at);
    final route = await parseRoute({'updated_at': at});
    expect(route.replaceRealtimeFor(stop).sec, 180);
  });

  test('a bad server timestamp cannot seed a receipt-time countdown', () async {
    final route = await parseRoute({
      'eta': 20,
      'updated_at': '99999999999999999',
      'eta_reference_at': 'not a date',
    });
    final shown = route.replaceRealtimeFor(station);
    expect(stopRealtimeUpdatedAt(shown), isNull);
    expect(estimateStopCatchability(shown, distanceMeters: 10), isNull);
  });

  test('an untimed station response cannot outrank a dated route', () async {
    final repository = BusRepository(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'stop_name': 'City Hall',
            'routes': [
              {'routeid': 'TXG307', 'pathid': 0, 'stopid': '10', 'eta': 180},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final stops = await repository.getStopPassby(
      '10',
      provider: BusProvider.txg,
    );
    final embedded = stops.single.matchedStop;
    expect(stopRealtimeUpdatedAt(embedded), isNull);
    final route = await parseRoute({
      'eta': 70,
      'updated_at': DateTime.now()
          .toUtc()
          .subtract(const Duration(seconds: 5))
          .toIso8601String(),
    });
    expect(route.replaceRealtimeFor(embedded).sec, 70);
  });

  test('a newer station ETA beats an older empty route cache entry', () async {
    final now = DateTime.now().toUtc();
    final stop = station.copyWith(sec: 180, t: now.toIso8601String());
    final route = await parseRoute({
      'updated_at': now.subtract(const Duration(seconds: 5)).toIso8601String(),
    }, batch: true);

    final shown = route.replaceRealtimeFor(stop);
    expect(shown.sec, 180);
    expect(shown.t, stop.t);
    expect(
      estimateStopCatchability(shown, distanceMeters: 20, now: now)?.status,
      CatchabilityStatus.likely,
    );
  });

  test(
    'a newer route observation may explicitly clear a station ETA',
    () async {
      final now = DateTime.now().toUtc();
      final stop = station.copyWith(
        sec: 180,
        t: now.subtract(const Duration(seconds: 5)).toIso8601String(),
      );
      final route = await parseRoute({'updated_at': now.toIso8601String()});
      final shown = route.replaceRealtimeFor(stop);
      expect(shown.sec, isNull);
      expect(shown.t, route.t);
      expect(
        estimateStopCatchability(shown, distanceMeters: 20, now: now),
        isNull,
      );
    },
  );

  test(
    'an untimed route does not replace a timed station observation',
    () async {
      final stop = station.copyWith(
        sec: 180,
        t: DateTime.now().toUtc().toIso8601String(),
      );
      final route = await parseRoute({'eta': 5, 'updated_at': 'bad timestamp'});
      expect(route.replaceRealtimeFor(stop).sec, 180);
    },
  );

  for (final batch in [false, true]) {
    test(
      'receipt provenance survives ETA normalization (batch: $batch)',
      () async {
        final source = DateTime.now().toUtc().subtract(
          const Duration(seconds: 45),
        );
        for (final reference in ['bad', null, '8640000000000001']) {
          final route = await parseRoute({
            'eta': 50,
            'updated_at': source.toIso8601String(),
            if (reference != null) 'eta_reference_at': reference,
          }, batch: batch);
          final shown = route.replaceRealtimeFor(station);
          final received = DateTime.parse(shown.etaReferenceAt!);
          expect(route.etaReferenceIsReceipt, isTrue);
          expect(shown.etaReferenceIsReceipt, isTrue);
          expect(
            stopRealtimeObservedAt(
              shown,
              now: received,
              requireSource: true,
            )?.toUtc(),
            source,
          );
          expect(effectiveStopEtaSeconds(shown, now: received), 50);
        }
        final dated = await parseRoute({
          'eta': 50,
          'updated_at': source.toIso8601String(),
          'eta_reference_at': source.toIso8601String(),
        }, batch: batch);
        expect(dated.etaReferenceIsReceipt, isFalse);
        expect(
          effectiveStopEtaSeconds(
            dated.replaceRealtimeFor(station),
            now: source.add(const Duration(seconds: 45)),
          ),
          5,
        );
      },
    );
  }

  test('a real server ETA reference is usable without a source time', () async {
    final now = DateTime.now().toUtc();
    final route = await parseRoute({
      'eta': 50,
      'eta_reference_at': now.toIso8601String(),
    });
    final shown = route.replaceRealtimeFor(station);
    expect(
      effectiveStopEtaSeconds(shown, now: now.add(const Duration(seconds: 30))),
      20,
    );
    expect(
      estimateStopCatchability(shown, distanceMeters: 20, now: now),
      isNotNull,
    );
  });

  test(
    'a legacy adjusted ETA is not aged twice but expires by source time',
    () async {
      final source = DateTime.now().toUtc().subtract(
        const Duration(seconds: 45),
      );
      final route = await parseRoute({
        'eta': 50,
        'updated_at': source.toIso8601String(),
      });
      final shown = route.replaceRealtimeFor(station);
      final receipt = DateTime.parse(shown.etaReferenceAt!);
      expect(shown.etaReferenceIsReceipt, isTrue);
      expect(effectiveStopEtaSeconds(shown, now: receipt), 50);
      expect(
        estimateStopCatchability(
          shown,
          distanceMeters: 20,
          now: source.add(const Duration(seconds: 91)),
        ),
        isNull,
      );
    },
  );

  testWidgets('a parsed untimed ETA never ticks to Arriving or gives advice', (
    tester,
  ) async {
    final route = await parseRoute({'eta': 20}, batch: true);
    final stop = route.replaceRealtimeFor(station);
    final clock = tester.binding.clock;
    final start = clock.now();
    final received = DateTime.now();
    DateTime now() => received.add(clock.now().difference(start));
    Widget row() => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Column(
          children: [
            EtaBadge(
              stop: stop,
              alwaysShowSeconds: true,
              countDown: true,
              now: now,
            ),
            NearbyCatchabilityLabel(
              stop: stop,
              distanceMeters: 10,
              locationAccuracyMeters: null,
              now: now,
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(row());
    expect(find.text('20s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    // A parent rebuild must not turn an untimed snapshot into a countdown.
    await tester.pumpWidget(row());
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Arriving'), findsNothing);
    expect(find.text('20s'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(NearbyCatchabilityLabel),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );
    expect(stopRealtimeUpdatedAt(stop, now: now()), isNull);
  });
}
