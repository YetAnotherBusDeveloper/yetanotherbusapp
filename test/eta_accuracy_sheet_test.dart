import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/eta_accuracy_sheet.dart';

EtaAccuracyBand _band(
  int min,
  int max, {
  int arrivals = 100,
  int p10 = -30,
  int p50 = 0,
  int p90 = 30,
}) => EtaAccuracyBand(
  minSeconds: min,
  maxSeconds: max,
  arrivals: arrivals,
  p10: p10,
  p50: p50,
  p90: p90,
);

final _path = PathEtaAccuracy(
  pathId: 1,
  arrivals: 412,
  bands: [
    _band(60, 180, p10: -62, p50: -29, p90: 18),
    _band(180, 300, p10: -66, p50: 0, p90: 62),
    _band(300, 600, p10: -139, p50: -22, p90: 82),
    _band(600, 1200, arrivals: 11, p10: -220, p50: -3, p90: 55),
  ],
);

Widget _app(Widget child, {Locale locale = const Locale('zh', 'TW')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

Widget _sheet({int? shownSeconds, PathEtaAccuracy? path}) => EtaAccuracySheet(
  title: const Text('玉門路(專用道)'),
  subtitle: '300・往 靜宜大學・預估準不準',
  path: path ?? _path,
  windowDays: 30,
  shownSeconds: shownSeconds,
);

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

bool _highlighted(WidgetTester tester, int minSeconds) =>
    tester
        .widget<Container>(
          find.byKey(ValueKey('eta-accuracy-band-$minSeconds')),
        )
        .decoration !=
    null;

void main() {
  testWidgets('leads with the band the stop is showing now', (tester) async {
    await tester.pumpWidget(_app(_sheet(shownSeconds: 400)));

    expect(find.text('玉門路(專用道)'), findsOneWidget);
    expect(find.text('300・往 靜宜大學・預估準不準'), findsOneWidget);
    expect(
      _text(tester, 'eta-accuracy-headline-band'),
      'App 顯示 5–10 分時（現在 6 分）',
    );
    expect(_text(tester, 'eta-accuracy-headline'), '實際早 2 分～晚 1 分到');
    expect(_highlighted(tester, 300), isTrue);
    expect(find.textContaining('同方向 100 次'), findsOneWidget);
    expect(find.textContaining('約 6 分鐘後'), findsOneWidget);
    expect(find.textContaining('4 分鐘內到站'), findsOneWidget);
    expect(_highlighted(tester, 180), isFalse);
  });

  testWidgets('lists every band and says which lack data', (tester) async {
    await tester.pumpWidget(_app(_sheet(shownSeconds: 400)));

    for (final label in ['1–3 分', '3–5 分', '5–10 分', '10–20 分']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('早 1 分～準時'), findsOneWidget);
    expect(find.text('早 1 分～晚 1 分'), findsOneWidget);
    expect(find.text('早 2 分～晚 1 分'), findsOneWidget);
    expect(find.text('紀錄不足'), findsOneWidget);
    // The band without enough data never states a range of its own.
    expect(find.textContaining('早 4 分～'), findsNothing);
    expect(find.text('依過去 30 天、412 次到站紀錄統計。實際仍以現場為準。'), findsOneWidget);
  });

  testWidgets('without a countdown leads with the first planning band', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_sheet()));

    expect(_text(tester, 'eta-accuracy-headline-band'), 'App 顯示 3–5 分時');
    expect(_text(tester, 'eta-accuracy-headline'), '實際早 1 分～晚 1 分到');
    for (final band in _path.bands) {
      expect(_highlighted(tester, band.minSeconds), isFalse);
    }
  });

  testWidgets('a countdown in a band without data is not called "now"', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_sheet(shownSeconds: 700)));

    expect(_text(tester, 'eta-accuracy-headline-band'), 'App 顯示 3–5 分時');
    expect(_highlighted(tester, 600), isFalse);
    expect(find.byKey(const ValueKey('eta-planning-median')), findsNothing);
    expect(_highlighted(tester, 180), isFalse);
  });

  testWidgets('a countdown under a minute is not called "now 0 min"', (
    tester,
  ) async {
    final path = PathEtaAccuracy(
      pathId: 0,
      arrivals: 200,
      bands: [
        _band(0, 60, p10: -20, p50: 0, p90: 20),
        _band(180, 300, p10: -10, p50: 5, p90: 20),
      ],
    );
    await tester.pumpWidget(_app(_sheet(shownSeconds: 40, path: path)));

    expect(_text(tester, 'eta-accuracy-headline-band'), 'App 顯示 0–1 分時');
    expect(_text(tester, 'eta-accuracy-headline'), '實際準時到');
    expect(_highlighted(tester, 0), isFalse);
  });

  testWidgets('does not advise waiting extra time for a usually late bus', (
    tester,
  ) async {
    final path = PathEtaAccuracy(
      pathId: 0,
      arrivals: 31,
      bands: [_band(180, 300, arrivals: 31, p10: 30, p50: 120, p90: 180)],
    );
    await tester.pumpWidget(_app(_sheet(shownSeconds: 250, path: path)));
    expect(find.textContaining('約 6 分鐘後'), findsOneWidget);
    expect(find.textContaining('4 分鐘內到站'), findsOneWidget);
    expect(find.textContaining('6 分鐘內到站'), findsNothing);
  });

  testWidgets('the strips share an axis wide enough for every reliable band', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_sheet()));
    expect(_text(tester, 'eta-accuracy-axis-early'), '早 4 分');
    expect(_text(tester, 'eta-accuracy-axis-late'), '晚 4 分');

    final late = PathEtaAccuracy(
      pathId: 0,
      arrivals: 300,
      bands: [
        _band(180, 300, p10: -30, p50: 120, p90: 370),
        // Not enough data: its reach does not stretch the axis.
        _band(300, 600, arrivals: 3, p10: -800, p50: 0, p90: 800),
      ],
    );
    expect(etaAccuracyStripDomainSeconds(late), 480);
    await tester.pumpWidget(_app(_sheet(path: late)));
    expect(_text(tester, 'eta-accuracy-axis-early'), '早 8 分');
    expect(_text(tester, 'eta-accuracy-axis-late'), '晚 8 分');

    final wild = PathEtaAccuracy(
      pathId: 0,
      arrivals: 300,
      bands: [_band(180, 300, p10: -30, p50: 600, p90: 3000)],
    );
    expect(etaAccuracyStripDomainSeconds(wild), 900);
  });

  testWidgets('has no headline when no band has enough data', (tester) async {
    final path = PathEtaAccuracy(
      pathId: 0,
      arrivals: 4,
      bands: [_band(180, 300, arrivals: 4)],
    );
    await tester.pumpWidget(_app(_sheet(shownSeconds: 200, path: path)));

    expect(find.byKey(const ValueKey('eta-accuracy-headline')), findsNothing);
    expect(find.text('紀錄不足'), findsOneWidget);
  });

  testWidgets('fits a narrow English screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _sheet(shownSeconds: 400),
        ),
        locale: const Locale('en'),
      ),
    );

    expect(
      _text(tester, 'eta-accuracy-headline-band'),
      'When the app shows 5–10 min (now 6 min)',
    );
    expect(
      _text(tester, 'eta-accuracy-headline'),
      'Buses arrived 2 min early to 1 min late',
    );
    expect(find.text('Not enough data'), findsOneWidget);
    expect(
      find.text(
        'Based on 412 arrivals over the past 30 days. '
        'Actual arrivals may differ.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('formats offsets to the nearest minute', (tester) async {
    late AppLocalizations l10n;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            l10n = AppLocalizations.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(formatEtaAccuracyOffset(l10n, 0), '準時');
    expect(formatEtaAccuracyOffset(l10n, 29), '準時');
    expect(formatEtaAccuracyOffset(l10n, -29), '準時');
    expect(formatEtaAccuracyOffset(l10n, 30), '晚 1 分');
    expect(formatEtaAccuracyOffset(l10n, -30), '早 1 分');
    expect(formatEtaAccuracyOffset(l10n, -139), '早 2 分');
    expect(
      formatEtaAccuracyRange(l10n, _band(60, 180, p10: -20, p50: 0, p90: 20)),
      '準時',
    );
    expect(formatEtaAccuracyBandLabel(l10n, _band(600, 1200)), '10–20 分');
  });

  testWidgets('the notice says which way and opens on tap', (tester) async {
    var taps = 0;
    Widget card(EtaAccuracyNoticeKind kind, int minutes) => _app(
      EtaAccuracyNoticeCard(
        notice: EtaAccuracyNotice(
          kind: kind,
          minutes: minutes,
          band: _path.bands[2],
        ),
        onTap: () => taps++,
      ),
    );

    await tester.pumpWidget(card(EtaAccuracyNoticeKind.early, 2));
    expect(find.text('這個方向的車有時比預估早 2 分到，建議提早到站'), findsOneWidget);
    await tester.tap(find.byType(EtaAccuracyNoticeCard));
    expect(taps, 1);

    await tester.pumpWidget(card(EtaAccuracyNoticeKind.late, 3));
    expect(find.text('這個方向的車通常比預估晚約 3 分到'), findsOneWidget);
    expect(find.textContaining('提早到站'), findsNothing);
  });
}
