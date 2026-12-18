package tw.avianjay.taiwanbus.flutter

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.net.HttpURLConnection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class FavoriteWidgetRenderingTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    @Test
    fun failedStationIsNotReportedAsNoUpcomingBus() {
        // Blank provider fails locally, with no network request.
        val result = render(listOf(item("station")))
        val root = result.views.apply(context, FrameLayout(context))
        assertEquals("更新失敗", root.findViewById<TextView>(R.id.favorite_widget_item_eta).text.toString())
        assertEquals("無法取得班次，請重試", root.findViewById<TextView>(R.id.favorite_widget_item_stop).text.toString())
        assertEquals(View.VISIBLE, root.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertFalse(result.updateTimestamp)
    }

    @Test
    fun hiddenEntriesDoNotTriggerFailures() {
        val result = render(List(6) { item("route") } + item("station"))
        val root = result.views.apply(context, FrameLayout(context))
        assertEquals(6, root.findViewById<LinearLayout>(R.id.favorite_widget_items_container).childCount)
        assertEquals(View.GONE, root.findViewById<View>(R.id.favorite_widget_empty).visibility)
    }

    @Test
    fun malformedSuccessfulResponsesDoNotMasqueradeAsEmptyService() {
        val id = widget(station, boarding)
        for ((stationBody, routeBody) in listOf(
            "{}" to "{}",
            """{"sides":null}""" to """{"paths":null}""",
            """{"sides":{}}""" to """{"paths":false}""",
            """{"sides":[{}]}""" to """{"paths":[{"pathid":0}]}""",
        )) {
            val view = refresh(id, stationBody, routeBody)
            assertEquals("更新失敗", eta(view, 0))
            assertEquals("更新失敗", eta(view, 1))
            assertEquals(View.VISIBLE, view.findViewById<View>(R.id.favorite_widget_empty).visibility)
            assertEquals(previousUpdate, lastUpdate(id))
        }
    }

    @Test
    fun aFailedFetchKeepsThePreviousTimeAndDoesNotHideValidArrivals() {
        val id = widget(station, boarding)
        val stationOk = """{"sides":[{"routes":[{"eta":-1},{"eta":120}]}]}"""
        val routeOk = """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":0}]}]}"""
        val stationOnly = refresh(id, stationOk, "{}")
        assertEquals("2分", eta(stationOnly, 0))
        assertEquals("更新失敗", eta(stationOnly, 1))
        assertEquals(previousUpdate, lastUpdate(id))
        val routeOnly = refresh(id, "{}", routeOk)
        assertEquals("更新失敗", eta(routeOnly, 0))
        assertEquals("進站中", eta(routeOnly, 1))
        assertEquals(previousUpdate, lastUpdate(id))
        val recovered = refresh(id, stationOk, routeOk)
        assertEquals(View.GONE, recovered.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertNotEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    @Config(sdk = [28, 34])
    fun aMalformedStopIdCannotInventAnArrivalAtTheSavedStop() {
        // toLong() truncates 1.5 and saturates an overflowing Double at Long.MAX_VALUE.
        for ((raw, saved) in listOf("1.5" to 1, "1e100" to Int.MAX_VALUE)) {
            val id = widget(savedStop(saved))
            val bad = """{"paths":[{"pathid":0,"stops":[{"stopid":$raw,"eta":0}]}]}"""
            val failed = refresh(id, "", bad)
            assertEquals("更新失敗", eta(failed, 0))
            assertEquals(previousUpdate, lastUpdate(id))

            val valid = """{"paths":[{"pathid":0,"stops":[{"stopid":$saved,"eta":60}]}]}"""
            assertEquals("1分", eta(refresh(id, "", valid), 0))
            assertNotEquals(previousUpdate, lastUpdate(id))
        }
    }

    @Test
    @Config(sdk = [28, 34])
    fun aBrokenStopCannotOverwriteAnotherStopsEtaOrClaimASuccessfulRefresh() {
        val id = widget(boarding, savedStop(foldStopId(100100128221L)), savedStop(foldStopId("101-11009")))
        val view = refresh(
            id, "",
            """{"paths":[{"pathid":0,"stops":[
                {"stopid":1.0,"eta":120},{"stopid":100100128221,"eta":180},
                {"stopid":"101-11009","eta":240},{"stopid":1.5,"eta":0}
            ]}]}""",
        )
        assertEquals("2分", eta(view, 0))
        assertEquals("3分", eta(view, 1))
        assertEquals("4分", eta(view, 2))
        assertEquals(View.VISIBLE, view.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun aLaterStopWithoutAnIdDoesNotDiscardTheSavedStop() {
        val id = widget(boarding)
        val view = refresh(
            id,
            "{}",
            """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":120},{"eta":45}]}]}""",
        )
        assertEquals("2分", eta(view, 0))
        assertEquals(View.VISIBLE, view.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun malformedSiblingsKeepUsableStationAndBoardingArrivalsButNotACompleteTimestamp() {
        val id = widget(station, boarding, savedStop(2), savedStop(3))
        val stationBody = """
            {"sides":[null,{"routes":[null,{"eta":180},{"eta":60},false]},{}]}
        """.trimIndent()
        val routeBody = """
            {"paths":[{"stops":[]},{"pathid":0,"stops":[
                {"stopid":1,"eta":120},{"eta":5},null,{"stopid":2,"eta":0}
            ]},null]}
        """.trimIndent()
        val view = refresh(id, stationBody, routeBody)

        assertEquals("1分", eta(view, 0))
        assertEquals("2分", eta(view, 1))
        assertEquals("進站中", eta(view, 2))
        assertEquals("更新失敗", eta(view, 3))
        assertEquals(View.VISIBLE, view.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun unusableRowsAreDifferentFromNoScheduledArrivals() {
        val id = widget(station, boarding)
        val broken = refresh(
            id,
            """{"sides":[{"routes":[null,{},{"eta":"oops"}]}]}""",
            """{"paths":[{"pathid":0,"stops":[{},{"stopid":1,"eta":false}]}]}""",
        )
        assertEquals("更新失敗", eta(broken, 0))
        assertEquals("更新失敗", eta(broken, 1))
        assertEquals(previousUpdate, lastUpdate(id))

        val noService = refresh(
            id,
            """{"sides":[{"routes":[{"eta":null},{"eta":-1}]}]}""",
            """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":null,"message":"未發車"}]}]}""",
        )
        assertEquals("--", eta(noService, 0))
        assertEquals("未發車", eta(noService, 1))
        assertEquals(View.GONE, noService.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertNotEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun overflowingEstimatesDoNotWrapIntoArrivals() {
        for (raw in listOf("4294967296", "2147483648", "-2147483649")) {
            assertInvalidEstimate(raw)
        }
    }

    @Test
    fun fractionalEstimatesDoNotTruncateIntoArrivals() {
        for (raw in listOf("-0.5", "0.5", "59.9")) {
            assertInvalidEstimate(raw)
        }
    }

    private fun assertInvalidEstimate(raw: String) {
        val id = widget(station, boarding)
        val view = refresh(
            id,
            """{"sides":[{"routes":[{"eta":$raw}]}]}""",
            """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":$raw}]}]}""",
        )
        assertEquals("station ETA $raw", "更新失敗", eta(view, 0))
        assertEquals("boarding ETA $raw", "更新失敗", eta(view, 1))
        assertEquals("timestamp for ETA $raw", previousUpdate, lastUpdate(id))
    }

    @Test
    fun exactNumbersAndIntegerStringsStillUpdateBothWidgetEntries() {
        val id = widget(station, boarding)
        val view = refresh(
            id,
            """{"sides":[{"routes":[{"eta":60.0}]}]}""",
            """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":"0"}]}]}""",
        )
        assertEquals("1分", eta(view, 0))
        assertEquals("進站中", eta(view, 1))
        assertNotEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun explicitEmptyArraysAreSuccessfulNoServiceUpdates() {
        val id = widget(station, boarding)
        val view = refresh(id, """{"sides":[]}""", """{"paths":[]}""")
        assertEquals("--", eta(view, 0))
        assertEquals("--", eta(view, 1))
        assertEquals("目前沒有即將抵達班次", view.findViewById<TextView>(R.id.favorite_widget_item_stop).text.toString())
        assertEquals(View.GONE, view.findViewById<View>(R.id.favorite_widget_empty).visibility)
        assertNotEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun aLatePeriodicRefreshDoesNotReplaceANewerArrival() {
        val id = widget(boarding)
        var newerEta: String? = null
        // The Worker and the receiver both call updateWidgetsNow. Complete
        // the newer request while the older one is waiting for its response.
        val finalView = refresh(id, "", routeWithEta(480)) {
            newerEta = eta(refresh(id, "", routeWithEta(60)), 0)
        }
        assertEquals("1分", newerEta)
        assertEquals("1分", eta(finalView, 0))
    }

    @Test
    fun aLateSuccessCannotHideANewerFailedRefresh() {
        val id = widget(boarding)
        val finalView = refresh(id, "", routeWithEta(480)) {
            refresh(id, "", """{"error":"unavailable"}""")
        }
        assertEquals("更新失敗", eta(finalView, 0))
        assertEquals(previousUpdate, lastUpdate(id))
    }

    @Test
    fun aLateRefreshCannotRestoreTheTimestampOfADeletedWidget() {
        val id = widget(boarding)
        refresh(id, "", routeWithEta(480)) {
            FavoriteGroupWidgetProvider().onDeleted(context, intArrayOf(id))
        }
        assertFalse(preferences.contains("group_$id"))
        assertFalse(preferences.contains("last_updated_$id"))
    }

    @Test
    fun aChangedGroupDoesNotInheritTheOldGroupsUpdateTime() {
        val id = widget(boarding)
        refresh(id, "", routeWithEta(480)) {
            FavoriteGroupWidgetSupport.saveConfiguredGroup(context, id, "Other")
        }
        assertEquals("Other", FavoriteGroupWidgetSupport.loadConfiguredGroup(context, id))
        assertFalse(preferences.contains("last_updated_$id"))
    }

    @Test
    fun independentWidgetsCanBothFinish() {
        val first = widget(boarding)
        val second = widget(boarding)
        val firstView = refresh(first, "", routeWithEta(480)) {
            refresh(second, "", routeWithEta(60))
        }
        assertEquals("8分", eta(firstView, 0))
        assertEquals("1分", eta(manager.getViewFor(second), 0))
        assertNotEquals(previousUpdate, lastUpdate(first))
        assertNotEquals(previousUpdate, lastUpdate(second))
    }

    private fun routeWithEta(seconds: Int) =
        """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":$seconds}]}]}"""

    private val station = """{"type":"station","provider":"txg","stationId":"abc"}"""
    private val boarding = savedStop(1)
    private fun savedStop(id: Int) =
        """{"type":"boarding","routeKey":73,"routeId":"73","pathId":0,"stopId":$id}"""
    private val previousUpdate = 1_500_000_000_000L
    private val manager get() = shadowOf(AppWidgetManager.getInstance(context))
    private val preferences get() = context.getSharedPreferences("favorite_group_widget", Context.MODE_PRIVATE)

    private fun widget(vararg items: String): Int {
        // Bind an inert host so only the explicit refresh issues requests.
        val id = manager.createWidget(AppWidgetProvider::class.java, R.layout.favorite_group_widget)
        FavoriteGroupWidgetSupport.saveConfiguredGroup(context, id, "Test")
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
            .putString("flutter.favorite_groups", """{"Test":[${items.joinToString()}]}""")
            .apply()
        preferences.edit().putLong("last_updated_$id", previousUpdate).apply()
        return id
    }

    private fun lastUpdate(id: Int) = preferences.getLong("last_updated_$id", 0)

    private fun refresh(
        id: Int,
        stationBody: String,
        routeBody: String,
        beforeReply: () -> Unit = {},
    ): View {
        FavoriteGroupWidgetSupport.updateWidgetsNow(context, intArrayOf(id)) { url ->
            val body = when (url.path) {
                "/api/v1/stations/abc/passby" -> stationBody
                "/api/v1/routes/73/realtime" -> routeBody
                else -> error("Unexpected request: $url")
            }
            beforeReply()
            object : HttpURLConnection(url) {
                override fun connect() {}
                override fun disconnect() {}
                override fun usingProxy() = false
                override fun getResponseCode() = 200
                override fun getInputStream() = body.byteInputStream()
            }
        }
        return manager.getViewFor(id)
    }

    private fun eta(view: View, index: Int) =
        view.findViewById<LinearLayout>(R.id.favorite_widget_items_container).getChildAt(index)
            .findViewById<TextView>(R.id.favorite_widget_item_eta).text.toString()

    private fun render(items: List<FavoriteWidgetItem>): WidgetRenderResult =
        FavoriteGroupWidgetSupport.buildContentRemoteViews(context, 1, "Test", items) {
            error("No network request expected")
        }

    private fun item(type: String) = FavoriteWidgetItem(
        type = type, provider = "", routeKey = 1, pathId = 0, stopId = 1, launchStopId = 1L,
        routeId = null, routeName = "Test route", routeDescription = null,
        stopName = "Test stop", stationId = "test", stationName = "Test station",
        destinationPathId = null, launchDestinationStopId = null, destinationStopName = null,
    )
}
