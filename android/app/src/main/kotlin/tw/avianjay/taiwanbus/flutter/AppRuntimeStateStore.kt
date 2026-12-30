package tw.avianjay.taiwanbus.flutter

import android.content.Context

/** On board with nowhere to get off: the monitor pauses and asks the rider to choose a stop. */
internal const val PAUSE_REASON_BOARDED_NO_DESTINATION = "boarded_no_destination"

/**
 * How long after pausing for a destination the same ride may still be
 * picked up. A city ride is rarely longer; past this the rider is
 * re-detected from their movement like anyone else.
 */
internal const val BOARDED_RIDE_RESUME_WINDOW_MS = 60 * 60 * 1000L

object AppRuntimeStateStore {
    private const val PREFERENCES_NAME = "app_runtime_state"
    private const val KEY_APP_IN_FOREGROUND = "app_in_foreground"
    private const val KEY_PAUSED_PROVIDER = "trip_monitor_paused_provider"
    private const val KEY_PAUSED_ROUTE_KEY = "trip_monitor_paused_route_key"
    private const val KEY_PAUSED_PATH_ID = "trip_monitor_paused_path_id"
    private const val KEY_PAUSED_BOARDING_STOP_ID = "trip_monitor_paused_boarding_stop_id"
    private const val KEY_PAUSED_DESTINATION_STOP_ID = "trip_monitor_paused_destination_stop_id"
    private const val KEY_PAUSED_REASON = "trip_monitor_paused_reason"
    private const val KEY_PAUSED_AT_MS = "trip_monitor_paused_at_ms"
    private const val KEY_PAUSED_VEHICLE_ID = "trip_monitor_paused_vehicle_id"
    private const val KEY_PAUSED_TRIP_SESSION_ID = "trip_monitor_paused_trip_session_id"
    private const val KEY_PAUSED_ROUTE_NAME = "trip_monitor_paused_route_name"
    private const val KEY_PAUSED_PATH_NAME = "trip_monitor_paused_path_name"
    private const val KEY_PAUSED_BOARDING_STOP_NAME = "trip_monitor_paused_boarding_stop_name"

    fun setAppInForeground(context: Context, value: Boolean) {
        preferences(context).edit()
            .putBoolean(KEY_APP_IN_FOREGROUND, value)
            .apply()
    }

    fun isAppInForeground(context: Context): Boolean {
        return preferences(context).getBoolean(KEY_APP_IN_FOREGROUND, false)
    }

    /**
     * [rideVehicleId] is the bus the paused ride had been identified as being
     * on, when it had: the detector that knew it is gone once the monitor
     * pauses, and with no phone fix that bus is all a resumed ride has to tell
     * how far it has got.
     */
    fun savePausedTripMonitor(
        context: Context,
        session: TrackingSession,
        reason: String,
        rideVehicleId: String? = null,
    ) {
        preferences(context).edit()
            .putString(KEY_PAUSED_PROVIDER, session.provider)
            .putInt(KEY_PAUSED_ROUTE_KEY, session.routeKey)
            .putInt(KEY_PAUSED_PATH_ID, session.pathId)
            .putInt(KEY_PAUSED_BOARDING_STOP_ID, session.boardingStopId ?: -1)
            .putInt(KEY_PAUSED_DESTINATION_STOP_ID, session.destinationStopId ?: -1)
            .putString(KEY_PAUSED_REASON, reason)
            .putLong(KEY_PAUSED_AT_MS, System.currentTimeMillis())
            .putString(KEY_PAUSED_VEHICLE_ID, rideVehicleId)
            .putString(KEY_PAUSED_TRIP_SESSION_ID, session.tripSessionId)
            .putString(KEY_PAUSED_ROUTE_NAME, session.routeName)
            .putString(KEY_PAUSED_PATH_NAME, session.pathName)
            .putString(KEY_PAUSED_BOARDING_STOP_NAME, session.boardingStopName)
            .apply()
    }

    fun clearPausedTripMonitor(context: Context) {
        preferences(context).edit()
            .remove(KEY_PAUSED_PROVIDER)
            .remove(KEY_PAUSED_ROUTE_KEY)
            .remove(KEY_PAUSED_PATH_ID)
            .remove(KEY_PAUSED_BOARDING_STOP_ID)
            .remove(KEY_PAUSED_DESTINATION_STOP_ID)
            .remove(KEY_PAUSED_REASON)
            .remove(KEY_PAUSED_AT_MS)
            .remove(KEY_PAUSED_VEHICLE_ID)
            .remove(KEY_PAUSED_TRIP_SESSION_ID)
            .remove(KEY_PAUSED_ROUTE_NAME)
            .remove(KEY_PAUSED_PATH_NAME)
            .remove(KEY_PAUSED_BOARDING_STOP_NAME)
            .apply()
    }

    fun loadPausedTripMonitor(context: Context): TripMonitorPauseState? {
        val preferences = preferences(context)
        val provider = preferences.getString(KEY_PAUSED_PROVIDER, null)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: return null
        val routeKey = preferences.getInt(KEY_PAUSED_ROUTE_KEY, 0)
        val pathId = preferences.getInt(KEY_PAUSED_PATH_ID, Int.MIN_VALUE)
        if (routeKey <= 0 || pathId == Int.MIN_VALUE) {
            return null
        }
        return TripMonitorPauseState(
            provider = provider,
            routeKey = routeKey,
            pathId = pathId,
            boardingStopId = preferences.getInt(KEY_PAUSED_BOARDING_STOP_ID, -1)
                .takeIf { it > 0 },
            destinationStopId = preferences.getInt(KEY_PAUSED_DESTINATION_STOP_ID, -1)
                .takeIf { it > 0 },
            reason = preferences.getString(KEY_PAUSED_REASON, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
            pausedAtMs = preferences.getLong(KEY_PAUSED_AT_MS, 0L),
            rideVehicleId = preferences.getString(KEY_PAUSED_VEHICLE_ID, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
            tripSessionId = preferences.getString(KEY_PAUSED_TRIP_SESSION_ID, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
            routeName = preferences.getString(KEY_PAUSED_ROUTE_NAME, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
            pathName = preferences.getString(KEY_PAUSED_PATH_NAME, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
            boardingStopName = preferences.getString(KEY_PAUSED_BOARDING_STOP_NAME, null)
                ?.trim()
                ?.takeIf { it.isNotEmpty() },
        )
    }

    fun isTripMonitorPausedFor(
        context: Context,
        session: TrackingSession,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean {
        val paused = loadPausedTripMonitor(context) ?: return false
        return paused.holdsOff(session, nowMs)
    }

    private fun preferences(context: Context) = context.getSharedPreferences(
        PREFERENCES_NAME,
        Context.MODE_PRIVATE,
    )
}

data class TripMonitorPauseState(
    val provider: String,
    val routeKey: Int,
    val pathId: Int,
    val boardingStopId: Int?,
    val destinationStopId: Int?,
    val reason: String?,
    val pausedAtMs: Long,
    /** The bus the paused ride was identified as being on; null when it was not. */
    val rideVehicleId: String? = null,
    /** The setting-up of the trip that was paused; see [TrackingSession.tripSessionId]. */
    val tripSessionId: String? = null,
    /** For telling the rider which trip this was; null when saved before they were kept. */
    val routeName: String? = null,
    val pathName: String? = null,
    val boardingStopName: String? = null,
) {
    /**
     * Whether this is a ride paused on board only to ask where to get off,
     * and still recent enough that choosing a stop picks it up again.
     */
    fun awaitsADestinationOnBoard(nowMs: Long): Boolean =
        reason == PAUSE_REASON_BOARDED_NO_DESTINATION &&
            destinationStopId == null &&
            nowMs - pausedAtMs in 0L..BOARDED_RIDE_RESUME_WINDOW_MS

    /**
     * Whether [session] is the trip that was paused.
     *
     * A ride paused to ask for a destination, with no boarding stop chosen, is
     * that ride whichever boarding stop the session names. The route screen
     * fills in the stop nearest the rider when none is chosen, and that moves
     * down the route as the bus does; read as another trip, it would start
     * the monitor afresh, waiting at a stop the rider is riding past, and the
     * ride could no longer be picked up when they choose where to get off.
     */
    fun matches(session: TrackingSession): Boolean {
        return provider == session.provider &&
            routeKey == session.routeKey &&
            pathId == session.pathId &&
            (boardingStopId == session.boardingStopId || awaitsADestinationFromAnyStop) &&
            destinationStopId == session.destinationStopId
    }

    private val awaitsADestinationFromAnyStop: Boolean
        get() = reason == PAUSE_REASON_BOARDED_NO_DESTINATION && boardingStopId == null

    /**
     * Whether the pause still keeps [session] from being watched.
     *
     * A pause belongs to the trip it was made on. Setting a trip up — choosing
     * where to board or get off — starts a trip of its own, even one to the
     * same stops as the trip that ended an hour ago, and that ending is not
     * this trip's: a pause made on any other setting-up, or saved before they
     * were told apart, holds nothing off. A session that names no setting-up
     * is the route screen picking up a trip it did not set up — opened again,
     * or put back as it was — and only for that do the stops say which trip
     * it is. [hasLapsed] is the backstop for those.
     */
    fun holdsOff(session: TrackingSession, nowMs: Long): Boolean =
        matches(session) &&
            (session.tripSessionId == null || session.tripSessionId == tripSessionId) &&
            !hasLapsed(nowMs)

    /**
     * Whether the pause is too old to hold the trip off any more.
     *
     * A pause is for the trip at hand: it keeps a route screen still open from
     * starting the ride over just after it ended, or after the rider stopped
     * it. Kept for good, it kept the same trip the next day — a commute, its
     * destination filled in from the last time — from being watched at all.
     * A pause saved before its time was recorded counts as lapsed.
     */
    fun hasLapsed(nowMs: Long): Boolean = nowMs - pausedAtMs > PAUSE_MAX_AGE_MS

    private companion object {
        /** Long enough to see out the day's trip, short of the same trip the next day. */
        const val PAUSE_MAX_AGE_MS = 12 * 60 * 60 * 1000L
    }

    fun toMap(): Map<String, Any?> {
        return mapOf(
            "provider" to provider,
            "routeKey" to routeKey,
            "pathId" to pathId,
            "boardingStopId" to boardingStopId,
            "destinationStopId" to destinationStopId,
            "reason" to reason,
            "pausedAtMs" to pausedAtMs,
        )
    }
}
