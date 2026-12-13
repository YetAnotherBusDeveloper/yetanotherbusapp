import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/desktop_discord_presence_service_io.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/trip_presence.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';

void main() {
  final zhTw = lookupAppLocalizations(const Locale('zh', 'TW'));
  final settings = AppSettings.defaults().copyWith(
    desktopDiscordShowScreen: false,
    desktopDiscordShowProvider: false,
    desktopDiscordShowRouteName: true,
  );

  for (final isAndroid in [true, false]) {
    group(isAndroid ? 'Android payload' : 'desktop payload', () {
      test(
        'hides the page and its state while preserving the route choice',
        () {
          final youBike = buildDiscordPresencePayload(
            settings: settings,
            screenLabel: 'YouBike',
            stateLabel: 'YouBike station',
            isAndroid: isAndroid,
            localizations: zhTw,
          );
          expect(youBike.details, '使用中');
          expect(youBike.state, isNull);

          final route = buildDiscordPresencePayload(
            settings: settings,
            screenLabel: '查看路線',
            stateLabel: 'Arriving at a stop',
            routeName: ' 300 ',
            isAndroid: isAndroid,
            localizations: zhTw,
          );
          expect(route.details, '300');
          expect(route.state, isNull);

          final hiddenRoute = buildDiscordPresencePayload(
            settings: settings.copyWith(desktopDiscordShowRouteName: false),
            screenLabel: '查看路線',
            routeName: '300',
            isAndroid: isAndroid,
            localizations: zhTw,
          );
          expect(hiddenRoute.details, '使用中');
        },
      );
    });
  }

  test('Android region is independent of current-page sharing', () {
    final withRegion = settings.copyWith(desktopDiscordShowProvider: true);
    final provider = BusProvider.values.first;
    final hiddenPage = buildDiscordPresencePayload(
      settings: withRegion,
      screenLabel: '查看路線',
      stateLabel: 'Arriving at a stop',
      provider: provider,
      isAndroid: true,
      localizations: zhTw,
    );
    expect(hiddenPage.state, provider.label);
    expect(hiddenPage.iconName, isNull);

    final visiblePage = buildDiscordPresencePayload(
      settings: withRegion.copyWith(desktopDiscordShowScreen: true),
      screenLabel: '查看路線',
      stateLabel: 'Arriving at a stop',
      provider: provider,
      isAndroid: true,
      localizations: zhTw,
    );
    expect(visiblePage.state, '${provider.label} · Arriving at a stop');

    final hiddenRegion = buildDiscordPresencePayload(
      settings: settings.copyWith(desktopDiscordShowScreen: true),
      screenLabel: '查看路線',
      stateLabel: 'Arriving at a stop',
      provider: provider,
      isAndroid: true,
      localizations: zhTw,
    );
    expect(hiddenRegion.state, 'Arriving at a stop');
  });

  group('a ride under way', () {
    final sharing = AppSettings.defaults().copyWith(
      desktopDiscordShowScreen: true,
      desktopDiscordShowProvider: true,
      desktopDiscordShowRouteName: true,
    );
    const boarded = TripPresenceState(
      TripPresencePhase.boarded,
      remainingStops: 3,
      routeName: ' 300 ',
      provider: BusProvider.txg,
    );

    // The screen showing is not the trip's: the rider went back home.
    DiscordPresencePayload build({
      AppSettings? settings,
      TripPresenceState trip = boarded,
      bool isAndroid = true,
    }) => buildDiscordPresencePayload(
      settings: settings ?? sharing,
      screenLabel: '公車首頁',
      provider: BusProvider.tpe,
      isAndroid: isAndroid,
      localizations: zhTw,
      trip: trip,
    );

    test('tells how far it has got, with its own route and region', () {
      final android = build();
      expect(android.details, '上車了，還有 3 站');
      expect(android.state, '300 · ${BusProvider.txg.label}');
      expect(android.iconName, isNull);

      final desktop = build(isAndroid: false);
      expect(desktop.details, '上車了，還有 3 站');
      expect(desktop.state, '300');
      expect(desktop.iconName, BusProvider.txg.label);
    });

    test('follows the ride stop by stop', () {
      TripPresenceState at(int? stops) => TripPresenceState(
        TripPresencePhase.boarded,
        remainingStops: stops,
        routeName: '300',
        provider: BusProvider.txg,
      );
      expect(build(trip: at(2)).details, '上車了，還有 2 站');
      expect(build(trip: at(0)).details, '上車了，快到站了');
      expect(build(trip: at(null)).details, '上車了');
      expect(build(trip: at(2)), isNot(build(trip: at(1))));
    });

    test('shares the route and region only as chosen', () {
      expect(
        build(
          settings: sharing.copyWith(desktopDiscordShowRouteName: false),
        ).state,
        BusProvider.txg.label,
      );
      expect(
        build(
          settings: sharing.copyWith(desktopDiscordShowProvider: false),
        ).state,
        '300',
      );
      final neither = build(
        settings: sharing.copyWith(
          desktopDiscordShowRouteName: false,
          desktopDiscordShowProvider: false,
        ),
      );
      expect(neither.details, '上車了，還有 3 站');
      expect(neither.state, isNull);
      expect(
        build(
          isAndroid: false,
          settings: sharing.copyWith(desktopDiscordShowProvider: false),
        ).iconName,
        isNull,
      );
    });

    test('is not shared when the current page is not', () {
      final hidden = build(
        settings: sharing.copyWith(desktopDiscordShowScreen: false),
      );
      expect(hidden.details, '使用中');
      expect(hidden.state, BusProvider.tpe.label);
    });

    test('asks friends for help once the rider rode past their stop', () {
      const overshot = TripPresenceState(
        TripPresencePhase.overshot,
        routeName: '300',
        provider: BusProvider.txg,
        passedStops: 2,
      );
      final android = build(trip: overshot);
      expect(android.details, '我坐過 2 站了，快提醒我！');
      expect(android.state, '300 · ${BusProvider.txg.label}');
      expect(
        build(
          trip: const TripPresenceState(
            TripPresencePhase.overshot,
            routeName: '300',
            provider: BusProvider.txg,
          ),
        ).details,
        '我坐過站了，快提醒我！',
      );
      expect(
        build(
          trip: overshot,
          settings: sharing.copyWith(desktopDiscordShowScreen: false),
        ).details,
        '使用中',
        reason: 'shared, as the ride is, only with the current page',
      );
    });

    test('before boarding, and with no trip, the screen shows', () {
      final screen = build(trip: TripPresenceState.idle);
      expect(screen.details, '公車首頁');
      expect(screen.state, BusProvider.tpe.label);
      expect(
        build(
          trip: const TripPresenceState(
            TripPresencePhase.waiting,
            routeName: '300',
            provider: BusProvider.txg,
          ),
        ),
        screen,
      );
    });
  });

  group('presenceLocalizations', () {
    String boardedIn(AppSettings settings, List<Locale> systemLocales) =>
        presenceLocalizations(
          settings,
          systemLocales: systemLocales,
        ).discordPresenceTripBoardedStopsLeft(2);

    final system = AppSettings.defaults();

    test('uses the language chosen in settings', () {
      expect(
        boardedIn(system.copyWith(language: const Locale('en')), const [
          Locale('zh', 'TW'),
        ]),
        'On the bus, 2 stops to go',
      );
      expect(
        boardedIn(system.copyWith(language: const Locale('zh', 'TW')), const [
          Locale('en'),
        ]),
        '上車了，還有 2 站',
      );
    });

    test('otherwise matches the system language as the app does', () {
      expect(
        presenceLocalizations(
          system,
          systemLocales: const [Locale('zh', 'TW')],
        ).localeName,
        'zh_TW',
      );
      expect(
        presenceLocalizations(
          system,
          systemLocales: const [
            Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
              countryCode: 'TW',
            ),
          ],
        ).localeName,
        'zh_TW',
      );
      expect(
        boardedIn(system, const [Locale('en', 'US')]),
        'On the bus, 2 stops to go',
      );
      expect(
        boardedIn(system, const [Locale('ja'), Locale('zh', 'TW')]),
        '上車了，還有 2 站',
      );
    });
  });
}
