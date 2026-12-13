package tw.avianjay.taiwanbus.flutter

import org.junit.Assert.assertEquals
import org.junit.Test

class TripMonitorCadenceTest {
    private val now = 1_000_000L
    private val normal = TripMonitorCadence.NORMAL
    private val cruise = TripMonitorCadence.CRUISE
    private val far = RideSnapshot(
        hasBoarded = true,
        hasUsableLocation = true,
        onRouteFixAtMs = now - 5_000,
        onRouteSpeedMps = 9f,
        remainingStops = 12,
        destinationDistanceMeters = 4_500.0,
    )

    @Test
    fun onlyConfirmedBackgroundRidesWithFreshDistantProgressCanSlowDown() {
        assertEquals(cruise, normal.next(far, false, now))
        for (current in TripMonitorCadence.entries) {
            assertEquals(normal, current.next(far, true, now))
            for (unreliable in listOf(
                far.copy(hasBoarded = false),
                far.copy(hasUsableLocation = false),
                far.copy(onRouteFixAtMs = null),
                far.copy(onRouteFixAtMs = now - 40_001),
                far.copy(onRouteFixAtMs = now + 1),
                far.copy(onRouteSpeedMps = null),
                far.copy(onRouteSpeedMps = -1f),
                far.copy(onRouteSpeedMps = 20f),
                far.copy(onRouteSpeedMps = Float.NaN),
                far.copy(remainingStops = null),
                far.copy(destinationDistanceMeters = null),
                far.copy(destinationDistanceMeters = Double.NaN),
                far.copy(remainingStops = 1), // express, destination still 4.5 km away
                far.copy(destinationDistanceMeters = 120.0), // loop
                far.copy(remainingStops = 4),
                far.copy(passedDestinationByStops = 1),
                far.copy(carriedPastDestination = true),
            )) assertEquals(unreliable.toString(), normal, current.next(unreliable, false, now))
        }
    }

    @Test
    fun normalCadenceReturnsBeforeTheTwoStopAndArrivalWarnings() {
        var cadence = normal
        for (remaining in 10 downTo 0) {
            val ride = far.copy(remainingStops = remaining, destinationDistanceMeters = remaining * 400.0)
            cadence = cadence.next(ride, false, now)
            assertEquals("remaining=$remaining", if (remaining >= 5) cruise else normal, cadence)
        }
        val boundary = far.copy(remainingStops = 6, destinationDistanceMeters = 2_000.0)
        assertEquals(normal, normal.next(boundary, false, now))
        assertEquals(cruise, cruise.next(boundary, false, now))
    }

    @Test
    fun tenMinutesOfCruisingNeedFewerPollsFixesAndSingleRouteFeedRequests() {
        // Deterministic schedule, not a battery measurement: ideal on-time
        // fixes, immediately successful responses and one route in the family.
        fun simulate(cadence: TripMonitorCadence): List<Int> {
            var stopDue = 0L
            var busDue = 0L
            var polls = 0
            var fixes = 0
            var stopRequests = 0
            var busRequests = 0
            for (t in 0L until 600_000L step 1_000L) {
                val poll = t % cadence.pollMs == 0L
                val fix = t % cadence.locationMs == 0L
                if (poll) polls++
                if (fix) fixes++
                if (!poll && !fix) continue
                if (t >= stopDue) {
                    stopRequests++
                    stopDue = t + cadence.stopFeedMs
                }
                if (t >= busDue) {
                    busRequests++
                    busDue = t + cadence.busFeedMs
                }
            }
            return listOf(polls, fixes, stopRequests, busRequests)
        }

        assertEquals(listOf(40, 50, 25, 40), simulate(normal))
        assertEquals(listOf(20, 20, 10, 20), simulate(cruise))
    }
}
