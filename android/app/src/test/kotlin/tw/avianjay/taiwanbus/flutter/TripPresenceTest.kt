package tw.avianjay.taiwanbus.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TripPresenceTest {
    @Test
    fun aRideNotYetBoardedIsWaitingOnItsOwnRoute() {
        val presence = tripPresenceOf(session(), snapshot(hasBoarded = false, remainingStops = 3))

        assertEquals(TripPresencePhase.WAITING, presence.phase)
        assertNull("stops left mean nothing before boarding", presence.remainingStops)
        assertEquals("300", presence.routeName)
        assertEquals("txg", presence.provider)
        assertTrue(presence.isActive)
    }

    @Test
    fun aBoardedRideTellsTheStopsLeft() {
        val presence = tripPresenceOf(session(), snapshot(hasBoarded = true, remainingStops = 3))

        assertEquals(
            TripPresence(TripPresencePhase.BOARDED, remainingStops = 3, routeName = "300", provider = "txg"),
            presence,
        )
        assertTrue(presence.isActive)
    }

    @Test
    fun aBoardedRideWithNowhereToGetOffHasNoCount() {
        val presence = tripPresenceOf(session(), snapshot(hasBoarded = true, remainingStops = null))

        assertEquals(TripPresencePhase.BOARDED, presence.phase)
        assertNull(presence.remainingStops)
    }

    @Test
    fun aRideWhosePositionIsUnknownHasNoCount() {
        // The notification falls back to the whole journey from the boarding stop.
        val presence = tripPresenceOf(
            session(),
            snapshot(hasBoarded = true, remainingStops = null, shownRemainingStops = 3),
        )

        assertEquals(TripPresencePhase.BOARDED, presence.phase)
        assertNull(presence.remainingStops)
    }

    @Test
    fun aCountBelowZeroIsAtTheDestination() {
        val presence = tripPresenceOf(session(), snapshot(hasBoarded = true, remainingStops = -2))

        assertEquals(0, presence.remainingStops)
    }

    @Test
    fun aRiderToldTheyMissedTheirStopIsOvershotByTheStopsPassed() {
        val presence = tripPresenceOf(
            session(),
            snapshot(hasBoarded = true, remainingStops = 0, passedStops = 2, routeValid = true),
            overshot = true,
        )

        assertEquals(
            TripPresence(TripPresencePhase.OVERSHOT, routeName = "300", provider = "txg", passedStops = 2),
            presence,
        )
        assertTrue(presence.isActive)
    }

    @Test
    fun anOvershootIsToldOnlyOnceTheMonitorHasToldTheRider() {
        val pastIt = snapshot(hasBoarded = true, remainingStops = 0, passedStops = 1, routeValid = true)

        assertEquals(
            "past it, not yet sure enough to say",
            TripPresence(TripPresencePhase.BOARDED, remainingStops = 0, routeName = "300", provider = "txg"),
            tripPresenceOf(session(), pastIt),
        )
    }

    @Test
    fun anOvershootShortOfTheNextStopOrOffTheRouteHasNoCount() {
        val shortOfIt = snapshot(hasBoarded = true, remainingStops = 0, passedStops = null, routeValid = true)
        val offTheRoute = snapshot(hasBoarded = true, remainingStops = 0, passedStops = 2, routeValid = false)

        for (snapshot in listOf(shortOfIt, offTheRoute)) {
            val presence = tripPresenceOf(session(), snapshot, overshot = true)
            assertEquals(TripPresencePhase.OVERSHOT, presence.phase)
            assertNull(presence.passedStops)
        }
    }

    @Test
    fun idleIsNoTrip() {
        assertFalse(TripPresence.IDLE.isActive)
        assertEquals(
            mapOf(
                "phase" to "idle", "remainingStops" to null, "routeName" to null, "provider" to null,
                "passedStops" to null,
            ),
            TripPresence.IDLE.toEvent(),
        )
    }

    @Test
    fun theEventCarriesWhatDartReads() {
        assertEquals(
            mapOf(
                "phase" to "boarded", "remainingStops" to 2, "routeName" to "300", "provider" to "txg",
                "passedStops" to null,
            ),
            TripPresence(TripPresencePhase.BOARDED, remainingStops = 2, routeName = "300", provider = "txg")
                .toEvent(),
        )
        assertEquals(
            mapOf(
                "phase" to "overshot", "remainingStops" to null, "routeName" to "300", "provider" to "txg",
                "passedStops" to 3,
            ),
            TripPresence(TripPresencePhase.OVERSHOT, routeName = "300", provider = "txg", passedStops = 3)
                .toEvent(),
        )
        assertEquals(
            listOf("idle", "waiting", "boarded", "overshot"),
            TripPresencePhase.entries.map { it.wireName },
        )
    }

    private fun session() = TrackingSession(
        provider = "txg", routeKey = 300, routeId = "TXG300", routeName = "300",
        pathId = 0, pathName = "去程", appInForeground = false,
        backgroundLocationAlwaysGranted = true,
        initialLatitude = null, initialLongitude = null,
        boardingStopId = 1, boardingStopName = "一站",
        destinationStopId = 4, destinationStopName = "四站",
        stops = listOf(TrackingStop(1, "一站", 1, 24.1, 120.6)),
    )

    /** [remainingStops] as measured, and as the notification shows it unless it says otherwise. */
    private fun snapshot(
        hasBoarded: Boolean,
        remainingStops: Int?,
        shownRemainingStops: Int? = remainingStops,
        passedStops: Int? = null,
        routeValid: Boolean = false,
    ) = TrackingSnapshot(
        title = "",
        content = "",
        subText = "",
        progressMax = null,
        progressValue = null,
        hasBoarded = hasBoarded,
        remainingStops = shownRemainingStops,
        measuredRemainingStops = remainingStops,
        passedDestinationByStops = passedStops,
        hasRouteValidProgress = routeValid,
    )
}
