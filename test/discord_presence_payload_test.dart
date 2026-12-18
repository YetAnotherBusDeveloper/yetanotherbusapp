import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/desktop_discord_presence_service_io.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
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
          );
          expect(youBike.details, '使用中');
          expect(youBike.state, isNull);

          final route = buildDiscordPresencePayload(
            settings: settings,
            screenLabel: '查看路線',
            stateLabel: 'Arriving at a stop',
            routeName: ' 300 ',
            isAndroid: isAndroid,
          );
          expect(route.details, '300');
          expect(route.state, isNull);

          final hiddenRoute = buildDiscordPresencePayload(
            settings: settings.copyWith(desktopDiscordShowRouteName: false),
            screenLabel: '查看路線',
            routeName: '300',
            isAndroid: isAndroid,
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
    );
    expect(hiddenPage.state, provider.label);
    expect(hiddenPage.iconName, isNull);

    final visiblePage = buildDiscordPresencePayload(
      settings: withRegion.copyWith(desktopDiscordShowScreen: true),
      screenLabel: '查看路線',
      stateLabel: 'Arriving at a stop',
      provider: provider,
      isAndroid: true,
    );
    expect(visiblePage.state, '${provider.label} · Arriving at a stop');

    final hiddenRegion = buildDiscordPresencePayload(
      settings: settings.copyWith(desktopDiscordShowScreen: true),
      screenLabel: '查看路線',
      stateLabel: 'Arriving at a stop',
      provider: provider,
      isAndroid: true,
    );
    expect(hiddenRegion.state, 'Arriving at a stop');
  });
}
