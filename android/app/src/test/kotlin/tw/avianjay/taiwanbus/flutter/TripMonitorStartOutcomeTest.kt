package tw.avianjay.taiwanbus.flutter

import android.app.Application
import android.app.Service
import android.content.Intent
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.util.ReflectionHelpers

/**
 * A remote trip request (PR #136) is reported as started only when the
 * monitor took up that very trip, and never takes the place of a trip the
 * rider is on unless they agreed to give up that one.
 */
@RunWith(RobolectricTestRunner::class)
@Config(
    sdk = [34],
    application = Application::class,
    shadows = [RecordingTripServiceShadow::class],
)
class TripMonitorStartOutcomeTest {
    private lateinit var controller: ServiceController<RouteTripMonitorService>
    private lateinit var service: RouteTripMonitorService
    private lateinit var shadow: RecordingTripServiceShadow
    private val outcomes = mutableMapOf<String, TripStartOutcome>()
    private var nextToken = 0

    @Before
    fun setUp() {
        controller = Robolectric.buildService(RouteTripMonitorService::class.java).create()
        service = controller.get()
        shadow = Shadow.extract(service)
        service.fetchBackendJsonText = { null }
    }

    @After
    fun tearDown() {
        service.onStartCommand(stopIntent(), 0, 99)
        controller.destroy()
    }

    @Test
    fun aStartHeldOffByAPauseIsReportedAsPausedNotStarted() {
        val trip = trip(routeKey = 1, board = 1, destination = 3)
        AppRuntimeStateStore.savePausedTripMonitor(service, parse(trip), "user")

        // The screen sends the trip without a setting-up of its own, as the
        // remote request did before: the pause the rider made holds it off.
        val token = deliverChecked(trip, startId = 1)

        assertEquals(TripStartOutcome.PAUSED, outcomes[token]?.status)
        assertNull(trackedSession())
        assertTrue(shadow.isStoppedBySelf)
    }

    @Test
    fun aTripSetUpAfreshIsStartedAndNamedByItsSettingUp() {
        val trip = trip(routeKey = 1, board = 1, destination = 3)
        AppRuntimeStateStore.savePausedTripMonitor(service, parse(trip), "user")

        val token = deliverChecked(trip + mapOf("tripSessionId" to "remote-1"), startId = 1)

        val outcome = outcomes[token]!!
        assertEquals(TripStartOutcome.STARTED, outcome.status)
        assertEquals("remote-1", outcome.tripSessionId)
        assertEquals("remote-1", trackedSession()?.tripSessionId)
    }

    @Test
    fun aGuardedStartLeavesTheTripBeingTrackedAlone() {
        service.onStartCommand(startIntent(trip(routeKey = 1, board = 1, destination = 3) + mapOf("tripSessionId" to "a")), 0, 1)
        val tracked = RouteTripMonitorService.activeTrip(service)!!
        assertEquals("a", tracked.tripSessionId)
        assertEquals(3L, tracked.toMap()["destinationStopId"])

        val token = deliverChecked(
            trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "b"),
            startId = 2,
            guard = true,
        )

        val outcome = outcomes[token]!!
        assertEquals(TripStartOutcome.ACTIVE_TRIP, outcome.status)
        assertEquals(tracked.key, outcome.activeTrip?.key)
        assertEquals("the rider's trip is still the one tracked", "a", trackedSession()?.tripSessionId)
        assertEquals(1, trackedSession()?.routeKey)
        assertFalse(shadow.isStoppedBySelf)
    }

    @Test
    fun aGuardedStartReplacesOnlyTheTripTheRiderAgreedToGiveUp() {
        service.onStartCommand(startIntent(trip(routeKey = 1, board = 1, destination = 3) + mapOf("tripSessionId" to "a")), 0, 1)
        val shown = RouteTripMonitorService.activeTrip(service)!!
        // Another trip took its place after the rider was asked.
        service.onStartCommand(startIntent(trip(routeKey = 3, board = 1, destination = 2) + mapOf("tripSessionId" to "c")), 0, 2)

        val stale = deliverChecked(
            trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "b"),
            startId = 3,
            guard = true,
            replaceTripKey = shown.key,
        )
        assertEquals(TripStartOutcome.ACTIVE_TRIP, outcomes[stale]?.status)
        assertEquals("c", trackedSession()?.tripSessionId)

        val current = RouteTripMonitorService.activeTrip(service)!!
        val agreed = deliverChecked(
            trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "b"),
            startId = 4,
            guard = true,
            replaceTripKey = current.key,
        )
        assertEquals(TripStartOutcome.STARTED, outcomes[agreed]?.status)
        assertEquals("b", outcomes[agreed]?.tripSessionId)
        assertEquals(2, trackedSession()?.routeKey)
    }

    @Test
    fun replacementConsentExpiresWhenTheRiderChangesDestinationOnTheSameBus() {
        val first = trip(routeKey = 1, board = 1, destination = 3) + mapOf("tripSessionId" to "first")
        val shown = deliverChecked(first, startId = 1)
        val original = RouteTripMonitorService.activeTrip(service)!!
        assertEquals(original.key, outcomes[shown]?.tripKey)
        // A destination edit keeps the detector (and the physical ride) alive.
        val edited = trip(routeKey = 1, board = 1, destination = 2) + mapOf("tripSessionId" to "edited")
        service.onStartCommand(startIntent(edited), 0, 2)
        val current = RouteTripMonitorService.activeTrip(service)!!
        val incoming = trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "remote")
        val stale = deliverChecked(incoming, startId = 3, guard = true, replaceTripKey = original.key)
        assertEquals(TripStartOutcome.ACTIVE_TRIP, outcomes[stale]?.status)
        assertEquals("edited", trackedSession()?.tripSessionId)
        assertEquals(2, trackedSession()?.destinationStopId)
        assertEquals(current.key, outcomes[stale]?.activeTrip?.key)
        val accepted = deliverChecked(incoming, startId = 4, guard = true, replaceTripKey = current.key)
        assertEquals(TripStartOutcome.STARTED, outcomes[accepted]?.status)
        assertEquals("remote", trackedSession()?.tripSessionId)
    }

    @Test
    fun aLateStopOnlyReleasesItsOwnSetupAndDoesNotClearANewerDestination() {
        val original = trip(routeKey = 1, board = 1, destination = 3) + mapOf("tripSessionId" to "rider")
        val token = deliverChecked(original, startId = 1)
        val firstKey = outcomes.getValue(token).tripKey!!
        service.onStartCommand(startIntent(original), 0, 2)
        assertEquals(firstKey, service.currentActiveTrip()?.key)

        // Clearing a destination does not necessarily issue a new tripSessionId.
        val cleared = trip(routeKey = 1, board = 1, destination = null) + mapOf("tripSessionId" to "rider")
        service.onStartCommand(startIntent(cleared), 0, 3)
        val currentKey = service.currentActiveTrip()!!.key
        RouteTripMonitorService.stopIfCurrent(firstKey)
        assertEquals(currentKey, service.currentActiveTrip()?.key)
        assertFalse(shadow.isStoppedBySelf)
        RouteTripMonitorService.stopIfCurrent(currentKey)
        assertNull(service.currentActiveTrip())
        assertTrue(shadow.isStoppedBySelf)
    }

    @Test
    fun theSameTripSetUpAgainIsNotAConflict() {
        val trip = trip(routeKey = 1, board = 1, destination = 3)
        service.onStartCommand(startIntent(trip + mapOf("tripSessionId" to "a")), 0, 1)
        val original = service.currentActiveTrip()!!.key

        val token = deliverChecked(trip + mapOf("tripSessionId" to "again"), startId = 2, guard = true)

        assertEquals(TripStartOutcome.STARTED, outcomes[token]?.status)
        assertEquals("again", outcomes[token]?.tripSessionId)
        assertFalse(original == service.currentActiveTrip()?.key)
    }

    @Test
    fun aRidePausedOnBoardForADestinationIsProtected() {
        val onBoard = parse(trip(routeKey = 1, board = 1, destination = null))
        AppRuntimeStateStore.savePausedTripMonitor(service, onBoard, PAUSE_REASON_BOARDED_NO_DESTINATION)
        val active = RouteTripMonitorService.activeTrip(service)!!
        assertTrue(active.awaitingDestination)
        assertEquals("路線1", active.routeName)

        val token = deliverChecked(
            trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "b"),
            startId = 1,
            guard = true,
        )

        assertEquals(TripStartOutcome.ACTIVE_TRIP, outcomes[token]?.status)
        assertNull(trackedSession())
        assertTrue("promoted only for this start, then let go", shadow.isStoppedBySelf)
        assertNotNull("the ride stays paused, to be picked up again", AppRuntimeStateStore.loadPausedTripMonitor(service))
        // An hour on, it is no longer a ride to pick up.
        assertNull(
            RouteTripMonitorService.activeTrip(service, System.currentTimeMillis() + TimeUnit.MINUTES.toMillis(61)),
        )
    }

    @Test
    fun replacingARidePausedOnBoardLetsItsPauseGo() {
        val onBoard = parse(trip(routeKey = 1, board = 1, destination = null))
        AppRuntimeStateStore.savePausedTripMonitor(service, onBoard, PAUSE_REASON_BOARDED_NO_DESTINATION)
        val shown = RouteTripMonitorService.activeTrip(service)!!
        assertTrue(shown.awaitingDestination)

        val token = deliverChecked(
            trip(routeKey = 2, board = 1, destination = 2) + mapOf("tripSessionId" to "b"),
            startId = 1,
            guard = true,
            replaceTripKey = shown.key,
        )

        assertEquals(TripStartOutcome.STARTED, outcomes[token]?.status)
        assertEquals(2, trackedSession()?.routeKey)
        assertNull(
            "the ride given up is not kept paused",
            AppRuntimeStateStore.loadPausedTripMonitor(service),
        )
        // The new trip lost, as with the process: the ride given up does not
        // come back as the trip later requests are held against.
        ReflectionHelpers.setField(service, "session", null)
        assertNull(RouteTripMonitorService.activeTrip(service))
    }

    @Test
    fun aRefusedPromotionIsAFailureWithItsReason() {
        shadow.promotionFailure = SecurityException("location revoked")
        val denied = deliverChecked(trip(routeKey = 1, board = 1, destination = 3), startId = 1)
        assertEquals(TripStartOutcome.FAILED, outcomes[denied]?.status)
        assertEquals(TripStartOutcome.REASON_PERMISSION_REQUIRED, outcomes[denied]?.reason)

        shadow.promotionFailure = IllegalStateException("background")
        val refused = deliverChecked(trip(routeKey = 1, board = 1, destination = 3), startId = 2)
        assertEquals(TripStartOutcome.FAILED, outcomes[refused]?.status)
        assertEquals(TripStartOutcome.REASON_OTHER, outcomes[refused]?.reason)
        assertNull(trackedSession())
    }

    @Test
    fun anOutcomeIsToldOnceAndNotAfterItWasAbandoned() {
        val token = deliverChecked(trip(routeKey = 1, board = 1, destination = 3), startId = 1)
        assertEquals(TripStartOutcome.STARTED, outcomes.remove(token)?.status)
        // A second delivery of the same token has no one waiting for it.
        service.onStartCommand(startIntent(trip(routeKey = 1, board = 1, destination = 3)).putExtra("start_token", token), 0, 2)
        assertNull(outcomes[token])

        val app = RuntimeEnvironment.getApplication()
        RouteTripMonitorService.startChecked(app, trip(routeKey = 1, board = 1, destination = 3), "late", false, null) {
            outcomes["late"] = it
        }
        RouteTripMonitorService.abandonStartOutcome("late")
        service.onStartCommand(shadowOf(app).nextStartedService, 0, 3)
        assertNull(outcomes["late"])
    }

    /** Sends a checked start the way the app does, and delivers it to the service. */
    private fun deliverChecked(
        payload: Map<String, Any?>,
        startId: Int,
        guard: Boolean = false,
        replaceTripKey: String? = null,
    ): String {
        val app = RuntimeEnvironment.getApplication()
        val token = "token-${nextToken++}"
        RouteTripMonitorService.startChecked(app, payload, token, guard, replaceTripKey) { outcomes[token] = it }
        val sent = shadowOf(app).nextStartedService
        assertNotNull("the start is sent as a foreground service start", sent)
        service.onStartCommand(sent, 0, startId)
        return token
    }

    private fun trackedSession(): TrackingSession? = ReflectionHelpers.getField(service, "session")

    private fun parse(payload: Map<String, Any?>): TrackingSession =
        RouteTripMonitorService.parseSessionPayload(payload)!!

    private fun startIntent(payload: Map<String, Any?>) =
        Intent(service, RouteTripMonitorService::class.java)
            .setAction("tw.avianjay.taiwanbus.flutter.action.START_OR_UPDATE_TRIP_MONITOR")
            .putExtra("session_json", JSONObject(payload).toString())

    private fun stopIntent() =
        Intent(service, RouteTripMonitorService::class.java)
            .setAction("tw.avianjay.taiwanbus.flutter.action.STOP_TRIP_MONITOR")

    private fun trip(routeKey: Int, board: Int, destination: Int?): Map<String, Any?> = mapOf(
        "provider" to "txg",
        "routeKey" to routeKey,
        "routeName" to "路線$routeKey",
        "pathId" to 0,
        "appInForeground" to true,
        "backgroundLocationAlwaysGranted" to false,
        "boardingStopId" to board,
        "boardingStopName" to "${board}站",
        "destinationStopId" to destination,
        "destinationStopName" to destination?.let { "${it}站" },
        "stops" to (1..3).map { index ->
            mapOf(
                "stopId" to index,
                "stopName" to "${index}站",
                "sequence" to index,
                "lat" to 24.1 + index * 0.0045,
                "lon" to 120.6,
            )
        },
    )
}
