import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';

const _stop = StopInfo(
  routeKey: 1,
  pathId: 0,
  stopId: 1,
  stopName: 'Test',
  sequence: 1,
  lon: 0,
  lat: 0,
);

DateTime Function() _clock(WidgetTester tester) {
  final clock = tester.binding.clock;
  final epoch = clock.now();
  return () => DateTime(2026, 2, 3, 12).add(clock.now().difference(epoch));
}

Widget _page(
  StopInfo stop,
  DateTime Function() now, {
  bool loading = false,
  bool nearby = false,
  bool english = false,
  Brightness brightness = Brightness.light,
  double scale = 1,
}) => MaterialApp(
  locale: english ? const Locale('en') : const Locale('zh', 'TW'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(brightness: brightness),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        disableAnimations: true,
        textScaler: TextScaler.linear(scale),
      ),
      child: Center(
        child: EtaBadge(
          stop: stop,
          now: now,
          size: nearby ? 44 : 58,
          alwaysShowSeconds: false,
          isLoading: loading,
          countDown: nearby,
        ),
      ),
    ),
  ),
);

void main() {
  for (final nearby in [false, true]) {
    final place = nearby ? 'nearby' : 'route';
    for (final olderReference in [true, false]) {
      final first = olderReference ? 'reference' : 'source';
      testWidgets(
        '$place expires at the earlier $first time without a parent rebuild',
        (tester) async {
          final now = _clock(tester);
          final old = now()
              .subtract(maxRealtimeStopAge - const Duration(seconds: 1))
              .toIso8601String();
          final fresh = now().toIso8601String();
          // An arrival no longer ticks, even on the Nearby screen.
          final stop = _stop.copyWith(
            sec: 0,
            t: olderReference ? fresh : old,
            etaReferenceAt: olderReference ? old : fresh,
          );
          await tester.pumpWidget(_page(stop, now, nearby: nearby));
          await tester.pump(const Duration(seconds: 1));
          expect(isStopRealtimeStale(stop, now: now()), isFalse);
          expect(find.text('進站中'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 1));
          expect(isStopRealtimeStale(stop, now: now()), isTrue);
          expect(find.text('資料已過期'), findsOneWidget);
        },
      );
    }

    testWidgets(
      '$place keeps an expired replay stale until fresh timetable data arrives',
      (tester) async {
        final now = _clock(tester);
        String stamp(int age) =>
            (now().millisecondsSinceEpoch ~/ 1000 - age).toString();
        final old = _stop.copyWith(
          t: stamp(0),
          etaReferenceAt: stamp(89),
          msg: '18:20',
        );
        await tester.pumpWidget(_page(old, now, loading: true, nearby: nearby));
        expect(find.text('載入中'), findsOneWidget);
        await tester.pumpWidget(_page(old, now, nearby: nearby));
        expect(find.text('18:20'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1001));
        expect(find.text('資料已過期'), findsOneWidget);
        await tester.pumpWidget(
          _page(old.copyWith(t: stamp(0)), now, nearby: nearby),
        );
        expect(find.text('資料已過期'), findsOneWidget);

        // A fresh response can be a timetable message without a numeric ETA.
        final next = _stop.copyWith(
          t: stamp(32),
          etaReferenceAt: stamp(5),
          msg: '18:45',
        );
        await tester.pumpWidget(_page(next, now, nearby: nearby));
        await tester.pump();
        expect(find.text('18:45'), findsOneWidget);
        expect(find.text('資料已過期'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 95));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'nearby switches from seconds to arrival and still expires on time',
    (tester) async {
      final now = _clock(tester);
      final stop = _stop.copyWith(
        sec: 89,
        t: now().toIso8601String(),
        etaReferenceAt: now()
            .subtract(const Duration(seconds: 88))
            .toIso8601String(),
      );
      await tester.pumpWidget(_page(stop, now, nearby: true));
      expect(find.text('1秒'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('進站中'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1001));
      expect(find.text('資料已過期'), findsOneWidget);
      await tester.pumpWidget(
        _page(
          stop.copyWith(
            t: now().toIso8601String(),
            etaReferenceAt: now().toIso8601String(),
            sec: 8,
          ),
          now,
          nearby: true,
        ),
      );
      expect(find.text('8秒'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a replacement cancels the previous deadline and uses its own single clock',
    (tester) async {
      final clock = _clock(tester);
      var reads = 0;
      DateTime now() {
        reads++;
        return clock();
      }

      final old = now().subtract(const Duration(seconds: 89)).toIso8601String();
      await tester.pumpWidget(
        _page(_stop.copyWith(t: old, etaReferenceAt: 'broken', sec: 0), now),
      );
      final next = _stop.copyWith(
        etaReferenceAt: now().toIso8601String(),
        sec: 120,
      );
      await tester.pumpWidget(_page(next, now));
      await tester.pump();
      final before = reads;
      await tester.pump(const Duration(seconds: 2));
      expect(reads, before, reason: 'no orphan timer and no per-row polling');
      expect(find.text('2分'), findsOneWidget);
      await tester.pump(const Duration(seconds: 89));
      expect(find.text('資料已過期'), findsOneWidget);
    },
  );

  testWidgets('explicit stale and untimed states override fresh clocks', (
    tester,
  ) async {
    final now = _clock(tester);
    final timed = _stop.copyWith(t: now().toIso8601String(), sec: 0);
    await tester.pumpWidget(
      _page(timed.copyWith(etaSnapshot: timed.etaSnapshot.asStale()), now),
    );
    expect(find.text('資料已過期'), findsOneWidget);
    final unknown = timed.copyWith(
      etaSnapshot: const EtaSnapshot(state: EtaSnapshotState.untimed),
    );
    await tester.pumpWidget(_page(unknown, now));
    expect(find.text('時間不明'), findsOneWidget);
    expect(find.text('進站中'), findsNothing);
    await tester.pumpWidget(_page(unknown.copyWith(sec: 25), now));
    await tester.pump(const Duration(seconds: 95));
    expect(find.text('時間不明'), findsOneWidget);
    expect(find.text('25秒'), findsOneWidget);
  });

  for (final english in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '58dp large stale badge retains source, time and semantics ($brightness, en=$english)',
        (tester) async {
          final now = _clock(tester);
          final stop = _stop.copyWith(
            t: now().toIso8601String(),
            etaReferenceAt: now()
                .subtract(const Duration(seconds: 91))
                .toIso8601String(),
            sec: 30,
            etaSnapshot: const EtaSnapshot(
              report: StopEta(source: 'taipei_opendata'),
            ),
          );
          await tester.pumpWidget(
            _page(
              stop,
              now,
              english: english,
              brightness: brightness,
              scale: 2,
            ),
          );
          final badge = find.byType(EtaBadge);
          expect(tester.getSize(badge), const Size.square(58));
          final label = english ? 'Outdated' : '資料已過期';
          expect(find.text(label), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp(label)), findsWidgets);
          expect(find.text(english ? 'Taipei' : '北市公運處'), findsOneWidget);
          await tester.longPress(badge);
          await tester.pumpAndSettle();
          expect(
            find.textContaining(
              english ? 'Taipei Public Transportation Office' : '臺北市公共運輸處',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('2026-02-03 12:00:00'), findsOneWidget);
          await tester.pump(const Duration(seconds: 5));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
