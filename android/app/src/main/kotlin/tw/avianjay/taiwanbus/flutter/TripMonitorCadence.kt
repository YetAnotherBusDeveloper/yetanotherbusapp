package tw.avianjay.taiwanbus.flutter

/**
 * Only an established background ride can coast. Use both geography and stop
 * sequence: a loop can pass close to the destination, and an express can be
 * only one stop away from a distant one. Unknown progress never means far.
 */
internal enum class TripMonitorCadence(
    val pollMs: Long,
    val locationMs: Long,
    val minLocationMs: Long,
    val stopFeedMs: Long,
    val busFeedMs: Long,
) {
    NORMAL(15_000, 12_000, 6_000, 20_000, 15_000),
    CRUISE(30_000, 30_000, 24_000, 45_000, 30_000);

    fun next(ride: RideSnapshot, appInForeground: Boolean, nowMs: Long): TripMonitorCadence {
        if (appInForeground || !ride.hasBoarded || !ride.hasUsableLocation ||
            ride.alightingEvidence != null || ride.carriedPastDestination ||
            ride.ridingOnPastDestination || ride.passedDestinationByStops != null
        ) return NORMAL

        val fixAt = ride.onRouteFixAtMs ?: return NORMAL
        val distance = ride.destinationDistanceMeters ?: return NORMAL
        val stops = ride.remainingStops ?: return NORMAL
        val ageMs = nowMs - fixAt
        if (ageMs !in 0L..40_000L || !distance.isFinite()) return NORMAL
        // Resume normal polling early on fast roads.
        val speed = ride.onRouteSpeedMps ?: return NORMAL
        if (!speed.isFinite() || speed < 0f || speed >= 20f) return NORMAL

        // A long last leg can hide several closely spaced earlier stops.
        // Leave room for travel since the fix, a full slower interval and
        // one normal fix before the first alert, even if the bus speeds up.
        val untilWarning = ride.twoStopWarningDistanceMeters ?: return NORMAL
        val horizonMs = ageMs + CRUISE.locationMs + NORMAL.locationMs
        if (!untilWarning.isFinite() || untilWarning <= maxBusStepMeters(horizonMs / 1_000.0)) {
            return NORMAL
        }

        // Hysteresis prevents toggling the location subscription around a boundary.
        return when {
            stops >= 7 && distance >= 2_500 -> CRUISE
            this == CRUISE && stops >= 5 && distance >= 1_800 -> CRUISE
            else -> NORMAL
        }
    }
}
