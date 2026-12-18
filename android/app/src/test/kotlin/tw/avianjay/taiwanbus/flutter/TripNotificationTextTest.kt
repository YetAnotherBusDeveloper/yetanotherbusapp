package tw.avianjay.taiwanbus.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class TripNotificationTextTest {
    @Test
    fun waitingTripStatusDoesNotUseApproximateTimePrefix() {
        val stop = "榮總/東海大學(專用道)"

        for (status in listOf("進站中", "即將進站", "未發車", "末班已過", "--")) {
            assertEquals("$stop · $status", buildWaitingTripContent(stop, status, hasDestination = true))
            assertEquals("$stop · $status", buildWaitingTripContent(stop, status, hasDestination = false))
        }
    }

    @Test
    fun waitingTripMinuteEstimatesKeepApproximateTimePrefix() {
        val stop = "榮總/東海大學(專用道)"

        assertEquals("公車到 $stop 約 2 分", buildWaitingTripContent(stop, "2 分", hasDestination = true))
        assertEquals("$stop 約 12 分", buildWaitingTripContent(stop, "12 分", hasDestination = false))
    }

    @Test
    fun onboardSubTextOmitsCurrentStopEta() {
        val subText = buildOnboardTripSubText("目前站")

        assertEquals("已上車 · 最近站牌 目前站", subText)
        assertFalse(subText.contains("3 分"))
    }
}
