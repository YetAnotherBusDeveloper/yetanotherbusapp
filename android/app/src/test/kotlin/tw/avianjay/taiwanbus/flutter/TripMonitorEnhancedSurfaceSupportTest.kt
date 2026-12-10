package tw.avianjay.taiwanbus.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TripMonitorEnhancedSurfaceSupportTest {
    private fun sampleSession(
        routeName: String = "307",
        boardingStopName: String? = "西門町",
        destinationStopName: String? = "板橋公車站",
    ): TrackingSession {
        return TrackingSession(
            provider = "tpe",
            routeKey = 307,
            routeId = "307",
            routeName = routeName,
            pathId = 0,
            pathName = "往板橋",
            appInForeground = false,
            backgroundLocationAlwaysGranted = true,
            initialLatitude = null,
            initialLongitude = null,
            boardingStopId = 101,
            boardingStopName = boardingStopName,
            destinationStopId = 202,
            destinationStopName = destinationStopName,
            stops = emptyList(),
        )
    }

    @Test
    fun resolveAccentColorMatchesPhaseSemantics() {
        val waiting = TrackingSnapshot(
            title = "307 • 往板橋",
            content = "公車還有 4 站",
            subText = "西門町",
            progressMax = 6,
            progressValue = 2,
            hasBoarded = false,
            boardingStopsAway = 4,
            boardingEtaText = "6分",
        )
        assertEquals(
            TripMonitorEnhancedSurfaceSupport.WAITING_ACCENT_COLOR,
            TripMonitorEnhancedSurfaceSupport.resolveAccentColor(waiting),
        )

        val imminent = waiting.copy(boardingStopsAway = 1, boardingEtaText = "進站中")
        assertEquals(
            TripMonitorEnhancedSurfaceSupport.IMMINENT_ACCENT_COLOR,
            TripMonitorEnhancedSurfaceSupport.resolveAccentColor(imminent),
        )

        val boarded = waiting.copy(hasBoarded = true, remainingStops = 3)
        assertEquals(
            TripMonitorEnhancedSurfaceSupport.BOARDED_ACCENT_COLOR,
            TripMonitorEnhancedSurfaceSupport.resolveAccentColor(boarded),
        )

        val passed = boarded.copy(passedDestinationByStops = 1)
        assertEquals(
            TripMonitorEnhancedSurfaceSupport.PASSED_ACCENT_COLOR,
            TripMonitorEnhancedSurfaceSupport.resolveAccentColor(passed),
        )
    }

    @Test
    fun hyperIslandStatusDistinguishesWaitingAndBoardedImminentText() {
        val waitingArriving = TrackingSnapshot(
            title = "307",
            content = "即將進站",
            subText = "西門町",
            progressMax = 5,
            progressValue = 5,
            hasBoarded = false,
            boardingStopsAway = 0,
            boardingEtaText = "進站中",
        )
        val waitingStatus = TripMonitorEnhancedSurfaceSupport.buildHyperIslandStatus(waitingArriving)
        assertTrue(waitingStatus.showImminentState)
        assertEquals("即將進站", waitingStatus.statusText)

        val boardedArriving = TrackingSnapshot(
            title = "307",
            content = "即將抵達",
            subText = "板橋公車站",
            progressMax = 5,
            progressValue = 5,
            hasBoarded = true,
            remainingStops = 0,
            shortCriticalText = "即將抵達",
        )
        val boardedStatus = TripMonitorEnhancedSurfaceSupport.buildHyperIslandStatus(boardedArriving)
        assertTrue(boardedStatus.showImminentState)
        assertEquals("即將抵達", boardedStatus.statusText)
    }

    @Test
    fun secondaryTextAndRouteDetailIncludePhaseLabel() {
        val session = sampleSession()
        val waiting = TrackingSnapshot(
            title = "307",
            content = "公車在臺北車站",
            subText = "往板橋",
            progressMax = 5,
            progressValue = 2,
            hasBoarded = false,
            boardingName = "西門町",
            boardingStopsAway = 3,
        )
        assertTrue(
            TripMonitorEnhancedSurfaceSupport.buildSecondarySurfaceText(session, waiting)
                .startsWith("等待上車"),
        )
        assertTrue(
            TripMonitorEnhancedSurfaceSupport.buildHyperIslandRouteDetail(session, waiting)
                ?.startsWith("等待上車") == true,
        )

        val boarded = waiting.copy(hasBoarded = true, destinationName = "板橋公車站")
        assertTrue(
            TripMonitorEnhancedSurfaceSupport.buildSecondarySurfaceText(session, boarded)
                .startsWith("已上車"),
        )
        assertTrue(
            TripMonitorEnhancedSurfaceSupport.buildHyperIslandRouteDetail(session, boarded)
                ?.startsWith("已上車") == true,
        )
    }

    @Test
    fun deriveProgressPercentClampsToValidRange() {
        val snapshot = TrackingSnapshot(
            title = "307",
            content = "搭乘中",
            subText = "往板橋",
            progressMax = 6,
            progressValue = 3,
            hasBoarded = true,
        )
        assertEquals(50, TripMonitorEnhancedSurfaceSupport.deriveProgressPercent(snapshot))
        assertFalse(
            TripMonitorEnhancedSurfaceSupport.buildHyperIslandStatus(snapshot).showImminentState,
        )
    }
}
