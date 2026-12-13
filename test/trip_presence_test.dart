import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/discord_presence_status.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/trip_presence.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TripPresenceState.fromEvent', () {
    test('reads what the Android trip monitor sends', () {
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'boarded',
          'remainingStops': 3,
          'routeName': '300',
          'provider': 'txg',
        }),
        const TripPresenceState(
          TripPresencePhase.boarded,
          remainingStops: 3,
          routeName: '300',
          provider: BusProvider.txg,
        ),
      );
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'boarded',
          'remainingStops': null,
          'routeName': '300',
          'provider': 'txg',
        }).remainingStops,
        isNull,
      );
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'boarded',
          'remainingStops': 0,
        }).remainingStops,
        0,
        reason: 'at the destination',
      );
      final waiting = TripPresenceState.fromEvent(const {
        'phase': 'waiting',
        'remainingStops': null,
        'routeName': '300',
        'provider': 'txg',
      });
      expect(waiting.phase, TripPresencePhase.waiting);
      expect(waiting.isActive, isTrue);
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'overshot',
          'remainingStops': null,
          'routeName': '300',
          'provider': 'txg',
          'passedStops': 2,
        }),
        const TripPresenceState(
          TripPresencePhase.overshot,
          routeName: '300',
          provider: BusProvider.txg,
          passedStops: 2,
        ),
      );
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'overshot',
          'passedStops': null,
        }).passedStops,
        isNull,
        reason: 'short of the next stop',
      );
    });

    test('an idle trip is idle whatever else it carries', () {
      final idle = TripPresenceState.fromEvent(const {
        'phase': 'idle',
        'remainingStops': 2,
        'routeName': '300',
      });
      expect(idle, TripPresenceState.idle);
      expect(idle.isActive, isFalse);
    });

    test('a phase this build does not know is still a trip', () {
      final later = TripPresenceState.fromEvent(const {
        'phase': 'some_later_phase',
        'routeName': '300',
      });
      expect(later.phase, TripPresencePhase.waiting);
      expect(later.isActive, isTrue);
    });

    test('anything unreadable is no trip', () {
      for (final event in <Object?>[null, true, false, 'boarded', const {}]) {
        expect(
          TripPresenceState.fromEvent(event),
          TripPresenceState.idle,
          reason: '$event',
        );
      }
    });

    test('drops counts and names it cannot use', () {
      final trip = TripPresenceState.fromEvent(const {
        'phase': 'boarded',
        'remainingStops': -1,
        'routeName': 300,
        'provider': 'nowhere',
      });
      expect(trip.remainingStops, isNull);
      expect(trip.routeName, isNull);
      expect(trip.provider, isNull);
      expect(
        TripPresenceState.fromEvent(const {
          'phase': 'boarded',
          'remainingStops': 2.5,
        }).remainingStops,
        isNull,
      );
      for (final passedStops in <Object?>[0, -1, 1.5, '2']) {
        expect(
          TripPresenceState.fromEvent({
            'phase': 'overshot',
            'passedStops': passedStops,
          }).passedStops,
          isNull,
          reason: '$passedStops',
        );
      }
    });

    test('tells apart trips that differ only in the stops passed', () {
      const once = TripPresenceState(
        TripPresencePhase.overshot,
        passedStops: 1,
      );
      const twice = TripPresenceState(
        TripPresencePhase.overshot,
        passedStops: 2,
      );
      expect(once, isNot(twice));
      expect(
        once,
        const TripPresenceState(TripPresencePhase.overshot, passedStops: 1),
      );
      expect(
        once.hashCode,
        const TripPresenceState(
          TripPresencePhase.overshot,
          passedStops: 1,
        ).hashCode,
      );
      expect(once.toString(), contains('passedStops: 1'));
    });
  });

  group('discordTripStatus', () {
    final zhTw = lookupAppLocalizations(const Locale('zh', 'TW'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    final en = lookupAppLocalizations(const Locale('en'));

    TripPresenceState boarded(int? stops) =>
        TripPresenceState(TripPresencePhase.boarded, remainingStops: stops);

    test('tells the stops left once on board', () {
      expect(discordTripStatus(boarded(3), zhTw), '上車了，還有 3 站');
      expect(discordTripStatus(boarded(1), zhTw), '上車了，還有 1 站');
      expect(discordTripStatus(boarded(0), zhTw), '上車了，快到站了');
      expect(discordTripStatus(boarded(3), zh), '上車了，還有 3 站');
      expect(discordTripStatus(boarded(3), en), 'On the bus, 3 stops to go');
      expect(discordTripStatus(boarded(1), en), 'On the bus, 1 stop to go');
      expect(discordTripStatus(boarded(0), en), 'On the bus, almost there');
    });

    test('without a destination, only that the rider is on board', () {
      expect(discordTripStatus(boarded(null), zhTw), '上車了');
      expect(discordTripStatus(boarded(null), en), 'On the bus');
    });

    test('asks for help once the rider is told they missed their stop', () {
      TripPresenceState overshot(int? stops) =>
          TripPresenceState(TripPresencePhase.overshot, passedStops: stops);
      expect(discordTripStatus(overshot(2), zhTw), '我坐過 2 站了，快提醒我！');
      expect(discordTripStatus(overshot(1), zhTw), '我坐過 1 站了，快提醒我！');
      expect(discordTripStatus(overshot(null), zhTw), '我坐過站了，快提醒我！');
      expect(discordTripStatus(overshot(2), zh), '我坐過 2 站了，快提醒我！');
      expect(discordTripStatus(overshot(null), zh), '我坐過站了，快提醒我！');
      expect(
        discordTripStatus(overshot(2), en),
        'Rode 2 stops past mine, someone tell me!',
      );
      expect(
        discordTripStatus(overshot(1), en),
        'Rode 1 stop past mine, someone tell me!',
      );
      expect(
        discordTripStatus(overshot(null), en),
        'Missed my stop, someone tell me!',
      );
    });

    test('before boarding, and with no trip, the screen shows instead', () {
      expect(
        discordTripStatus(
          const TripPresenceState(TripPresencePhase.waiting, routeName: '300'),
          zhTw,
        ),
        isNull,
      );
      expect(discordTripStatus(TripPresenceState.idle, zhTw), isNull);
    });
  });

  group('androidTripMonitorPresence', () {
    const channel = EventChannel(
      'tw.avianjay.taiwanbus.flutter/trip_monitor_state',
    );

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(channel, null);
    });

    test('follows the trip monitor state channel', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            channel,
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                events.success(const {
                  'phase': 'waiting',
                  'remainingStops': null,
                  'routeName': '300',
                  'provider': 'txg',
                });
                events.success(const {
                  'phase': 'boarded',
                  'remainingStops': 2,
                  'routeName': '300',
                  'provider': 'txg',
                });
                events.success(const {
                  'phase': 'overshot',
                  'remainingStops': null,
                  'routeName': '300',
                  'provider': 'txg',
                  'passedStops': 1,
                });
                events.success(const {
                  'phase': 'idle',
                  'remainingStops': null,
                  'routeName': null,
                  'provider': null,
                  'passedStops': null,
                });
                events.endOfStream();
              },
            ),
          );

      expect(await androidTripMonitorPresence().toList(), const [
        TripPresenceState(
          TripPresencePhase.waiting,
          routeName: '300',
          provider: BusProvider.txg,
        ),
        TripPresenceState(
          TripPresencePhase.boarded,
          remainingStops: 2,
          routeName: '300',
          provider: BusProvider.txg,
        ),
        TripPresenceState(
          TripPresencePhase.overshot,
          routeName: '300',
          provider: BusProvider.txg,
          passedStops: 1,
        ),
        TripPresenceState.idle,
      ]);
    });
  });
}
