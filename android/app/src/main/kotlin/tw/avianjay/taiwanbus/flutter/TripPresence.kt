package tw.avianjay.taiwanbus.flutter

/**
 * How far the tracked trip has got, as the app's Discord presence tells it.
 *
 * [RouteTripMonitorService] publishes it to Dart over the trip monitor state
 * channel, where `lib/core/trip_presence.dart` has the same phases under the
 * same [wireName]s and maps each one to what Discord shows. A new phase is
 * added in three places: here, in [tripPresenceOf], and in that Dart enum.
 * Dart shows a phase it does not know as it shows [WAITING].
 */
enum class TripPresencePhase(val wireName: String) {
    /** No trip is being tracked. Android shows no presence then. */
    IDLE("idle"),

    /** A trip is being tracked and the rider is not on board yet. */
    WAITING("waiting"),

    /** The rider is on board; see [TripPresence.remainingStops]. */
    BOARDED("boarded"),
}

data class TripPresence(
    val phase: TripPresencePhase,
    /**
     * Stops left to the destination while [TripPresencePhase.BOARDED]; null
     * when the rider has not chosen one, when neither their position nor
     * their bus's is known, or in any other phase.
     */
    val remainingStops: Int? = null,
    /** The tracked trip's route, which the screen showing may not be. */
    val routeName: String? = null,
    /** The tracked trip's provider, as `BusProvider.name` in Dart. */
    val provider: String? = null,
) {
    /** Whether a trip is being tracked; Android shows presence only then. */
    val isActive: Boolean get() = phase != TripPresencePhase.IDLE

    /** What the state channel sends; see `TripPresenceState.fromEvent` in Dart. */
    fun toEvent(): Map<String, Any?> = mapOf(
        "phase" to phase.wireName,
        "remainingStops" to remainingStops,
        "routeName" to routeName,
        "provider" to provider,
    )

    companion object {
        val IDLE = TripPresence(TripPresencePhase.IDLE)

        /** [session] is being tracked; the rider is not on board yet. */
        fun waitingFor(session: TrackingSession) = TripPresence(
            TripPresencePhase.WAITING,
            routeName = session.routeName,
            provider = session.provider,
        )
    }
}

/** What [snapshot], built for [session], gives presence to show. */
internal fun tripPresenceOf(session: TrackingSession, snapshot: TrackingSnapshot): TripPresence {
    val waiting = TripPresence.waitingFor(session)
    return when {
        // Only a measured count: the notification's fallback would tell
        // the whole journey as what is left while the position is unknown.
        snapshot.hasBoarded -> waiting.copy(
            phase = TripPresencePhase.BOARDED,
            remainingStops = snapshot.measuredRemainingStops?.coerceAtLeast(0),
        )
        else -> waiting
    }
}
