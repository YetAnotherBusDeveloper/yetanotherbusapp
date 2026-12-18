package tw.avianjay.taiwanbus.flutter

// Editing a destination keeps the boarding detector and its tripId alive.
// Replacement consent, unlike the detector, belongs to the exact setup shown
// to the rider. A clear can also change the destination without a new session.
private fun activeTripKey(tripId: Long, session: TrackingSession?): String {
    val destination = session?.destinationLaunchStopId ?: session?.destinationStopId?.toLong()
    return "trip:$tripId:$destination:${session?.tripSessionId.orEmpty()}"
}

/**
 * The trip this phone is looking after right now, as far as starting another
 * would have to replace it.
 *
 * The monitor has one trip at a time. Everything it does for that trip —
 * waiting to board, riding, following a rider carried past their stop — lives
 * in the session being tracked, so a session is always an active trip. Paused
 * on board only to ask where to get off, the ride is one too: the rider is
 * still on the bus, and choosing a stop picks the ride up again.
 *
 * [key] names this very trip, so that the app can ask to replace exactly the
 * one the rider was shown and agreed to give up, and no other.
 */
data class ActiveTrip(
    val key: String,
    val provider: String,
    val routeKey: Int,
    val routeId: String?,
    val routeName: String?,
    val pathId: Int,
    val pathName: String?,
    /** Folded, as the monitor keys stops; see [foldStopId]. */
    val boardingStopId: Int?,
    val destinationStopId: Int?,
    /** Full width, as Flutter holds them. */
    val boardingLaunchStopId: Long?,
    val destinationLaunchStopId: Long?,
    val boardingStopName: String?,
    val destinationStopName: String?,
    val tripSessionId: String?,
    val hasBoarded: Boolean,
    /** Paused on board to ask where to get off; see [PAUSE_REASON_BOARDED_NO_DESTINATION]. */
    val awaitingDestination: Boolean,
) {
    /** Whether [session] is this same trip: the route, direction and both stops. */
    fun isSameTripAs(session: TrackingSession): Boolean =
        !awaitingDestination &&
            provider == session.provider &&
            routeKey == session.routeKey &&
            pathId == session.pathId &&
            boardingStopId == session.boardingStopId &&
            destinationStopId == session.destinationStopId

    /**
     * Whether a start that must not replace another trip may go ahead with
     * [session]: it is this trip set up again, or this is the trip the rider
     * agreed to replace.
     */
    fun allowsGuardedStartOf(session: TrackingSession, replaceTripKey: String?): Boolean =
        replaceTripKey == key || isSameTripAs(session)

    fun toMap(): Map<String, Any?> = mapOf(
        "key" to key,
        "provider" to provider,
        "routeKey" to routeKey,
        "routeId" to routeId,
        "routeName" to routeName,
        "pathId" to pathId,
        "pathName" to pathName,
        "boardingStopId" to (boardingLaunchStopId ?: boardingStopId?.toLong()),
        "destinationStopId" to (destinationLaunchStopId ?: destinationStopId?.toLong()),
        "boardingStopName" to boardingStopName,
        "destinationStopName" to destinationStopName,
        "tripSessionId" to tripSessionId,
        "hasBoarded" to hasBoarded,
        "awaitingDestination" to awaitingDestination,
    )
}

/**
 * The active trip, from what the monitor is tracking ([session], built as
 * trip [tripId]) and the pause it saved last ([paused]); null when there is
 * none.
 */
internal fun activeTripOf(
    session: TrackingSession?,
    tripId: Long,
    hasBoarded: Boolean,
    paused: TripMonitorPauseState?,
    nowMs: Long,
): ActiveTrip? {
    if (session != null) {
        return ActiveTrip(
            key = activeTripKey(tripId, session),
            provider = session.provider,
            routeKey = session.routeKey,
            routeId = session.routeId,
            routeName = session.routeName,
            pathId = session.pathId,
            pathName = session.pathName.takeIf { it.isNotBlank() },
            boardingStopId = session.boardingStopId,
            destinationStopId = session.destinationStopId,
            boardingLaunchStopId = session.boardingLaunchStopId,
            destinationLaunchStopId = session.destinationLaunchStopId,
            boardingStopName = session.boardingStopName,
            destinationStopName = session.destinationStopName,
            tripSessionId = session.tripSessionId,
            hasBoarded = hasBoarded,
            awaitingDestination = false,
        )
    }
    if (paused == null || !paused.awaitsADestinationOnBoard(nowMs)) {
        return null
    }
    return ActiveTrip(
        key = "pause:${paused.pausedAtMs}",
        provider = paused.provider,
        routeKey = paused.routeKey,
        routeId = null,
        routeName = paused.routeName,
        pathId = paused.pathId,
        pathName = paused.pathName,
        boardingStopId = paused.boardingStopId,
        destinationStopId = null,
        boardingLaunchStopId = null,
        destinationLaunchStopId = null,
        boardingStopName = paused.boardingStopName,
        destinationStopName = null,
        tripSessionId = paused.tripSessionId,
        hasBoarded = true,
        awaitingDestination = true,
    )
}

/**
 * What became of a start the app waits on. `started` names the trip now
 * tracked by the setting-up it carries ([tripSessionId]), so the app can tell
 * its own trip from one another screen sent meanwhile.
 */
data class TripStartOutcome(
    val status: String,
    val reason: String? = null,
    val tripSessionId: String? = null,
    val tripKey: String? = null,
    val activeTrip: ActiveTrip? = null,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "status" to status,
        "reason" to reason,
        "tripSessionId" to tripSessionId,
        "tripKey" to tripKey,
        "activeTrip" to activeTrip?.toMap(),
    )

    companion object {
        const val STARTED = "started"

        /** A pause of this trip holds it off; see [TripMonitorPauseState.holdsOff]. */
        const val PAUSED = "paused"

        /** Another trip is active and was left as it was. */
        const val ACTIVE_TRIP = "active_trip"
        const val FAILED = "failed"

        /** Location permission is missing: Android refuses a location foreground service. */
        const val REASON_PERMISSION_REQUIRED = "permission_required"
        const val REASON_OTHER = "other"

        fun started(session: TrackingSession?, tripId: Long) = TripStartOutcome(
            status = STARTED,
            tripSessionId = session?.tripSessionId,
            tripKey = activeTripKey(tripId, session),
        )

        fun failed(reason: String) = TripStartOutcome(status = FAILED, reason = reason)

        /** Why Android would not run the monitor, as BusAPI's failure reasons have it. */
        fun reasonFor(error: Throwable?): String =
            if (error is SecurityException) REASON_PERMISSION_REQUIRED else REASON_OTHER
    }
}
