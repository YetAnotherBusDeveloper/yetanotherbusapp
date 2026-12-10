import 'package:flutter/foundation.dart';

import '../l10n/app_localizations.dart';
import 'models.dart';

/// How far a tracked trip has got, as Discord presence tells it.
///
/// The Android trip monitor publishes it (`TripPresence.kt`, under the same
/// [wireName]s). A new phase is added there, here, and as a case of
/// [discordTripStatus], the one place a phase becomes what Discord shows.
enum TripPresencePhase {
  /// No trip is being tracked. Android shows no presence then.
  idle('idle'),

  /// A trip is being tracked and the rider is not on board yet. Presence
  /// shows the screen, as it does with no trip.
  waiting('waiting'),

  /// The rider is on board; see [TripPresenceState.remainingStops].
  boarded('boarded');

  const TripPresencePhase(this.wireName);

  /// What the trip monitor state channel calls it.
  final String wireName;
}

@immutable
class TripPresenceState {
  const TripPresenceState(
    this.phase, {
    this.remainingStops,
    this.routeName,
    this.provider,
  });

  /// Reads an event of the trip monitor state channel.
  ///
  /// A phase this build does not know is still a trip being tracked, and is
  /// shown as [TripPresencePhase.waiting] is; anything else unreadable is no
  /// trip at all.
  factory TripPresenceState.fromEvent(Object? event) {
    if (event is! Map) {
      return idle;
    }
    final wireName = event['phase'];
    if (wireName is! String) {
      return idle;
    }
    final phase = TripPresencePhase.values.firstWhere(
      (phase) => phase.wireName == wireName,
      orElse: () => TripPresencePhase.waiting,
    );
    if (phase == TripPresencePhase.idle) {
      return idle;
    }
    final remainingStops = event['remainingStops'];
    final routeName = event['routeName'];
    final provider = event['provider'];
    return TripPresenceState(
      phase,
      remainingStops: remainingStops is int && remainingStops >= 0
          ? remainingStops
          : null,
      routeName: routeName is String ? routeName : null,
      provider: provider is String
          ? BusProvider.values.asNameMap()[provider]
          : null,
    );
  }

  static const idle = TripPresenceState(TripPresencePhase.idle);

  final TripPresencePhase phase;

  /// Stops left to the destination while [TripPresencePhase.boarded]; null
  /// when the rider has not chosen one, or when neither their position nor
  /// their bus's is known.
  final int? remainingStops;

  /// The tracked trip's route and provider, which the screen showing may not
  /// be on.
  final String? routeName;
  final BusProvider? provider;

  /// Whether a trip is being tracked; Android shows presence only then.
  bool get isActive => phase != TripPresencePhase.idle;

  @override
  bool operator ==(Object other) =>
      other is TripPresenceState &&
      other.phase == phase &&
      other.remainingStops == remainingStops &&
      other.routeName == routeName &&
      other.provider == provider;

  @override
  int get hashCode => Object.hash(phase, remainingStops, routeName, provider);

  @override
  String toString() =>
      'TripPresenceState(${phase.wireName}, remainingStops: $remainingStops, '
      'routeName: $routeName, provider: ${provider?.name})';
}

/// What Discord shows of [trip] in place of the screen, or null to go on
/// showing the screen.
String? discordTripStatus(TripPresenceState trip, AppLocalizations l10n) {
  return switch (trip.phase) {
    TripPresencePhase.idle || TripPresencePhase.waiting => null,
    TripPresencePhase.boarded => switch (trip.remainingStops) {
      final stops? => l10n.discordPresenceTripBoardedStopsLeft(stops),
      null => l10n.discordPresenceTripBoarded,
    },
  };
}
