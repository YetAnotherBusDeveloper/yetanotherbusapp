package tw.avianjay.taiwanbus.flutter

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ProviderInfo
import android.content.pm.ServiceInfo
import android.database.Cursor
import android.location.Location
import android.net.Uri
import android.os.Bundle
import android.os.Looper
import org.json.JSONObject
import android.os.SystemClock
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.TaskCompletionSource
import com.google.android.gms.tasks.Tasks
import java.lang.reflect.Proxy
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowBuild
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.shadows.ShadowSystemProperties
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.android.controller.ServiceController
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowService
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
@Config(
    sdk = [28, 34],
    application = Application::class,
    shadows = [RecordingTripServiceShadow::class],
)
class RouteTripMonitorServiceTest {
    private lateinit var controller: ServiceController<RouteTripMonitorService>
    private lateinit var service: RouteTripMonitorService
    private lateinit var shadow: RecordingTripServiceShadow

    @Volatile
    private var backend: (String) -> String? = { null }

    @Before
    fun setUp() {
        controller = Robolectric.buildService(RouteTripMonitorService::class.java).create()
        service = controller.get()
        shadow = Shadow.extract(service)
        // No test reaches the real backend; each one says what it answers.
        service.fetchBackendJsonText = { path -> backend(path) }
    }

    @After
    fun tearDown() {
        RouteTripMonitorService.tripPresenceListener = null
        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 99)
        controller.destroy()
        assertTrue(ioExecutor().awaitTermination(5, TimeUnit.SECONDS))
    }

    @Test
    fun creationDoesNotInitializeLocationOrPromoteControlCommands() {
        assertNull(ReflectionHelpers.getField<Any?>(service, "fusedLocationClient"))
        assertEquals(0, shadow.promotionAttempts)

        assertEquals(
            Service.START_NOT_STICKY,
            service.onStartCommand(command("SET_TRIP_MONITOR_APP_FOREGROUND"), 0, 1),
        )
        assertEquals(0, shadow.promotionAttempts)
        assertTrue(shadow.isStoppedBySelf)
    }

    @Test
    fun validStartPromotesBeforeSessionAndLocationInitialization() {
        assertEquals(Service.START_STICKY, service.onStartCommand(startIntent(), 0, 1))

        assertEquals(1, shadow.promotionAttempts)
        assertNull(shadow.sessionAtPromotion)
        assertNull(shadow.locationClientAtPromotion)
        val notification = shadow.startupNotification!!
        assertEquals("正在啟動乘車提醒…", notification.extras.getString(Notification.EXTRA_TEXT))
        assertEquals("trip_monitor_tracking_v2", notification.channelId)
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertNotNull(
            service.getSystemService(NotificationManager::class.java)
                .getNotificationChannel(notification.channelId),
        )
        if (android.os.Build.VERSION.SDK_INT >= 29) {
            assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION, service.foregroundServiceType)
        }
        assertNotNull(ReflectionHelpers.getField<Any?>(service, "session"))
        assertFalse(shadow.isStoppedBySelf)
    }

    @Test
    fun invalidAndMissingPayloadsPromoteThenStopWithoutLocationInitialization() {
        for (payload in listOf(null, "not-json", "{}", "{\"stops\":[]}")) {
            val intent = command("START_OR_UPDATE_TRIP_MONITOR")
            payload?.let { intent.putExtra("session_json", it) }
            val attemptsBefore = shadow.promotionAttempts

            assertEquals(Service.START_NOT_STICKY, service.onStartCommand(intent, 0, 1))
            assertEquals(attemptsBefore + 1, shadow.promotionAttempts)
            assertStoppedWithoutNotification()
            assertNull(ReflectionHelpers.getField<Any?>(service, "fusedLocationClient"))
        }
    }

    @Test
    fun resumingWithNoTripStopsOnlyUpToItsOwnStart() {
        // "Resume" is sent with startService() and, straight after it, the
        // trip with startForegroundService(). Delivered first, "resume" finds
        // no trip. Stopping outright would take the trip's start with it
        // before startForeground(), and the app with it.
        assertEquals(
            Service.START_NOT_STICKY,
            service.onStartCommand(command("RESUME_TRIP_MONITOR"), 0, 1),
        )

        assertEquals(0, shadow.unconditionalStops)
        assertTrue(shadow.isStoppedBySelf)
        assertEquals(1, shadow.stopSelfId)
    }

    @Test
    fun stoppingGoesByTheLatestStartDelivered() {
        service.onStartCommand(startIntent(), 0, 1)
        service.onStartCommand(command("SET_TRIP_MONITOR_APP_FOREGROUND"), 0, 2)
        assertFalse(shadow.isStoppedBySelf)

        // Stopped by the monitor itself — arrival, a missed stop — rather
        // than by a command: a start sent since is not delivered yet.
        ReflectionHelpers.callInstanceMethod<Any?>(
            service,
            "stopTracking",
            ReflectionHelpers.ClassParameter.from(Boolean::class.javaPrimitiveType, true),
        )

        assertEquals(0, shadow.unconditionalStops)
        assertEquals(2, shadow.stopSelfId)
    }

    @Test
    fun permissionRevocationStopsTrackingWithoutForgettingAnArrival() {
        fun stopIntent(preservePause: Boolean): Intent {
            RouteTripMonitorService.stop(service, preservePause = preservePause)
            return shadowOf(service.application).nextStartedService
        }
        service.onStartCommand(startIntent(), 0, 1)
        service.onStartCommand(stopIntent(preservePause = true), 0, 2)
        assertStoppedWithoutNotification()
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))

        // The service can pause before the screen receives its pause reply.
        service.onStartCommand(startIntent(), 0, 3)
        service.onStartCommand(command("PAUSE_TRIP_MONITOR").putExtra("pause_reason", "arrived"), 0, 4)
        val saved = AppRuntimeStateStore.loadPausedTripMonitor(service)
        assertNotNull(saved)
        service.onStartCommand(stopIntent(preservePause = true), 0, 5)
        assertEquals(saved, AppRuntimeStateStore.loadPausedTripMonitor(service))
        service.onStartCommand(startIntent(), 0, 6)
        assertStoppedWithoutNotification()

        // Explicit opt-out retains its existing behavior.
        service.onStartCommand(stopIntent(preservePause = false), 0, 7)
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
    }

    @Test
    fun aPauseFromTheDayBeforeDoesNotHoldOffTheSameTrip() {
        val session = RouteTripMonitorService.parseSessionPayload(sessionPayload())!!
        AppRuntimeStateStore.savePausedTripMonitor(service, session, "arrived")
        val pausedAt = AppRuntimeStateStore.loadPausedTripMonitor(service)!!.pausedAtMs
        assertTrue(
            "the same evening it still holds",
            AppRuntimeStateStore.isTripMonitorPausedFor(service, session, pausedAt + TimeUnit.HOURS.toMillis(11)),
        )
        assertFalse(
            "the next morning it is a new day's trip",
            AppRuntimeStateStore.isTripMonitorPausedFor(service, session, pausedAt + TimeUnit.HOURS.toMillis(13)),
        )

        service.getSharedPreferences("app_runtime_state", Context.MODE_PRIVATE).edit()
            .putLong("trip_monitor_paused_at_ms", System.currentTimeMillis() - TimeUnit.HOURS.toMillis(24))
            .commit()
        assertEquals(Service.START_STICKY, service.onStartCommand(startIntent(), 0, 1))
        assertNotNull("yesterday's arrival does not stop today's trip", ReflectionHelpers.getField<Any?>(service, "session"))
        assertFalse(shadow.isStoppedBySelf)
    }

    @Test
    fun theSameTripSetUpAgainTheSameDayIsNotHeldOffByTheOneThatEnded() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        fun setUp(id: String) = trip + mapOf("tripSessionId" to id)
        fun tracking() = ReflectionHelpers.getField<Any?>(service, "session") != null
        fun arrive() = service.onStartCommand(command("PAUSE_TRIP_MONITOR").putExtra("pause_reason", "arrived"), 0, 0)

        service.onStartCommand(startIntent(setUp("morning")), 0, 1)
        assertTrue(tracking())
        arrive()
        assertFalse(tracking())
        assertEquals("morning", AppRuntimeStateStore.loadPausedTripMonitor(service)?.tripSessionId)

        // The route screen the trip was set up on, still open, sends it again:
        // it is the trip that ended, and stays ended.
        service.onStartCommand(startIntent(setUp("morning")), 0, 2)
        assertFalse(tracking())
        // Opened again on those stops without the rider choosing anything,
        // the screen sends the trip without saying it set it up: that is the
        // trip that ended too.
        service.onStartCommand(startIntent(trip), 0, 3)
        assertFalse(tracking())

        // An hour later the rider sets the same trip up again.
        service.onStartCommand(startIntent(setUp("noon")), 0, 4)
        assertTrue("a trip set up afresh is watched", tracking())
        assertNull("and the ended trip's pause is gone", AppRuntimeStateStore.loadPausedTripMonitor(service))
        // The screen opened again on it now picks this trip up, not the old pause.
        service.onStartCommand(startIntent(trip), 0, 5)
        assertTrue(tracking())

        // The second ride ends too — still the ride set up at noon, whichever
        // screen sent it last — and a third is set up after it.
        arrive()
        assertEquals("noon", AppRuntimeStateStore.loadPausedTripMonitor(service)?.tripSessionId)
        service.onStartCommand(startIntent(setUp("noon")), 0, 6)
        assertFalse(tracking())
        service.onStartCommand(startIntent(setUp("evening")), 0, 7)
        assertTrue(tracking())
    }

    @Test
    fun aPauseFromBeforeTripsWereToldApartHoldsOffOnlyATripTheScreenDidNotSetUp() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        // Saved by the version before, with nothing to say which setting-up it was.
        AppRuntimeStateStore.savePausedTripMonitor(service, RouteTripMonitorService.parseSessionPayload(trip)!!, "arrived")
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service)?.tripSessionId)
        assertTrue(AppRuntimeStateStore.isTripMonitorPausedFor(service, RouteTripMonitorService.parseSessionPayload(trip)!!))
        val setUp = RouteTripMonitorService.parseSessionPayload(trip + mapOf("tripSessionId" to "after-update"))!!
        assertFalse(AppRuntimeStateStore.isTripMonitorPausedFor(service, setUp))
    }

    @Test
    fun pausedSessionPromotesBeforeCheckingPauseAndThenStops() {
        val session = RouteTripMonitorService.parseSessionPayload(sessionPayload())!!
        AppRuntimeStateStore.savePausedTripMonitor(service, session, "user")

        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(startIntent(), 0, 1))
        assertEquals(1, shadow.promotionAttempts)
        assertNull(shadow.sessionAtPromotion)
        assertStoppedWithoutNotification()
        assertTrue(AppRuntimeStateStore.isTripMonitorPausedFor(service, session))
    }

    @Test
    fun stickyRestartPromotesThenStopsWithoutSession() {
        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(null, 0, 1))
        assertEquals(1, shadow.promotionAttempts)
        assertStoppedWithoutNotification()
    }

    @Test
    fun rejectedPromotionStopsBeforeSessionOrLocationWork() {
        for (failure in listOf(SecurityException("location revoked"), IllegalStateException("background"))) {
            shadow.promotionFailure = failure
            val attemptsBefore = shadow.promotionAttempts

            assertEquals(Service.START_NOT_STICKY, service.onStartCommand(startIntent(), 0, 1))
            assertEquals(attemptsBefore + 1, shadow.promotionAttempts)
            assertNull(ReflectionHelpers.getField<Any?>(service, "session"))
            assertNull(ReflectionHelpers.getField<Any?>(service, "fusedLocationClient"))
            assertStoppedWithoutNotification()
        }
    }

    @Test
    fun updateKeepsForegroundAndQueuedStartAfterStopPromotesAgain() {
        service.onStartCommand(startIntent(), 0, 1)
        service.onStartCommand(startIntent(), 0, 2)
        assertEquals(1, shadow.promotionAttempts)

        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
        assertEquals(Service.START_STICKY, service.onStartCommand(startIntent(), 0, 4))
        assertEquals(2, shadow.promotionAttempts)
        assertNull(shadow.sessionAtPromotion)
        assertFalse(shadow.isForegroundStopped)
    }

    @Test
    fun addingDestinationAfterBoardingKeepsTheRide() {
        val initialSession = sessionPayload() + mapOf(
            "routeId" to "TXG1",
            "boardingStopId" to 1,
            "boardingStopName" to "上車站",
            "stops" to listOf(
                mapOf(
                    "stopId" to 1,
                    "stopName" to "上車站",
                    "sequence" to 1,
                    "lat" to 24.1,
                    "lon" to 120.6,
                ),
                mapOf(
                    "stopId" to 2,
                    "stopName" to "下車站",
                    "sequence" to 2,
                    "lat" to 24.2,
                    "lon" to 120.7,
                ),
            ),
        )
        service.onStartCommand(startIntent(initialSession), 0, 1)
        // The user confirms the ride while waiting, exactly as the notification
        // action does.
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertTrue(ride(service).hasBoarded)
        ReflectionHelpers.setField(service, "destinationAlertStage", 2)

        val destinationSession = initialSession + mapOf(
            "destinationStopId" to 2,
            "destinationStopName" to "下車站",
        )
        service.onStartCommand(startIntent(destinationSession), 0, 3)

        assertTrue("choosing a destination must not drop the ride", ride(service).hasBoarded)
        assertEquals(BoardingEvidence.USER_CONFIRMED, ride(service).evidence)
        assertEquals(0, ReflectionHelpers.getField(service, "destinationAlertStage"))
    }

    @Test
    fun familySnapshotReplacesPrimaryCacheAndReleasesUnconfirmedVehicle() {
        fun payload(eta: Int, family: List<String>, vehicle: String) = sessionPayload() + mapOf(
            "routeId" to "TXG1",
            "familyRouteIds" to family,
            "stops" to listOf(mapOf(
                "stopId" to 1, "rawStopId" to "RAW-1", "stopName" to "測試站",
                "lat" to 24.1, "lon" to 120.6,
                "liveData" to mapOf(
                    "eta" to eta, "observedAtMs" to observedJustNow(),
                    "buses" to listOf(mapOf("id" to vehicle)),
                ),
            )),
        )
        service.onStartCommand(startIntent(payload(600, emptyList(), "MAIN-001")), 0, 1)

        service.onStartCommand(startIntent(payload(60, listOf("TXG1", "TXG2"), "FAMILY-001")), 0, 2)
        val session = ReflectionHelpers.getField<TrackingSession>(service, "session")
        assertEquals(listOf("TXG1", "TXG2"), session.realtimeRouteIds)
        assertEquals("RAW-1", session.stops.single().rawStopId)
        val live = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1)
        assertEquals(60, live.seconds)
        assertEquals(listOf("FAMILY-001"), live.vehicleIds)
        // The family arriving re-seeds the trip, so no ride survives from the
        // preliminary primary-route response.
        assertFalse(ride(service).hasBoarded)
    }

    @Test
    fun familyChangesDoNotResetConfirmedRide() {
        val initial = tripWithDestination() + mapOf("routeId" to "TXG1")
        service.onStartCommand(startIntent(initial), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertTrue(ride(service).hasBoarded)

        service.onStartCommand(
            startIntent(initial + mapOf("familyRouteIds" to listOf("TXG1", "TXG2"))),
            0,
            3,
        )

        assertTrue("a confirmed ride must survive the family arriving", ride(service).hasBoarded)
        assertEquals(BoardingEvidence.USER_CONFIRMED, ride(service).evidence)
    }

    @Test
    fun reportingNotBoardedClearsTheRide() {
        service.onStartCommand(startIntent(tripWithDestination()), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertTrue(ride(service).hasBoarded)

        service.onStartCommand(command("NOT_BOARDED"), 0, 3)

        assertFalse(ride(service).hasBoarded)
        assertEquals(BoardingEvidence.NONE, ride(service).evidence)
    }

    @Test
    fun switchingRouteRebuildsTheRideState() {
        service.onStartCommand(startIntent(tripWithDestination()), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertTrue(ride(service).hasBoarded)

        service.onStartCommand(
            startIntent(tripWithDestination() + mapOf("routeKey" to 7, "routeName" to "7")),
            0,
            3,
        )

        assertFalse("a different route is a different trip", ride(service).hasBoarded)
        assertFalse(ride(service).boardingPromptDue)
    }

    @Test
    fun keepingTheSameTripDoesNotRebuildTheRide() {
        val session = tripWithDestination() + mapOf("routeId" to "TXG1")
        service.onStartCommand(startIntent(session), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)

        // Every refresh the route screen sends carries the same identity, so a
        // rebuild here would wipe the ride the user just confirmed.
        service.onStartCommand(startIntent(session), 0, 3)

        assertTrue("an identical update must not restart the trip", ride(service).hasBoarded)
        assertEquals(BoardingEvidence.USER_CONFIRMED, ride(service).evidence)
    }

    @Test
    fun presenceFollowsTheTripFromWaitingToOnBoardToNone() {
        val seen = mutableListOf<TripPresence>()
        RouteTripMonitorService.tripPresenceListener = { seen += it }
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        val waiting = TripPresence(TripPresencePhase.WAITING, routeName = "1", provider = "txg")
        val onBoard = waiting.copy(phase = TripPresencePhase.BOARDED, remainingStops = 1)

        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 2)
        service.onStartCommand(startIntent(trip), 0, 1)
        assertEquals(waiting, RouteTripMonitorService.tripPresence)

        awaitQueuedRefreshes()
        feedFix(stopIndex = 0, ageMinutes = 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertEquals(onBoard, RouteTripMonitorService.tripPresence)

        // The route screen re-sends the trip it set up on every refresh.
        service.onStartCommand(startIntent(trip), 0, 3)
        assertEquals("the same trip keeps its ride", onBoard, RouteTripMonitorService.tripPresence)
        refreshAndDeliverAlerts()
        assertEquals(onBoard, RouteTripMonitorService.tripPresence)

        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 4)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertEquals(listOf(waiting, onBoard, TripPresence.IDLE), seen)
    }

    @Test
    fun aConfirmedRideWithNoPositionTellsNoCountOfStopsLeft() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        service.onStartCommand(startIntent(trip), 0, 1)
        // No fix and no bus: nothing says how far the ride has got.
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).hasBoarded)
        assertNull(ride(service).remainingStops)

        // The notification still falls back to the whole journey…
        val tracking = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6021 }.notification
        assertTrue(
            "${tracking.extras.getString(Notification.EXTRA_TEXT)}",
            tracking.extras.getString(Notification.EXTRA_TEXT)!!.startsWith("距離 三站 還有 2 站"),
        )
        // …which presence must not pass off as how many are left now.
        assertEquals(
            TripPresence(TripPresencePhase.BOARDED, remainingStops = null, routeName = "1", provider = "txg"),
            RouteTripMonitorService.tripPresence,
        )
    }

    @Test
    fun anotherTripWaitsAfresh() {
        boardHeadingForTheSecondStop()
        assertEquals(TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)

        service.onStartCommand(
            startIntent(threeStopSession() + mapOf("routeKey" to 7, "routeName" to "7")),
            0,
            3,
        )

        assertEquals(
            TripPresence(TripPresencePhase.WAITING, routeName = "7", provider = "txg"),
            RouteTripMonitorService.tripPresence,
        )
    }

    @Test
    fun theWakeLockDoesNotOutliveTheTrip() {
        val lockOf = {
            ReflectionHelpers.getField<android.os.PowerManager.WakeLock?>(service, "wakeLock")
        }

        service.onStartCommand(startIntent(), 0, 1)
        assertNotNull("tracking must hold a wake lock", lockOf())
        assertTrue("the lock must actually be held", lockOf()!!.isHeld)

        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 2)

        assertNull("a stopped trip must not keep the CPU awake", lockOf())
    }

    private inner class RideLocations {
        val requests = mutableListOf<Long>()
        val removed = mutableListOf<LocationCallback>()
        lateinit var callback: LocationCallback
        var respond: (Long) -> Task<Void> = { Tasks.forResult<Void>(null) }
        val trip = sessionPayload() + mapOf(
            "appInForeground" to false,
            "boardingStopId" to 1,
            "destinationStopId" to 10,
            "stops" to (1..10).map { id ->
                mapOf(
                    "stopId" to id, "stopName" to "Stop $id", "sequence" to id,
                    "lat" to 24.1 + (id - 1) * 0.0045, "lon" to 120.6,
                )
            },
        )
        val closer = trip + ("destinationStopId" to 2)
        val desired: TripMonitorCadence get() = ReflectionHelpers.getField(service, "cadence")
        val registered: TripMonitorCadence? get() = ReflectionHelpers.getField(service, "registeredCadence")

        init {
            shadowOf(service.application).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
            val fused = Proxy.newProxyInstance(
                FusedLocationProviderClient::class.java.classLoader,
                arrayOf(FusedLocationProviderClient::class.java),
            ) { _, method, args ->
                when (method.name) {
                    "requestLocationUpdates" -> {
                        val interval = (args!![0] as LocationRequest).intervalMillis
                        requests += interval
                        callback = args[1] as LocationCallback
                        respond(interval)
                    }
                    "getLastLocation" -> Tasks.forResult<Location?>(null)
                    "removeLocationUpdates" -> {
                        removed += args!![0] as LocationCallback
                        Tasks.forResult<Void>(null)
                    }
                    else -> error("unexpected fused call: " + method.name)
                }
            }
            ReflectionHelpers.setField(service, "fusedLocationClient", fused)
        }

        fun awake() = ReflectionHelpers.getField<android.os.PowerManager.WakeLock?>(service, "wakeLock")
            ?.isHeld == true

        fun board() {
            service.onStartCommand(startIntent(trip), 0, 1)
            awaitQueuedRefreshes()
            val firstFix = Location("fused").apply {
                latitude = 24.1
                longitude = 120.6
                accuracy = 10f
                speed = 8f
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                time = System.currentTimeMillis()
            }
            callback.onLocationResult(LocationResult.create(listOf(firstFix)))
            refreshRide()
            assertEquals(listOf(12_000L), requests)
            assertTrue(awake())

            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            awaitQueuedRefreshes()
            assertEquals(listOf(12_000L, 30_000L), requests)
            shadowOf(Looper.getMainLooper()).idle()
        }

        fun approach() {
            service.onStartCommand(startIntent(closer), 0, 3)
            awaitQueuedRefreshes()
            shadowOf(Looper.getMainLooper()).idle()
        }

        fun foreground(visible: Boolean) {
            RouteTripMonitorService.setAppInForeground(service, visible)
            val intent = shadowOf(service.application).nextStartedService
            assertEquals(Service.START_STICKY, service.onStartCommand(intent, 0, 4))
            awaitQueuedRefreshes()
            shadowOf(Looper.getMainLooper()).idle()
        }

        fun exhaustNormal() {
            respond = { Tasks.forException<Void>(IllegalStateException("provider offline")) }
            approach()
            shadowOf(Looper.getMainLooper()).idleFor(7, TimeUnit.SECONDS)
            assertEquals(List(3) { 12_000L }, requests.takeLast(3))
            assertNull(registered)
        }
    }

    @Test
    fun foregroundReturnRestoresOneSubscriptionAfterAllInitialRequestsFailed() = with(RideLocations()) {
        exhaustNormal() // No successful request, so no old subscription can provide another fix.
        val original = callback
        assertEquals(3, requests.size)
        val recovery = TaskCompletionSource<Void>()
        respond = { recovery.task }
        // An app refresh can race ahead of the actual lifecycle intent. It must
        // neither spend this opportunity nor hide the subsequent foreground edge.
        service.onStartCommand(startIntent(closer + ("appInForeground" to true)), 0, 3)
        assertEquals(3, requests.size)
        foreground(true)
        assertEquals(4, requests.size)
        assertNull(registered)
        foreground(true)
        recovery.setResult(null)
        shadowOf(Looper.getMainLooper()).idle()
        foreground(true)
        assertEquals(TripMonitorCadence.NORMAL, registered)
        assertEquals(List(4) { 12_000L }, requests)
        assertEquals(original, callback)
        assertTrue(removed.isEmpty())
        val fix = Location("fused").apply {
            latitude = 24.1
            longitude = 120.6
            accuracy = 10f
            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            time = System.currentTimeMillis()
        }
        callback.onLocationResult(LocationResult.create(listOf(fix)))
        assertEquals(fix, ReflectionHelpers.getField<Location>(service, "latestLocation"))
    }

    @Test
    fun foregroundReturnNearDestinationAllowsOnlyOneMoreBoundedRound() = with(RideLocations()) {
        board()
        exhaustNormal()
        val main = shadowOf(Looper.getMainLooper())
        assertEquals(5, requests.size)
        foreground(true)
        repeat(3) { foreground(true) }
        assertEquals(6, requests.size)
        main.idleFor(7, TimeUnit.SECONDS)
        assertEquals(8, requests.size)
        repeat(3) {
            approach() // A stale background flag in a screen refresh is not a lifecycle event.
            foreground(true)
        }
        main.idleFor(1, TimeUnit.MINUTES)
        assertEquals(8, requests.size)
        assertNull(registered)
        assertEquals(TripMonitorCadence.NORMAL, desired)
        respond = { Tasks.forResult<Void>(null) }
        foreground(false)
        assertEquals(8, requests.size)
        foreground(true)
        assertEquals(9, requests.size)
        assertEquals(TripMonitorCadence.NORMAL, registered)
    }

    @Test
    fun foregroundReturnDoesNotShortCircuitBackoffOrResubscribeDuringCruise() = with(RideLocations()) {
        board()
        repeat(2) { foreground(false) }
        assertEquals(TripMonitorCadence.CRUISE, registered)
        assertEquals(listOf(12_000L, 30_000L), requests)
        respond = { throw IllegalStateException("provider offline") }
        foreground(true)
        foreground(false)
        foreground(true)
        assertEquals(3, requests.size)
        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)
        assertEquals(5, requests.size)
        assertNull(registered)
    }

    @Test
    fun foregroundReturnFromPreviousTripCannotReviveTheNextTrip() = with(RideLocations()) {
        exhaustNormal()
        val previous = callback
        val late = TaskCompletionSource<Void>()
        respond = { late.task }
        foreground(true)
        assertEquals(4, requests.size)
        respond = { throw IllegalStateException("provider offline") }
        val replacement = trip + mapOf("routeKey" to 7, "appInForeground" to true)
        service.onStartCommand(startIntent(replacement), 0, 5)
        val main = shadowOf(Looper.getMainLooper())
        main.idleFor(7, TimeUnit.SECONDS)
        assertEquals(listOf(previous), removed)
        assertNotEquals(previous, callback)
        late.setResult(null)
        main.idle()
        previous.onLocationResult(LocationResult.create(listOf(Location("old trip"))))
        foreground(true)
        assertNull(ReflectionHelpers.getField<Location?>(service, "latestLocation"))
        assertNull(registered)
        assertEquals(7, requests.size)
    }

    @Test
    fun foregroundReturnCannotRegisterWithRevokedPermission() = with(RideLocations()) {
        exhaustNormal()
        val previous = callback
        shadowOf(service.application).denyPermissions(
            android.Manifest.permission.ACCESS_FINE_LOCATION,
            android.Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        foreground(true)
        assertEquals(3, requests.size)
        assertEquals(listOf(previous), removed)
        assertNull(registered)
        foreground(false)
        shadowOf(service.application).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        respond = { Tasks.forResult<Void>(null) }
        foreground(true)
        assertNotEquals(previous, callback)
        assertEquals(4, requests.size)
        assertEquals(TripMonitorCadence.NORMAL, registered)
    }

    @Test
    fun normalRegistrationRetriesAfterCruiseEvenWithoutAnotherFix() = with(RideLocations()) {
        board()
        val retry = TaskCompletionSource<Void>()
        respond = {
            if (requests.size == 3) Tasks.forException<Void>(IllegalStateException("busy")) else retry.task
        }
        approach()
        assertEquals(listOf(12_000L, 30_000L, 12_000L), requests)
        val main = shadowOf(Looper.getMainLooper())
        main.idleFor(2, TimeUnit.SECONDS)
        assertEquals(listOf(12_000L, 30_000L, 12_000L, 12_000L), requests)
        assertEquals(TripMonitorCadence.NORMAL, desired)
        assertNotEquals(TripMonitorCadence.NORMAL, registered)
        approach() // A route-screen refresh must not stack a pending registration.
        retry.setResult(null)
        main.idleFor(10, TimeUnit.SECONDS)
        assertEquals(TripMonitorCadence.NORMAL, registered)
        assertEquals(4, requests.size)
        assertTrue(awake())
    }

    @Test
    fun normalRegistrationRetriesAreBoundedEvenWhenTheProviderThrows() = with(RideLocations()) {
        board()
        respond = { throw IllegalStateException("provider unavailable") }
        approach()
        repeat(3) { approach() }
        assertEquals(3, requests.size)
        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)
        assertEquals(listOf(12_000L, 30_000L, 12_000L, 12_000L, 12_000L), requests)
        repeat(3) { approach() }
        shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.MINUTES)
        assertEquals(5, requests.size)
        assertEquals(TripMonitorCadence.NORMAL, desired)
        assertTrue(awake())
    }

    @Test
    fun stoppingTheTripCancelsAPendingLocationRetry() = with(RideLocations()) {
        board()
        respond = { Tasks.forException<Void>(IllegalStateException("temporary")) }
        approach()
        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 4)
        shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.MINUTES)
        assertEquals(listOf(12_000L, 30_000L, 12_000L), requests)
        assertEquals(listOf(callback), removed)
        assertFalse(awake())
    }

    @Test
    fun replacementCannotInheritALateFailedRegistrationOrRetry() = with(RideLocations()) {
        board()
        val late = TaskCompletionSource<Void>()
        respond = {
            if (requests.size == 3) Tasks.forException<Void>(IllegalStateException("temporary")) else late.task
        }
        approach()
        val main = shadowOf(Looper.getMainLooper())
        main.idleFor(2, TimeUnit.SECONDS)
        assertEquals(4, requests.size)
        val previous = callback
        respond = { Tasks.forResult<Void>(null) }
        service.onStartCommand(startIntent(trip + ("routeKey" to 7)), 0, 4)
        late.setException(IllegalStateException("the old trip ended"))
        main.idleFor(12, TimeUnit.SECONDS)
        assertEquals(listOf(previous), removed)
        assertNotEquals(previous, callback)
        assertEquals(5, requests.size)
        assertEquals(TripMonitorCadence.NORMAL, registered)
    }

    @Test
    fun deniedLocationCancelsTheRetryUntilPermissionReturns() = with(RideLocations()) {
        board()
        respond = { Tasks.forException<Void>(IllegalStateException("temporary")) }
        approach()
        val previous = callback
        shadowOf(service.application).denyPermissions(
            android.Manifest.permission.ACCESS_FINE_LOCATION,
            android.Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        shadowOf(Looper.getMainLooper()).idleFor(10, TimeUnit.SECONDS)
        assertEquals(3, requests.size)
        assertEquals(listOf(previous), removed)
        respond = { Tasks.forResult<Void>(null) }
        shadowOf(service.application).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        approach()
        assertNotEquals(previous, callback)
        assertEquals(listOf(12_000L, 30_000L, 12_000L, 12_000L), requests)
    }

    @Test
    fun failingCruiseExplicitlyRearmsNormalEvenIfTheOldNormalRequestSucceeded() = with(RideLocations()) {
        val cruise = TaskCompletionSource<Void>()
        respond = { if (it == 30_000L) cruise.task else Tasks.forResult<Void>(null) }
        board()
        cruise.setException(IllegalStateException("cruise unavailable"))
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf(12_000L, 30_000L, 12_000L), requests)
        service.onStartCommand(startIntent(trip), 0, 3)
        awaitQueuedRefreshes()
        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)
        assertEquals(3, requests.size)
        assertEquals(TripMonitorCadence.NORMAL, registered)
    }

    @Test
    fun backgroundRideSlowsOnlyAfterBoardingAndRearmsForACloserDestination() = with(RideLocations()) {
        val registration = TaskCompletionSource<Void>()
        respond = { if (it == 30_000L) registration.task else Tasks.forResult<Void>(null) }
        board()
        assertTrue("never sleep while the new registration is still pending", awake())
        registration.setResult(null)
        shadowOf(Looper.getMainLooper()).idle()
        assertTrue("registration success cannot guarantee a future fix", awake())

        // A screen refresh must not stack a duplicate GPS subscription.
        service.onStartCommand(startIntent(trip), 0, 3)
        awaitQueuedRefreshes()
        assertEquals(listOf(12_000L, 30_000L), requests)
        service.onStartCommand(startIntent(trip + ("destinationStopId" to 2)), 0, 4)
        refreshAndDeliverAlerts()
        assertEquals(listOf(12_000L, 30_000L, 12_000L), requests)
        assertTrue(awake())
        assertEquals(2, ReflectionHelpers.getField<Int>(service, "destinationAlertStage"))

        val previous = callback
        service.onStartCommand(startIntent(trip + ("boardingStopId" to 2)), 0, 5)
        assertNotEquals(previous, callback)
        assertEquals(listOf(previous), removed)
        val latest = ReflectionHelpers.getField<Location?>(service, "latestLocation")
        previous.onLocationResult(LocationResult.create(listOf(Location("late"))))
        assertEquals(latest, ReflectionHelpers.getField<Location?>(service, "latestLocation"))

        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 6)
        assertEquals(listOf(previous, callback), removed)
        callback.onLocationResult(LocationResult.create(listOf(Location("fused"))))
        shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.MINUTES)
        assertFalse(awake())
        assertNull(ReflectionHelpers.getField<Location?>(service, "latestLocation"))
        assertFalse(RouteTripMonitorService.tripPresence.isActive)
        assertEquals(0, service.feedFetchesInFlight.get())
    }

    @Test
    fun theBoardingStopAndItsLiveEtaMeetOnTheSameKey() {
        // 高雄 stop ids are 64-bit, and the two sides of this join used to
        // compute the key differently — the session wrapped the low 32 bits
        // while the feed hashed the digits — so the live ETA of a 高雄 stop
        // could never be found. Both now fold the raw id the same way.
        //
        // This id is a real one from the 高雄 feed, chosen because its low 32
        // bits are negative: an id that wraps to a positive number would agree
        // with the fold by accident and hide the bug.
        val rawStopId = "101111144601"

        val session = RouteTripMonitorService.parseSessionPayload(
            mapOf(
                "provider" to "khh",
                "routeKey" to 100,
                "routeId" to "KHH100",
                "pathId" to 0,
                "boardingStopId" to rawStopId.toLong(),
                "stops" to listOf(
                    mapOf(
                        "stopId" to rawStopId.toLong(),
                        "stopName" to "測試站",
                        "sequence" to 1,
                        "lat" to 22.60612,
                        "lon" to 120.338401,
                    ),
                ),
            ),
        )
        // The failure this guards against is a silent one: the folded id stops
        // being positive, so the session drops the boarding stop entirely and
        // the live ETA is never consulted. Say that, rather than let it surface
        // as a bare NPE.
        assertNotNull("the session must keep a boarding stop for a 64-bit stop id", session)
        val boardingStopId = requireNotNull(session?.boardingStopId) {
            "the boarding stop was dropped instead of folded to a positive key"
        }
        // The live ETA now arrives through the family fetch, so the join is
        // checked against the same code the service runs.
        val liveStops = TripMonitorFamilyRealtime { path ->
            assertEquals("routes/KHH100/realtime", path)
            org.json.JSONObject(
                """{"paths":[{"pathid":0,"stops":[{"stopid":"$rawStopId","eta":120}]}]}""",
            )
        }.fetch(session!!)

        assertTrue("the boarding stop must fold to a positive key", boardingStopId > 0)
        assertEquals("the session's stop must keep its id", boardingStopId, session.stops.single().stopId)
        assertNotNull(
            "the live ETA must be reachable from the session's boarding stop",
            liveStops[boardingStopId],
        )
        assertEquals(120, liveStops[boardingStopId]!!.seconds)
    }

    @Test
    fun aCachedFixFromMinutesAgoIsNotTreatedAsWhereTheRiderIs() {
        // Robolectric's clock starts at boot; move on so "five minutes ago" exists.
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        service.onStartCommand(startIntent(threeStopSession()), 0, 1)

        // What the fused provider hands back first: its cached last location.
        feedFix(stopIndex = 2, ageMinutes = 5)

        assertFalse("a five-minute-old fix is not a usable position", ride(service).hasUsableLocation)
        assertEquals(
            "and must not decide where the trip starts",
            -1,
            ride(service).boardingStopIndex,
        )

        feedFix(stopIndex = 1, ageMinutes = 0)

        assertTrue(ride(service).hasUsableLocation)
        assertEquals("the trip starts where the rider is now", 1, ride(service).boardingStopIndex)
    }

    @Test
    fun theSessionsStartingPositionIsAgedByWhenFlutterMeasuredIt() {
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val (lat, lon) = THREE_STOPS[2]
        service.onStartCommand(
            startIntent(
                threeStopSession() + mapOf(
                    "initialLatitude" to lat,
                    "initialLongitude" to lon,
                    "initialLocationTimestampMs" to System.currentTimeMillis() - 5 * 60_000L,
                ),
            ),
            0,
            1,
        )
        refreshRide()

        assertFalse(ride(service).hasUsableLocation)
        assertEquals(-1, ride(service).boardingStopIndex)
    }

    @Test
    fun boardingWithoutADestinationAsksForOneAndPicksTheRideBackUp() {
        val route = threeStopSession() + mapOf("routeId" to "TXG1")
        val withBoardingStop = route + mapOf(
            "boardingStopId" to 1,
            "boardingStopName" to "一站",
        )
        // With and without a boarding stop chosen: both used to be reported as
        // "still waiting" however the ride had been confirmed.
        for (waiting in listOf(withBoardingStop, route)) {
            service.onStartCommand(startIntent(waiting), 0, 1)
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            assertTrue(ride(service).hasBoarded)

            val paused = awaitPause()

            assertEquals("boarded_no_destination", paused.reason)
            val prompt = shadowOf(service.getSystemService(NotificationManager::class.java))
                .getNotification(6022)
            assertNotNull("the rider must be asked where they get off", prompt)
            assertEquals("已偵測上車", prompt.extras.getString(Notification.EXTRA_TITLE))

            // The rider answers by choosing a stop. By now they are stops away,
            // and the bus that called at the boarding stop half a minute ago
            // is someone else's.
            val calledAt = nowSeconds() - 30
            backend = { path ->
                if (path.endsWith("/realtime/buses")) {
                    busFeed("NEXT-BUS", stopsOf(waiting).first(), pathId = 0, gpsTimeSeconds = calledAt)
                } else {
                    null
                }
            }
            service.onStartCommand(
                startIntent(waiting + mapOf("destinationStopId" to 3, "destinationStopName" to "三站")),
                0,
                3,
            )

            assertTrue("choosing a destination continues the same ride", ride(service).hasBoarded)
            assertEquals(BoardingEvidence.USER_CONFIRMED, ride(service).evidence)
            assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))

            fetchLiveData()
            assertTrue(ride(service).hasBoarded)
            assertNull(
                "a bus at the boarding stop now is not the one boarded back then",
                ride(service).trackedVehicleId,
            )
            backend = { null }

            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 4)
        }
    }

    @Test
    fun aRidePausedForADestinationComesBackOnTheBusItWasOn() {
        // No phone fix at any point: the bus is the only measure of the ride.
        val waiting = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        var busStop = stopsOf(waiting).first()
        var gpsTime = nowSeconds() - 20
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("TRACKED-001", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(waiting), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertEquals("TRACKED-001", ride(service).trackedVehicleId)

        val paused = awaitPause()
        assertEquals("boarded_no_destination", paused.reason)
        assertEquals("the bus is remembered with the paused ride", "TRACKED-001", paused.rideVehicleId)

        // The rider chooses the last stop. The bus has reached the second.
        busStop = stopsOf(waiting)[1]
        gpsTime += 40
        service.onStartCommand(
            startIntent(waiting + mapOf("destinationStopId" to 3, "destinationStopName" to "三站")),
            0,
            3,
        )
        refreshAndDeliverAlerts()

        val resumed = ride(service)
        assertTrue(resumed.hasBoarded)
        assertFalse(resumed.hasUsableLocation)
        assertEquals("TRACKED-001", resumed.trackedVehicleId)
        assertEquals("its position is the ride's progress again", 1, resumed.remainingStops)
        assertNotNull("and what the destination reminders are worked out from", resumed.destinationDistanceMeters)
        assertTrue(
            "one stop to go: the reminder is due",
            ReflectionHelpers.getField<Int>(service, "destinationAlertStage") >= 1,
        )
    }

    @Test
    fun aPauseTheAppAsksForOnAnotherSessionDoesNotCarryThisRidesBus() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3)
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("TRACKED-001", stopsOf(trip).first(), pathId = 0, gpsTimeSeconds = nowSeconds() - 20)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertEquals("TRACKED-001", ride(service).trackedVehicleId)

        val other = reversed(trip) + mapOf("boardingStopId" to 3, "destinationStopId" to 1)
        service.onStartCommand(
            command("PAUSE_TRIP_MONITOR").putExtra("session_json", org.json.JSONObject(other).toString()),
            0,
            3,
        )

        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service)?.rideVehicleId)
    }

    @Test
    fun theDestinationPromptOpensTheRouteAtTheStopTheRideBeganFrom() {
        fun promptLaunch(waiting: Map<String, Any?>): Map<String, Any?> {
            service.onStartCommand(startIntent(waiting), 0, 1)
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            awaitPause()
            val prompt = shadowOf(service.getSystemService(NotificationManager::class.java)).getNotification(6022)
            assertEquals("已偵測上車", prompt.extras.getString(Notification.EXTRA_TITLE))
            val launch = AppLaunchConstants.extractLaunchPayload(shadowOf(prompt.contentIntent).savedIntent)!!
            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
            return launch
        }
        val route = threeStopSession() + mapOf("routeId" to "TXG1")

        // Boarded at the second stop. A route screen opened from the prompt
        // takes the stop it is given as the boarding stop, and has to come
        // back with the trip that was paused.
        val launch = promptLaunch(route + mapOf("boardingStopId" to 2, "boardingStopName" to "二站"))
        assertEquals(2L, launch["stopId"])
        assertEquals(0, launch["pathId"])

    }

    @Test
    fun theDestinationPromptNamesNoStopWhenTheRideHadNoBoardingStop() {
        // The first stop of the route would be taken for the boarding stop.
        service.onStartCommand(startIntent(threeStopSession() + mapOf("routeId" to "TXG1")), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        awaitPause()
        val prompt = shadowOf(service.getSystemService(NotificationManager::class.java)).getNotification(6022)
        val launch = AppLaunchConstants.extractLaunchPayload(shadowOf(prompt.contentIntent).savedIntent)!!

        assertFalse(launch.containsKey("stopId"))
        assertEquals(0, launch["pathId"])
    }

    @Test
    fun theTripNotificationOpensTheRouteWithItsBoardingStopAndDestinationApart() {
        // The route screen takes `stopId` as where the rider boards. Sent the
        // destination there, a tap while waiting made it the boarding stop.
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        val tracking = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6021 }.notification
        val launch = AppLaunchConstants.extractLaunchPayload(shadowOf(tracking.contentIntent).savedIntent)!!

        assertEquals(1L, launch["stopId"])
        assertEquals(3L, launch["destinationStopId"])
        assertEquals(0, launch["destinationPathId"])
        assertEquals(0, launch["pathId"])
    }

    @Test
    fun aRideWithNoBoardingStopStaysPausedUntilItsDestinationIsChosen() {
        val route = threeStopSession() + mapOf("routeId" to "TXG1")
        service.onStartCommand(startIntent(route), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertEquals("boarded_no_destination", awaitPause().reason)

        // The route screen, opened from the prompt or getting a fix at last,
        // fills in the stop nearest the rider and sends the trip again.
        val nearestFilledIn = route + mapOf("boardingStopId" to 2, "boardingStopName" to "二站")
        service.onStartCommand(startIntent(nearestFilledIn), 0, 3)
        assertNull("that is the paused ride still, not a new wait at the second stop", detectorOrNull())
        assertNotNull(AppRuntimeStateStore.loadPausedTripMonitor(service))

        service.onStartCommand(
            startIntent(nearestFilledIn + mapOf("destinationStopId" to 3, "destinationStopName" to "三站")),
            0,
            4,
        )
        assertTrue("choosing a destination continues the ride", ride(service).hasBoarded)
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
    }

    private fun detectorOrNull(): Any? = ReflectionHelpers.getField(service, "detector")

    @Test
    fun onlyTheRidePausedForADestinationIsPickedBackUp() {
        val waiting = threeStopSession() + mapOf("boardingStopId" to 1)
        val withDestination = waiting + mapOf("destinationStopId" to 3)
        fun startedAsBoarded(
            pausedAs: Map<String, Any?>,
            reason: String,
            resumedAs: Map<String, Any?>,
            pausedMinutesAgo: Long = 1,
        ): Boolean {
            AppRuntimeStateStore.savePausedTripMonitor(
                service,
                RouteTripMonitorService.parseSessionPayload(pausedAs)!!,
                reason,
            )
            // The store stamps the pause with the real clock, so it is aged here.
            service.getSharedPreferences("app_runtime_state", Context.MODE_PRIVATE).edit()
                .putLong(
                    "trip_monitor_paused_at_ms",
                    System.currentTimeMillis() - TimeUnit.MINUTES.toMillis(pausedMinutesAgo),
                )
                .commit()
            service.onStartCommand(startIntent(resumedAs), 0, 1)
            val boarded = ride(service).hasBoarded
            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 2)
            return boarded
        }

        assertTrue(startedAsBoarded(waiting, "boarded_no_destination", withDestination))
        assertFalse(
            "a pause the rider asked for says nothing about being on board",
            startedAsBoarded(waiting, "user", withDestination),
        )
        assertFalse(
            "another boarding stop is another trip",
            startedAsBoarded(waiting, "boarded_no_destination", withDestination + mapOf("boardingStopId" to 2)),
        )
        assertTrue(
            "a ride with no boarding stop chosen is still that ride once the screen fills one in",
            startedAsBoarded(
                waiting - "boardingStopId", "boarded_no_destination", withDestination + mapOf("boardingStopId" to 2),
            ),
        )
        assertFalse(
            "but not on the other direction",
            startedAsBoarded(
                waiting - "boardingStopId", "boarded_no_destination", reversed(withDestination),
            ),
        )
        assertFalse(
            "an hour on, that ride is over",
            startedAsBoarded(waiting, "boarded_no_destination", withDestination, pausedMinutesAgo = 61),
        )
    }

    @Test
    fun tappingATripNotificationLaunchesWithTheFullWidthStopId() {
        val rawBoardingStopId = 101111144600L
        val rawStopId = 101111144601L
        val session = RouteTripMonitorService.parseSessionPayload(
            mapOf(
                "provider" to "khh",
                "routeKey" to 100,
                "pathId" to 0,
                "boardingStopId" to rawBoardingStopId,
                "destinationStopId" to rawStopId,
                "stops" to listOf(
                    mapOf("stopId" to rawBoardingStopId, "stopName" to "上車站", "lat" to 22.6, "lon" to 120.3),
                    mapOf("stopId" to rawStopId, "stopName" to "測試站", "lat" to 22.61, "lon" to 120.3),
                ),
            ),
        )!!
        assertEquals("the feed join still uses the folded key", foldStopId(rawStopId), session.destinationStopId)

        val tap = ReflectionHelpers.callInstanceMethod<PendingIntent>(
            service,
            "createOpenRoutePendingIntent",
            ReflectionHelpers.ClassParameter.from(TrackingSession::class.java, session),
        )
        val payload = AppLaunchConstants.extractLaunchPayload(shadowOf(tap).savedIntent)!!

        assertEquals(rawBoardingStopId, (payload["stopId"] as Number).toLong())
        assertEquals(rawStopId, (payload["destinationStopId"] as Number).toLong())
    }

    @Test
    fun theEtaRollingOverToAPlatedLaterBusReplacesTheApproachAlertWithTheQuestion() {
        // The bus at the stop has no position feed, so the ETA rolling over is
        // the only sign it left. The next bus is ten minutes out and its ETA
        // entry carries a plate, which used to read as "a bus is here".
        var stopFeed = stopFeed(eta = 0, plate = "AAA-001")
        backend = { path -> if (path.endsWith("/realtime")) stopFeed else "[]" }
        val session = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        val notifications = shadowOf(service.getSystemService(NotificationManager::class.java))
        service.onStartCommand(startIntent(session), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(0L, ride(service).boardingCheckId)
        assertEquals("準備上車", notifications.getNotification(6022).extras.getString(Notification.EXTRA_TITLE))

        stopFeed = stopFeed(eta = 600, plate = "BBB-002")
        // Advancing Android uptime makes the feed due, but the reminder and
        // departure use JVM wall time. Keep them ordered even on a fast runner.
        val postedAtMs = ReflectionHelpers.getField<Long>(service, "boardingAlertPostedAtMs")
        assertTrue("the reminder records when it was posted", postedAtMs > 0L)
        ReflectionHelpers.setField(service, "boardingAlertPostedAtMs", postedAtMs - 30_000L)
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()

        assertTrue(
            "the departure must be registered so the rider can be asked",
            ride(service).boardingCheckId != 0L,
        )
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"),
            "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        assertEquals("你有上車嗎？", notifications.getNotification(6023).extras.getString(Notification.EXTRA_TITLE))
        assertNull(notifications.getNotification(6022))
    }

    @Test
    fun theQuestionAboutAnEarlierBusLeavesALaterBussReminderUp() {
        // Bus A leaves while the trip has no destination yet, so no reminder
        // announced it; the rider is to be asked about it in a while.
        var stopFeed = stopFeed(eta = 0, plate = "AAA-001")
        backend = { path -> if (path.endsWith("/realtime")) stopFeed else "[]" }
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val notifications = shadowOf(service.getSystemService(NotificationManager::class.java))
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertNull(notifications.getNotification(6022))
        stopFeed = stopFeed(eta = 600, plate = "BBB-002")
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        val question = ride(service).boardingCheckId
        assertTrue("A's departure must be registered", question != 0L)
        assertNull("and not asked about yet", notifications.getNotification(6023))

        // A destination is chosen as bus B pulls in, and B's reminder goes up.
        service.onStartCommand(startIntent(trip + mapOf("destinationStopId" to 3)), 0, 2)
        stopFeed = stopFeed(eta = 0, plate = "BBB-002")
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("準備上車", notifications.getNotification(6022)?.extras?.getString(Notification.EXTRA_TITLE))
        assertEquals("the question is still about A", question, ride(service).boardingCheckId)

        // A's question falls due. A left before B's reminder went up, so the
        // reminder is about B, which is still here.
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"),
            "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        assertEquals("你有上車嗎？", notifications.getNotification(6023)?.extras?.getString(Notification.EXTRA_TITLE))
        assertEquals("準備上車", notifications.getNotification(6022)?.extras?.getString(Notification.EXTRA_TITLE))
    }

    /** Only the device capability check is simulated. Run the real vendor builder and service. */
    private fun enableHyperIsland() {
        ShadowBuild.setManufacturer("Xiaomi")
        ShadowSystemProperties.override("persist.sys.feature.island", "true")
        Robolectric.buildContentProvider(IslandFocusProvider::class.java)
            .create(ProviderInfo().apply { authority = "miui.statusbar.notification.public" })
    }

    class IslandFocusProvider : ContentProvider() {
        override fun onCreate() = true
        override fun call(method: String, arg: String?, extras: Bundle?) =
            Bundle().apply { putBoolean("canShowFocus", method == "canShowFocus") }

        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
        override fun update(
            uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?,
        ) = 0
        override fun query(
            uri: Uri, projection: Array<out String>?, selection: String?,
            selectionArgs: Array<out String>?, sortOrder: String?,
        ): Cursor? = null
    }

    /** Resolve only visible text buttons, not merely actions present in the extras. */
    @Suppress("DEPRECATION")
    private fun islandButtonTokens(): Map<String, PendingIntent> {
        val notification = shadowOf(service.getSystemService(NotificationManager::class.java))
            .getNotification(6021)
        val extras = notification.extras
        val payload = JSONObject(requireNotNull(extras.getString("miui.focus.param")))
            .getJSONObject("param_v2")
        val buttons = payload.getJSONArray("textButton")
        val actions = requireNotNull(extras.getBundle("miui.focus.actions"))
        return (0 until buttons.length()).associate { index ->
            val button = buttons.getJSONObject(index)
            val key = button.getString("actionIntent")
            val action = requireNotNull(actions.getParcelable<Notification.Action>(key))
            assertEquals(3, button.getInt("actionIntentType"))
            val title = button.getString("actionTitle")
            assertEquals(title, action.title.toString())
            title to action.actionIntent
        }
    }

    private fun islandButtons(): Map<String, Intent> =
        islandButtonTokens().mapValues { shadowOf(it.value).savedIntent }

    @Test
    @Config(sdk = [28, 34, 36])
    fun aDelayedPauseCannotStopTheReplacementTrip() {
        enableHyperIsland()
        val outbound = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3, "tripSessionId" to "out",
        )
        val inbound = reversed(outbound) + mapOf(
            "boardingStopId" to 3, "destinationStopId" to 1, "tripSessionId" to "back",
        )
        fun stopButton() = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6021 }.notification.actions
            .single { it.title.toString() == "停止" }.actionIntent
        fun deliver(button: PendingIntent, startId: Int): Int {
            button.send()
            val intent = requireNotNull(shadowOf(service.application).nextStartedService)
            return service.onStartCommand(intent, 0, startId)
        }

        service.onStartCommand(startIntent(outbound), 0, 1)
        refreshAndDeliverAlerts()
        // Hold the actual token, not a copy of its extras: FLAG_UPDATE_CURRENT
        // could otherwise silently retarget a tap for the next trip.
        val oldStop = stopButton()
        val oldPause = islandButtonTokens().getValue("暫停")
        service.onStartCommand(startIntent(inbound), 0, 2)
        refreshAndDeliverAlerts()
        val stop = stopButton()
        val pause = islandButtonTokens().getValue("暫停")
        deliver(islandButtonTokens().getValue("我已上車"), 3)
        assertTrue(ride(service).hasBoarded)
        deliver(oldStop, 4)
        assertNull("the old notification paused the new trip", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals(Service.START_STICKY, deliver(oldPause, 5))
        assertTrue(ride(service).hasBoarded)
        assertFalse(shadow.isStoppedBySelf)
        assertNotEquals(oldStop, stop)
        assertEquals(stop, pause)

        assertEquals(Service.START_NOT_STICKY, deliver(pause, 6))
        val paused = requireNotNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals("back", paused.tripSessionId)
        assertEquals("user", paused.reason)
        RouteTripMonitorService.resume(service)
        service.onStartCommand(requireNotNull(shadowOf(service.application).nextStartedService), 0, 7)
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        service.onStartCommand(startIntent(inbound), 0, 8)
        refreshAndDeliverAlerts()
        assertEquals(Service.START_STICKY, deliver(stop, 9))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals(Service.START_NOT_STICKY, deliver(stopButton(), 10))
        assertEquals("back", AppRuntimeStateStore.loadPausedTripMonitor(service)?.tripSessionId)
    }

    private fun manualBoardingRoute() = threeStopSession() + mapOf(
        "routeId" to "TXG200", "boardingStopId" to 1, "destinationStopId" to 3,
    )

    @Test
    fun aStaleBoardingButtonCannotDismissAMissedStopWarningAfterRestart() {
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 2)
        service.onStartCommand(startIntent(trip), 0, 1)
        feedFix(stopIndex = 0, ageMinutes = 5)
        refreshAndDeliverAlerts()
        val board = buttonIntent(6021, "我已上車")
        service.onStartCommand(board, 0, 2)
        refreshAndDeliverAlerts()
        val decline = buttonIntent(6021, "還沒上車")
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 40)
        feedFixPast(destinationStop = 1, meters = 80.0, ageSeconds = 28)
        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 16)
        feedFixPast(destinationStop = 1, meters = 280.0, ageSeconds = 4)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()

        val manager = service.getSystemService(NotificationManager::class.java)
        fun warned() = manager.activeNotifications.any {
            it.id == 6022 && it.notification.extras.getString(Notification.EXTRA_TITLE) == "可能坐過站了"
        }
        assertTrue("overshoot warning was posted", warned())
        controller.destroy()
        assertTrue(ioExecutor().awaitTermination(5, TimeUnit.SECONDS))
        setUp()
        assertTrue("Android kept the warning", warned())
        for ((index, answer) in listOf(decline, board).withIndex()) {
            assertEquals(Service.START_NOT_STICKY, service.onStartCommand(answer, 0, index + 3))
            assertTrue("a stale boarding answer must not clear a missed-stop warning", warned())
        }
    }

    @Test
    fun aDelayedIslandBoardCannotBoardAReselectionOfTheSameTrip() {
        enableHyperIsland()
        val route = manualBoardingRoute()
        service.onStartCommand(startIntent(route + ("tripSessionId" to "first")), 0, 1)
        refreshAndDeliverAlerts()
        val oldBoard = islandButtonTokens().getValue("我已上車")
        service.onStartCommand(startIntent(route + ("tripSessionId" to "second")), 0, 2)
        refreshAndDeliverAlerts()
        val currentBoard = islandButtonTokens().getValue("我已上車")
        fun deliver(button: PendingIntent, startId: Int) {
            button.send()
            val command = requireNotNull(shadowOf(service.application).nextStartedService)
            service.onStartCommand(command, 0, startId)
        }

        deliver(oldBoard, 3)
        assertFalse("an old boarding button must not board the new setup", ride(service).hasBoarded)
        assertNotEquals(oldBoard, currentBoard)
        // Opening the screen again without setting up a new trip keeps the current token.
        service.onStartCommand(startIntent(route), 0, 4)
        deliver(currentBoard, 5)
        assertTrue(ride(service).hasBoarded)
    }

    @Test
    fun aDelayedCorrectionCannotUndoTheRideAfterReselectingTheDestination() {
        val route = manualBoardingRoute()
        fun correction() = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6021 }.notification.actions
            .single { it.title.toString() == "還沒上車" }.actionIntent
        service.onStartCommand(startIntent(route + ("tripSessionId" to "first")), 0, 1)
        refreshAndDeliverAlerts()
        service.onStartCommand(buttonIntent(6021, "我已上車"), 0, 2)
        refreshAndDeliverAlerts()
        val oldCorrection = correction()
        val next = route + mapOf("tripSessionId" to "second", "destinationStopId" to 2)
        service.onStartCommand(startIntent(next), 0, 3)
        refreshAndDeliverAlerts()
        val currentCorrection = correction()
        assertTrue(ride(service).hasBoarded)
        service.onStartCommand(shadowOf(oldCorrection).savedIntent, 0, 4)
        assertTrue("an old correction must not undo the current ride", ride(service).hasBoarded)
        assertNotEquals(oldCorrection, currentCorrection)
        service.onStartCommand(shadowOf(currentCorrection).savedIntent, 0, 5)
        assertFalse(ride(service).hasBoarded)
    }

    @Test
    fun aRetainedBoardingQuestionHasFreshQuietButtonsForTheNewSetup() {
        enableHyperIsland()
        val route = manualBoardingRoute()
        val check = raiseAQuestionAbout("BUS-A", route + ("tripSessionId" to "first"))
        assertNotEquals(0L, check)
        val oldAnswers = islandButtonTokens()
        service.onStartCommand(startIntent(route + ("tripSessionId" to "second")), 0, 2)
        refreshAndDeliverAlerts()
        val current = islandButtonTokens()
        assertEquals(check, ride(service).boardingCheckId)
        service.onStartCommand(shadowOf(oldAnswers.getValue("還沒上車")).savedIntent, 0, 3)
        service.onStartCommand(shadowOf(oldAnswers.getValue("我已上車")).savedIntent, 0, 4)
        assertEquals("old answers must not close the current question", check, ride(service).boardingCheckId)
        assertFalse(ride(service).hasBoarded)
        for ((label, button) in current) {
            assertNotEquals(oldAnswers.getValue(label), button)
            assertEquals(shadowOf(button).savedIntent.data, buttonIntent(6023, label).data)
        }
        val question = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6023 }.notification
        assertTrue(
            "replacing buttons must not alert again",
            question.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0,
        )
        service.onStartCommand(buttonIntent(6023, "我已上車"), 0, 5)
        assertEquals("BUS-A", ride(service).trackedVehicleId)
    }

    @Test
    fun reselectingTheSameTripDoesNotReviveADismissedQuestion() {
        val route = manualBoardingRoute()
        assertNotEquals(0L, raiseAQuestionAbout("BUS-A", route + ("tripSessionId" to "first")))
        val manager = service.getSystemService(NotificationManager::class.java)
        manager.cancel(6023)
        service.onStartCommand(startIntent(route + ("tripSessionId" to "second")), 0, 2)
        refreshAndDeliverAlerts()
        assertFalse(manager.activeNotifications.any { it.id == 6023 })
    }

    @Test
    fun pauseFollowsTheSameSetupButNotAReselectionOnTheSameRoute() {
        val route = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        service.onStartCommand(startIntent(route + ("tripSessionId" to "first")), 0, 1)
        refreshAndDeliverAlerts()
        val first = buttonIntent(6021, "停止")

        // A re-selection can keep the same detector. A screen opened later
        // without an explicit choice must still keep that newer setup's token.
        service.onStartCommand(startIntent(route + ("tripSessionId" to "second")), 0, 2)
        refreshAndDeliverAlerts()
        val second = buttonIntent(6021, "停止")
        assertNotEquals(first.data, second.data)
        assertEquals(Service.START_STICKY, service.onStartCommand(first, 0, 3))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        service.onStartCommand(startIntent(route), 0, 4)
        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(second, 0, 5))
        assertEquals("second", AppRuntimeStateStore.loadPausedTripMonitor(service)?.tripSessionId)
    }

    @Test
    fun anUnscopedLegacyButtonIsNotAnAppPauseCommand() {
        val legacy = command("PAUSE_TRIP_MONITOR")
        service.onStartCommand(startIntent(), 0, 1)
        assertEquals(Service.START_STICKY, service.onStartCommand(legacy, 0, 2))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertTrue(RouteTripMonitorService.tripPresence.isActive)

        RouteTripMonitorService.pause(service, null, "user")
        service.onStartCommand(requireNotNull(shadowOf(service.application).nextStartedService), 0, 3)
        assertEquals("user", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertFalse(RouteTripMonitorService.tripPresence.isActive)
        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(legacy, 0, 4))
        assertEquals("user", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun hyperIslandManualBoardingKeepsPauseAndSwitchesToTheDestination() {
        enableHyperIsland()
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG200", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        val waiting = islandButtons()
        assertEquals(listOf("我已上車", "暫停"), waiting.keys.toList())
        assertFalse(waiting.getValue("我已上車").hasExtra("boarding_check_id"))
        assertEquals(buttonIntent(6021, "我已上車").data, waiting.getValue("我已上車").data)
        assertEquals(buttonIntent(6021, "停止").action, waiting.getValue("暫停").action)
        service.onStartCommand(waiting.getValue("我已上車"), 0, 2)
        assertTrue(ride(service).hasBoarded)
        val notifications = shadowOf(service.getSystemService(NotificationManager::class.java))
        awaitOnMainThread("manual boarding should publish the destination without a new feed") {
            notifications.getNotification(6021)?.actions.orEmpty().any { it.title == "還沒上車" }
        }
        assertEquals(listOf("暫停"), islandButtons().keys.toList())
        val title = notifications.getNotification(6021).extras.getCharSequence(Notification.EXTRA_TITLE)
        assertTrue(title.toString().contains("三站"))
    }

    @Test
    fun hyperIslandAnswersOnlyTheQuestionItDisplayed() {
        enableHyperIsland()
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        val id = raiseAQuestionAbout("BUS-A", trip)
        assertNotEquals(0L, id)
        val prompt = islandButtons()
        assertEquals(listOf("我已上車", "還沒上車"), prompt.keys.toList())
        for ((title, intent) in prompt) {
            assertEquals(id, intent.getLongExtra("boarding_check_id", 0L))
            assertEquals(buttonIntent(6023, title).data, intent.data)
        }
        assertFalse(buttonIntent(6021, "我已上車").hasExtra("boarding_check_id"))
        service.onStartCommand(prompt.getValue("我已上車"), 0, 2)
        assertEquals("BUS-A", ride(service).trackedVehicleId)
        service.onStartCommand(prompt.getValue("還沒上車"), 0, 3)
        assertTrue("a stale answer must not undo the ride", ride(service).hasBoarded)
    }

    @Test
    fun hyperIslandDeclineDoesNotLetAnOldYesBoardTheRider() {
        enableHyperIsland()
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        assertNotEquals(0L, raiseAQuestionAbout("BUS-A", trip))
        val prompt = islandButtons()
        service.onStartCommand(prompt.getValue("還沒上車"), 0, 2)
        service.onStartCommand(prompt.getValue("我已上車"), 0, 3)
        assertFalse(ride(service).hasBoarded)
        refreshAndDeliverAlerts()
        assertEquals(listOf("我已上車", "暫停"), islandButtons().keys.toList())
    }

    @Test
    fun hyperIslandManualBoardingWithoutADestinationAsksForOne() {
        enableHyperIsland()
        val trip = threeStopSession() + mapOf("routeId" to "TXG200")
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(listOf("暫停"), islandButtons().keys.toList())
        service.onStartCommand(startIntent(trip + mapOf("boardingStopId" to 1)), 0, 2)
        refreshAndDeliverAlerts()
        service.onStartCommand(islandButtons().getValue("我已上車"), 0, 3)
        assertTrue(ride(service).hasBoarded)
        assertEquals("boarded_no_destination", awaitPause().reason)
        val prompt = shadowOf(service.getSystemService(NotificationManager::class.java))
            .getNotification(6022)
        assertEquals("已偵測上車", prompt.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun onlyTheQuestionsOwnButtonsAnswerTheQuestion() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        for (answersTheQuestion in listOf(false, true)) {
            // Bus A calls at the boarding stop and leaves.
            var busStop = stopsOf(trip).first()
            var gpsTime = nowSeconds()
            backend = { path ->
                if (path.endsWith("/realtime/buses")) {
                    busFeed("BUS-A", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
                } else {
                    null
                }
            }
            service.onStartCommand(startIntent(trip), 0, 1)
            refreshAndDeliverAlerts()
            busStop = stopsOf(trip)[1]
            gpsTime += 20
            ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()
            val checkId = ride(service).boardingCheckId
            assertTrue("A's departure must be pending as a question", checkId != 0L)
            val notifications = service.getSystemService(NotificationManager::class.java)

            if (!answersTheQuestion) {
                // Not asked yet. The rider is on another bus, one with no
                // position feed, and says so on the tracking notification.
                assertTrue(notifications.activeNotifications.none { it.id == 6023 })
                service.onStartCommand(buttonIntent(notificationId = 6021, title = "我已上車"), 0, 2)

                assertTrue(ride(service).hasBoarded)
                assertNull("an unseen question's bus is not the rider's", ride(service).trackedVehicleId)
            } else {
                // The question is shown 40 s after the departure. The service
                // reads the JVM wall clock, so the departure is aged instead.
                ReflectionHelpers.setField(
                    ReflectionHelpers.getField<Any>(service, "detector"),
                    "pendingCheckSinceMs",
                    System.currentTimeMillis() - 45_000L,
                )
                refreshAndDeliverAlerts()
                assertFalse(
                    "showing the question must not turn the tracking notification's button into an answer",
                    buttonIntent(notificationId = 6021, title = "我已上車").hasExtra("boarding_check_id"),
                )
                service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 2)

                assertEquals("yes to the question about A is a ride on A", "BUS-A", ride(service).trackedVehicleId)
            }
            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
        }
    }

    @Test
    fun buttonsMadeForAnotherTripDoNotSpeakForThisOne() {
        val outbound = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // Outbound: a bus leaves the boarding stop and the question is shown.
        var busStop = stopsOf(outbound).first()
        var gpsTime = nowSeconds() - 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-A", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(outbound), 0, 1)
        refreshAndDeliverAlerts()
        busStop = stopsOf(outbound)[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        val oldYes = buttonIntent(notificationId = 6023, title = "我已上車")
        val oldNo = buttonIntent(notificationId = 6023, title = "還沒上車")
        val oldUnprompted = buttonIntent(notificationId = 6021, title = "我已上車")

        // The rider turns to the other direction. Taps made on the outbound
        // trip's notifications are delivered only now.
        val inbound = reversed(outbound) + mapOf("boardingStopId" to 3, "destinationStopId" to 1)
        backend = { null }
        service.onStartCommand(startIntent(inbound), 0, 2)
        for (stale in listOf(oldYes, oldUnprompted)) {
            service.onStartCommand(stale, 0, 3)
            assertFalse("yes to the outbound trip is not a ride on the inbound one", ride(service).hasBoarded)
        }

        // On board the inbound bus, with its alerts under way.
        service.onStartCommand(command("MARK_BOARDED"), 0, 4)
        assertTrue(ride(service).hasBoarded)
        ReflectionHelpers.setField(service, "destinationAlertStage", 1)
        service.onStartCommand(oldNo, 0, 5)

        assertTrue("not yet, said of the outbound trip, does not undo this ride", ride(service).hasBoarded)
        assertTrue(ReflectionHelpers.getField(service, "boardingAlertSent"))
        assertEquals(1, ReflectionHelpers.getField<Int>(service, "destinationAlertStage"))
    }

    @Test
    fun aLaterQuestionsButtonsDoNotRewriteAnEarlierOnes() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // The button on a notification is a token the system keeps; what it
        // sends is whatever that token holds when it is tapped.
        fun questionButton(title: String) = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6023 }.notification.actions
            .single { it.title.toString() == title }.actionIntent
        fun raiseAQuestion(vehicleId: String): Long {
            var busStop = stopsOf(trip).first()
            var gpsTime = nowSeconds() - 60
            backend = { path ->
                if (path.endsWith("/realtime/buses")) {
                    busFeed(vehicleId, busStop, pathId = 0, gpsTimeSeconds = gpsTime)
                } else {
                    null
                }
            }
            service.onStartCommand(startIntent(trip), 0, 1)
            refreshAndDeliverAlerts()
            busStop = stopsOf(trip)[1]
            gpsTime += 20
            ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()
            ReflectionHelpers.setField(
                ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
                System.currentTimeMillis() - 45_000L,
            )
            refreshAndDeliverAlerts()
            return ride(service).boardingCheckId
        }
        val firstQuestion = raiseAQuestion("BUS-A")
        val firstYes = questionButton("我已上車")
        val firstTrip = shadowOf(firstYes).savedIntent.getLongExtra("trip_id", 0L)
        assertTrue(firstTrip != 0L)

        // The trip is stopped and started again, and asks a question of its own.
        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 2)
        Thread.sleep(5)
        val secondQuestion = raiseAQuestion("BUS-B")
        val secondYes = questionButton("我已上車")
        assertTrue(secondQuestion != firstQuestion)

        assertEquals(
            "the first question's button still answers the first question",
            firstQuestion,
            shadowOf(firstYes).savedIntent.getLongExtra("boarding_check_id", 0L),
        )
        assertEquals(firstTrip, shadowOf(firstYes).savedIntent.getLongExtra("trip_id", 0L))
        assertTrue(shadowOf(secondYes).savedIntent.getLongExtra("trip_id", 0L) != firstTrip)
        // And tapped now, it is not an answer to the second.
        service.onStartCommand(shadowOf(firstYes).savedIntent, 0, 3)
        assertFalse(ride(service).hasBoarded)
        service.onStartCommand(shadowOf(secondYes).savedIntent, 0, 4)
        assertEquals("BUS-B", ride(service).trackedVehicleId)
    }

    /** Starts [trip] with [vehicleId] at the boarding stop, drives it off, and has the question shown. */
    private fun raiseAQuestionAbout(vehicleId: String, trip: Map<String, Any?>): Long {
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds() - 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed(vehicleId, busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        busStop = stopsOf(trip)[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        return ride(service).boardingCheckId
    }

    @Test
    fun yesToAQuestionTheRiderHasSinceAnsweredNoIsNotActedOn() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        assertTrue(raiseAQuestionAbout("BUS-A", trip) != 0L)
        val yes = buttonIntent(notificationId = 6023, title = "我已上車")
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "還沒上車"), 0, 2)
        assertFalse(ride(service).hasBoarded)

        // The same trip, so the button is this trip's — but its question is over.
        service.onStartCommand(yes, 0, 3)

        assertFalse("it was the answer to a question already answered", ride(service).hasBoarded)
        assertFalse(ReflectionHelpers.getField<Boolean>(service, "boardingAlertSent"))
    }

    @Test
    fun theQuestionOnScreenAnswersTheQuestionNowPending() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        val first = raiseAQuestionAbout("BUS-A", trip)
        fun shownQuestion() = buttonIntent(notificationId = 6023, title = "我已上車")
            .getLongExtra("boarding_check_id", 0L)
        assertEquals(first, shownQuestion())

        // Some minutes on, unanswered, another bus leaves: the rider is to be
        // asked afresh, in a while. What is on screen meanwhile is still a
        // question, and tapping it must answer the one that now stands.
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
            System.currentTimeMillis() - 120_000L,
        )
        val staleYes = buttonIntent(notificationId = 6023, title = "我已上車")
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds() - 30
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-B", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        busStop = stopsOf(trip)[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        val afresh = ride(service).boardingCheckId
        assertTrue("asked afresh", afresh != 0L && afresh != staleYes.getLongExtra("boarding_check_id", 0L))
        assertFalse("but not yet due to be", ride(service).boardingPromptDue)

        assertEquals("the buttons on screen are the new question's", afresh, shownQuestion())
        service.onStartCommand(staleYes, 0, 2)
        assertFalse("a tap that was already on its way answers nothing", ride(service).hasBoarded)
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 3)
        assertTrue(ride(service).hasBoarded)
    }

    @Test
    fun notYetIsNotSaidOfABusWhoseLeavingHasTheRiderAskedAfresh() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        raiseAQuestionAbout("BUS-A", trip)
        val detector = ReflectionHelpers.getField<TripRideDetector>(service, "detector")
        // The question has stood two minutes. Another bus pulls in.
        ReflectionHelpers.setField(detector, "pendingCheckSinceMs", System.currentTimeMillis() - 120_000L)
        var gpsTime = nowSeconds() - 30
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-B", stopsOf(trip).first(), pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        val asked = ride(service).boardingCheckId
        val notYet = buttonIntent(notificationId = 6023, title = "還沒上車")
        assertEquals(asked, notYet.getLongExtra("boarding_check_id", 0L))

        // The rider taps "not yet" as that bus drives off: the report of it
        // past the stop is in, and no refresh has looked at it yet.
        gpsTime += 20
        val nextStop = stopsOf(trip)[1]
        detector.onBusReports(
            listOf(
                RideBusReport(
                    vehicleId = "BUS-B",
                    pathId = 0,
                    latitude = nextStop.getValue("lat") as Double,
                    longitude = nextStop.getValue("lon") as Double,
                    gpsTimeMs = gpsTime * 1_000L,
                    receivedAtMs = System.currentTimeMillis(),
                ),
            ),
        )
        service.onStartCommand(notYet, 0, 2)

        val afresh = ride(service).boardingCheckId
        assertTrue("the bus that just left is still to be asked about", afresh != 0L && afresh != asked)
        ReflectionHelpers.setField(detector, "pendingCheckSinceMs", System.currentTimeMillis() - 45_000L)
        refreshAndDeliverAlerts()
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 3)
        assertTrue(ride(service).hasBoarded)
        assertEquals("and it is the one bus that question is about", "BUS-B", ride(service).trackedVehicleId)
    }

    @Test
    fun notYetToAQuestionSettledSinceLeavesTheRideAndItsAlertsAlone() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds() - 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-A", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        busStop = stopsOf(trip)[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        val no = buttonIntent(notificationId = 6023, title = "還沒上車")

        // The rider says they are on board, on the tracking notification; the
        // "not yet" they had tapped on the question a moment earlier arrives
        // after it.
        service.onStartCommand(buttonIntent(notificationId = 6021, title = "我已上車"), 0, 2)
        assertTrue(ride(service).hasBoarded)
        ReflectionHelpers.setField(service, "destinationAlertStage", 1)
        service.onStartCommand(no, 0, 3)

        assertTrue("the question it answered is no longer the one pending", ride(service).hasBoarded)
        assertEquals(1, ReflectionHelpers.getField<Int>(service, "destinationAlertStage"))
    }

    @Test
    fun theAnswerAfterTwoBusesLeftCloseTogetherFollowsNeither() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 2,
        )
        val stops = stopsOf(trip)
        // Both stand at the boarding stop; A leaves, then B right behind it.
        // The service reads the JVM wall clock, which does not move with the
        // test's, so the reports are stamped in the minute leading up to now:
        // a vehicle's clock must never run ahead of the phone's.
        var busA = stops[0]
        var busB = stops[0]
        var gpsTime = nowSeconds() - 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeeds(
                    busFeed("BUS-A", busA, pathId = 0, gpsTimeSeconds = gpsTime),
                    busFeed("BUS-B", busB, pathId = 0, gpsTimeSeconds = gpsTime),
                )
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        busA = stops[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        val asked = ride(service).boardingCheckId
        assertTrue("A leaving must raise the question", asked != 0L)
        busA = stops[2]
        busB = stops[1]
        gpsTime += 20
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("B leaving right behind is part of the same question", asked, ride(service).boardingCheckId)

        // The question is shown 40 s after the first departure. The service
        // reads the JVM wall clock, so that is aged instead of waited for.
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"),
            "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 2)
        refreshAndDeliverAlerts()

        // The rider is on B. A, a stop past their destination, is not their bus.
        assertTrue(ride(service).hasBoarded)
        assertNull("the answer is as true of either bus", ride(service).trackedVehicleId)
        assertNull(ride(service).passedDestinationByStops)
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
    }

    @Test
    fun theBusTheStopFeedPlacesAtTheStopIsTheOneItsRolloverReports() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // A stands at the boarding stop, by both feeds; then it leaves, by both.
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds() - 60
        var stopFeed = stopFeed(eta = 0, plate = "BUS-A")
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-A", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                stopFeed
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        busStop = stopsOf(trip)[1]
        gpsTime += 20
        stopFeed = stopFeed(eta = 600, plate = "BBB-002")
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).boardingCheckId != 0L)

        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"),
            "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 2)

        assertEquals(
            "the rollover was tied to A by its plate, so it is no second bus",
            "BUS-A",
            ride(service).trackedVehicleId,
        )
    }

    @Test
    fun twoBusesTheStopFeedPlacesAtTheStopLeaveItsRolloverUnnamed() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // Only A at the stop; then A and B; then the ETA rolls over.
        var stopFeed = realStopFeed(atStop = listOf("BUS-A"), onTheWay = listOf("BUS-B" to 300))
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        stopFeed = realStopFeed(atStop = listOf("BUS-A", "BUS-B"))
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        stopFeed = realStopFeed(onTheWay = listOf("CCC-003" to 600))
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).boardingCheckId != 0L)
        answerTheQuestionWithYes()

        assertTrue(ride(service).hasBoarded)
        assertNull("either of the two may be the bus that left", ride(service).trackedVehicleId)
    }

    @Test
    fun aBusTheFeedFlagsAsArrivingIsAtTheStopWhateverItsEstimate() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // The vehicle reports itself pulling in with a minute and a half
        // still on its estimate — further out than an estimate alone would
        // have counted as a bus being due.
        var stopFeed = realStopFeed(atStop = listOf("AAA-001"), atStopEta = 95)
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        stopFeed = realStopFeed(onTheWay = listOf("BBB-002" to 811))
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue("the flagged bus was there, and has left", ride(service).boardingCheckId != 0L)
        answerTheQuestionWithYes()

        assertEquals("and it is the one the feed named", "AAA-001", ride(service).trackedVehicleId)
    }

    @Test
    fun aBusTheFeedOnlyFlagsAsArrivingIsABusAtTheStop() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // All the feed has of the bus is that one is arriving: no estimate
        // for the stop, and on the entry no estimate and no plate.
        val flaggedOnly = """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":null,"message":"","buses":[],""" +
            """"etas":[{"plate":null,"eta":null,"is_arriving":true,"source":"tdx","estimated":false}]}]}]}"""
        var stopFeed = flaggedOnly
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertTrue(
            "a bus is at the stop",
            ReflectionHelpers.getField<Long>(detectorOrNull(), "etaArrivingAtMs") != 0L,
        )
        assertEquals(0L, ride(service).boardingCheckId)

        stopFeed = realStopFeed(onTheWay = listOf("BBB-002" to 811))
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue("and has left", ride(service).boardingCheckId != 0L)
        answerTheQuestionWithYes()

        assertTrue(ride(service).hasBoarded)
        assertNull("the feed never said which bus it was", ride(service).trackedVehicleId)
    }

    @Test
    fun aBusTheScreensCopyOnlyFlagsAsArrivingIsABusAtTheStop() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        // As the route screen passes such an entry on.
        val flaggedOnly = mapOf(
            "eta" to null,
            "observedEta" to null,
            "observedAtMs" to observedJustNow(),
            "message" to null,
            "buses" to emptyList<Any>(),
            "etas" to listOf(
                mapOf(
                    "plate" to null, "eta" to null, "observedEta" to null, "message" to null,
                    "is_arriving" to true,
                ),
            ),
        )
        service.onStartCommand(appUpdate(trip, flaggedOnly), 0, 1)
        refreshRide()
        assertTrue(
            "a bus is at the stop",
            ReflectionHelpers.getField<Long>(detectorOrNull(), "etaArrivingAtMs") != 0L,
        )
        assertEquals(0L, ride(service).boardingCheckId)

        service.onStartCommand(appUpdate(trip, appStop(eta = 811, observedAtMs = observedJustNow())), 0, 2)
        refreshRide()

        assertTrue("and has left", ride(service).boardingCheckId != 0L)
    }

    @Test
    fun busesStillOnTheirWayAreNotBusesAtTheStop() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // As a live 台中 300 response has it: six vehicles in `buses`, the
        // nearest thirteen minutes out, the last three quarters of an hour.
        val comingLater = listOf(
            "BBB-002" to 811, "CCC-003" to 1_231, "DDD-004" to 1_651,
            "EEE-005" to 2_071, "FFF-006" to 2_431, "GGG-007" to 2_791,
        )
        for (laterBuses in listOf(comingLater, comingLater.take(1))) {
            // [named]: whether the feed says which bus is standing at the stop.
            for (named in listOf(true, false)) {
                var stopFeed = realStopFeed(
                    atStop = listOfNotNull("AAA-001".takeIf { named }),
                    onTheWay = laterBuses,
                    unnamedAtStop = !named,
                )
                backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
                service.onStartCommand(startIntent(trip), 0, 1)
                refreshAndDeliverAlerts()
                assertEquals(0L, ride(service).boardingCheckId)

                // It leaves. Every bus still listed is one that has yet to come.
                stopFeed = realStopFeed(onTheWay = laterBuses)
                ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
                refreshAndDeliverAlerts()
                assertTrue(
                    "the estimate going to ${laterBuses.first().second} s is a bus leaving, " +
                        "whatever `buses` still lists (${laterBuses.size} listed, named=$named)",
                    ride(service).boardingCheckId != 0L,
                )
                answerTheQuestionWithYes()

                assertTrue(ride(service).hasBoarded)
                assertEquals(
                    "a bus yet to arrive is never the one that left",
                    "AAA-001".takeIf { named },
                    ride(service).trackedVehicleId,
                )
                service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
            }
        }
    }

    @Test
    fun aBusListedForTheStopButStillOnItsWayIsNotAnArrival() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // Nothing is at the stop: one bus is listed for it, a quarter of an
        // hour out, and then its estimate is revised.
        var stopFeed = realStopFeed(onTheWay = listOf("BBB-002" to 811))
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        stopFeed = realStopFeed(onTheWay = listOf("BBB-002" to 900))
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()

        assertEquals("no bus was here to leave", 0L, ride(service).boardingCheckId)
    }

    @Test
    fun anEstimateThatRanOutBeforeTheTripBeganIsNotABusLeaving() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TPE1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // As a live 雙北 response has it: an estimate left at -1, explicitly
        // not arriving, with no plate and nothing in `buses`.
        fun stop(eta: Int) = """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":$eta,"message":"",""" +
            """"buses":[],"etas":[{"plate":null,"eta":$eta,"is_arriving":false,"source":"tdx","estimated":false}]}]}]}"""
        var stopFeed = stop(-1)
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else stopFeed }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        stopFeed = stop(600)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("nothing was seen to be due at the stop", 0L, ride(service).boardingCheckId)

        // The next bus counts down, runs out and is replaced: that one left.
        for (eta in listOf(40, -1, 900)) {
            stopFeed = stop(eta)
            ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()
        }
        assertTrue("a countdown that ran out and rolled over is a bus leaving", ride(service).boardingCheckId != 0L)
    }

    @Test
    fun aFailingStopFeedDoesNotSilenceTheVehicleFeed() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) {
                """[{"id":"AAA-001","direction":0,"lat":24.1,"lon":120.6,"time":1700000000}]"""
            } else {
                null
            }
        }
        val session = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        service.onStartCommand(startIntent(session), 0, 1)
        fetchLiveData()

        assertEquals("the bus at the boarding stop must be seen", "AAA-001", ride(service).nextBusVehicleId)

        // And it keeps being fetched while the stop feed sits out its backoff.
        val busFetches = requests.count { it.endsWith("/realtime/buses") }
        val stopFetches = requests.size - busFetches
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()

        assertEquals(busFetches + 1, requests.count { it.endsWith("/realtime/buses") })
        assertEquals(stopFetches, requests.count { !it.endsWith("/realtime/buses") })
    }

    @Test
    fun switchingDirectionRebuildsTheRideEvenWithTheSameBoardingStop() {
        val outbound = threeStopSession() + mapOf("boardingStopId" to 2, "destinationStopId" to 3)
        service.onStartCommand(startIntent(outbound), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        assertTrue(ride(service).hasBoarded)

        val inbound = reversed(outbound) + mapOf("destinationStopId" to 1)
        service.onStartCommand(startIntent(inbound), 0, 3)

        assertFalse("the other direction is a different trip", ride(service).hasBoarded)
        assertEquals(
            "the boarding stop is found on the new direction's stops",
            1,
            ride(service).boardingStopIndex,
        )

        // The same stops in a new order are a new line too, whatever the path id.
        service.onStartCommand(command("MARK_BOARDED"), 0, 4)
        service.onStartCommand(startIntent(inbound + mapOf("stops" to outbound.getValue("stops"))), 0, 5)
        assertFalse(ride(service).hasBoarded)
    }

    @Test
    fun aFetchStillInFlightForTheLastTripDoesNotReachTheNextOne() {
        val first = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 2)
        val anotherRoute = first + mapOf("routeKey" to 2, "routeId" to "TXG2")
        val theOtherDirection = reversed(first)
        for (next in listOf(anotherRoute, theOtherDirection)) {
            val firstStop = stopsOf(next).first()
            val oldFetchStarted = CountDownLatch(1)
            val releaseOldFetch = CountDownLatch(1)
            val answersTheNewTrip = AtomicBoolean(false)
            backend = { path ->
                val wantsBuses = path.endsWith("/realtime/buses")
                when {
                    // The new trip: its bus is a stop back, ten minutes out.
                    answersTheNewTrip.get() && wantsBuses -> busFeed("NEW-001", firstStop)
                    answersTheNewTrip.get() -> stopFeed(eta = 600, plate = "NEW-001", stopId = 2)
                    // The old one: a bus pulling in at the boarding stop.
                    wantsBuses -> busFeed("OLD-001", stopsOf(first)[1])
                    else -> {
                        oldFetchStarted.countDown()
                        releaseOldFetch.await(10, TimeUnit.SECONDS)
                        stopFeed(eta = 0, plate = "OLD-001", stopId = 2)
                    }
                }
            }
            service.onStartCommand(startIntent(first), 0, 1)
            assertTrue("the first trip's fetch never started", oldFetchStarted.await(10, TimeUnit.SECONDS))

            // The rider switches while that request is still out. Both trips
            // share stops, so everything it brings back would fit the new one.
            // From here on the backend answers for the new trip; the request
            // being held was asked before, and brings back the old trip's.
            answersTheNewTrip.set(true)
            service.onStartCommand(startIntent(next), 0, 2)
            releaseOldFetch.countDown()
            awaitQueuedRefreshes()
            fetchLiveData()

            assertEquals(
                "the new trip must see its own vehicles, at once, and none of the old trip's",
                "NEW-001",
                ride(service).nextBusVehicleId,
            )
            assertEquals(
                "the old trip's ETA must not count as a bus arriving, and so later as one leaving",
                0L,
                ride(service).boardingCheckId,
            )
            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
        }
    }

    @Test
    fun aRefreshThatPickedUpTheLastTripDoesNotTakeUpThisTripsFeeds() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) "[]" else realStopFeed(onTheWay = listOf("BBB-002" to 420))
        }
        val first = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        service.onStartCommand(startIntent(first), 0, 1)
        awaitQueuedRefreshes()
        // A refresh on the IO thread has read which trip it is for...
        val lastTrip = ReflectionHelpers.callInstanceMethod<Any>(service, "currentTrip")

        beforeTheNextRefresh {
            // ...when the rider turns to the other direction of the route,
            // which is fetched from the same endpoints...
            service.onStartCommand(startIntent(reversed(first)), 0, 2)
            // ...and only then gets as far as asking for the feeds.
            ReflectionHelpers.callInstanceMethod<Any?>(
                service,
                "requestLiveData",
                ReflectionHelpers.ClassParameter.from(lastTrip.javaClass, lastTrip),
            )
        }
        awaitQueuedRefreshes()

        // Whatever that refresh asked for was for a trip that is over, and is
        // dropped when it comes back. This trip's feeds must not have been
        // left marked as asked for by it: nothing would ever unmark them.
        requests.clear()
        ShadowSystemClock.advanceBy(60, TimeUnit.SECONDS)
        fetchLiveData()
        assertTrue("the vehicles are fetched for this trip", requests.any { it.endsWith("/realtime/buses") })
        assertTrue("and so is the stop feed", requests.any { !it.endsWith("/realtime/buses") })
    }

    @Test
    fun aRebuiltTripHearsOfTheVehiclesOnItsFirstRefresh() {
        // One bus at the middle stop, running the direction about to be chosen.
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                """[{"id":"AAA-001","direction":1,"lat":24.1045,"lon":120.6,"time":1700000000}]"""
            } else {
                null
            }
        }
        val outbound = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 2)
        service.onStartCommand(startIntent(outbound), 0, 1)
        fetchLiveData()
        assertNull("it is the other direction's bus", ride(service).nextBusVehicleId)

        // The route's vehicles were fetched a moment ago, but for a detector
        // that no longer exists; the new one must not wait out that interval.
        service.onStartCommand(startIntent(reversed(outbound)), 0, 2)
        fetchLiveData()

        assertEquals("AAA-001", ride(service).nextBusVehicleId)
    }

    @Test
    fun whatARefreshDecidedForAReplacedTripIsNotActedOn() {
        // On board with nowhere to get off: this trip's refresh ends by pausing
        // the monitor to ask for a destination.
        service.onStartCommand(startIntent(threeStopSession() + mapOf("boardingStopId" to 1)), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        fetchLiveData()

        // Before that is acted on, the rider opens another route.
        val next = tripWithDestination() + mapOf("routeKey" to 7, "routeName" to "7")
        service.onStartCommand(startIntent(next), 0, 3)
        shadowOf(Looper.getMainLooper()).idle()

        assertNull(
            "the pause meant for the old trip must not land on the new one",
            AppRuntimeStateStore.loadPausedTripMonitor(service),
        )
        assertEquals(7, ReflectionHelpers.getField<TrackingSession>(service, "session").routeKey)
    }

    @Test
    fun whatARefreshDecidedBeforeTheRiderAnsweredIsNotActedOn() {
        // Taken for on board with nowhere to get off, so this refresh too ends
        // by pausing the monitor to ask for a destination.
        service.onStartCommand(startIntent(threeStopSession() + mapOf("boardingStopId" to 1)), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        fetchLiveData()

        // Before that is acted on, the rider says they are not on the bus.
        beforeTheNextRefresh {
            service.onStartCommand(command("NOT_BOARDED"), 0, 3)
            shadowOf(Looper.getMainLooper()).idle()
        }

        assertNull(
            "a rider still waiting must not have the monitor paused as though on board",
            AppRuntimeStateStore.loadPausedTripMonitor(service),
        )
        assertNotNull(ReflectionHelpers.getField<TrackingSession?>(service, "session"))
    }

    @Test
    fun whatARefreshDecidedBeforeADestinationWasChosenIsNotActedOn() {
        val boarded = threeStopSession() + mapOf("boardingStopId" to 1)
        service.onStartCommand(startIntent(boarded), 0, 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        fetchLiveData()

        // Before the pause for want of a destination lands, the rider picks one.
        beforeTheNextRefresh {
            val chosen = mapOf("destinationStopId" to 3, "destinationStopName" to "三站")
            service.onStartCommand(startIntent(boarded + chosen), 0, 3)
            shadowOf(Looper.getMainLooper()).idle()
        }

        assertNull(
            "the ride now has somewhere to get off, and must carry on to it",
            AppRuntimeStateStore.loadPausedTripMonitor(service),
        )
        assertEquals(3, ReflectionHelpers.getField<TrackingSession>(service, "session").destinationStopId)
    }

    @Test
    fun theStopFeedTheAppHandsOverWhileOpenReachesTheDetector() {
        // With the app open the route screen sends its own copy of the stop feed
        // every few seconds, and the monitor does not fetch one of its own.
        // [atStop] is the bus the feed flags as arriving; [coming] are listed
        // for the stop too, in `buses` and with entries, while still far off.
        fun update(atStop: String?, coming: List<Pair<String, Int>>): Intent {
            val session = threeStopSession()
            val liveData = mapOf(
                "eta" to if (atStop != null) -1 else coming.first().second,
                "observedEta" to if (atStop != null) -1 else coming.first().second,
                "observedAtMs" to observedJustNow(),
                "message" to "",
                "buses" to (listOfNotNull(atStop) + coming.map { it.first }).map { mapOf("id" to it) },
                "etas" to listOfNotNull(
                    atStop?.let { mapOf("plate" to it, "eta" to -1, "message" to null, "is_arriving" to true) },
                ) + coming.map { (plate, eta) ->
                    mapOf("plate" to plate, "eta" to eta, "message" to null, "is_arriving" to false)
                },
            )
            val stops = stopsOf(session).map { stop -> stop + mapOf("liveData" to liveData) }
            return startIntent(session + mapOf("boardingStopId" to 1, "stops" to stops))
        }
        val later = listOf("BBB-002" to 811, "CCC-003" to 1_231)
        service.onStartCommand(update(atStop = "AAA-001", coming = later), 0, 1)
        refreshRide()
        assertEquals(0L, ride(service).boardingCheckId)

        service.onStartCommand(update(atStop = null, coming = later), 0, 2)
        refreshRide()

        assertTrue(
            "the bus leaving must be noticed from the app's copy of the feed too, " +
                "whatever buses that still lists for the stop",
            ride(service).boardingCheckId != 0L,
        )
    }

    @Test
    fun whatTheRouteScreenGoesOnShowingIsNotNewsFromTheFeed() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        fun arrivalNotedAt() = ReflectionHelpers.getField<Long>(
            ReflectionHelpers.getField<Any>(service, "detector"), "etaArrivingAtMs",
        )
        // A bus at the stop, observed a few seconds ago.
        val arrivalObservedAt = observedJustNow()
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = arrivalObservedAt)), 0, 1)
        refreshRide()
        val notedAt = arrivalNotedAt()
        assertTrue(notedAt > 0L)

        // A topology-only update: the stop comes as a placeholder. Its null
        // estimate is the screen having nothing to show, not the bus gone.
        Thread.sleep(5)
        service.onStartCommand(appUpdate(trip, null), 0, 2)
        refreshRide()
        assertEquals("no data is not a departure", 0L, ride(service).boardingCheckId)

        // The same observation again, as the screen sends it every few
        // seconds, and counted down meanwhile: nothing the feed has said.
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = arrivalObservedAt, shownEta = 0)), 0, 3)
        refreshRide()
        assertEquals("the same observation is not the bus still being there", notedAt, arrivalNotedAt())
        assertEquals(0L, ride(service).boardingCheckId)

        // The feed's next word: the estimate has rolled over.
        service.onStartCommand(appUpdate(trip, appStop(eta = 600, observedAtMs = observedJustNow())), 0, 4)
        refreshRide()
        assertTrue("a new observation is taken up", ride(service).boardingCheckId != 0L)
    }

    @Test
    fun anOldObservationShownAgainDoesNotBringABusBackToTheStop() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        // The screen's refreshes have been failing for five minutes, and it
        // still shows the bus that was at the stop then.
        val longAgo = System.currentTimeMillis() - 300_000L
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = longAgo)), 0, 1)
        refreshRide()
        // Then one succeeds, and shows the next bus ten minutes away.
        service.onStartCommand(appUpdate(trip, appStop(eta = 600, observedAtMs = observedJustNow())), 0, 2)
        refreshRide()

        assertEquals("that bus left five minutes ago, not now", 0L, ride(service).boardingCheckId)
    }

    @Test
    fun aStopTheScreenHasOnlyOldDataForIsNotNewsBecauseAnotherStopIs() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        // Each stop says when it was observed. The boarding stop's refreshes
        // have been failing for five minutes and it still shows the bus that
        // was there then; the stop after it is up to date.
        val longAgo = System.currentTimeMillis() - 300_000L
        service.onStartCommand(
            appUpdate(
                trip,
                appStop(eta = 0, observedAtMs = longAgo),
                nextStop = appStop(eta = 200, observedAtMs = observedJustNow()),
            ),
            0, 1,
        )
        refreshRide()
        service.onStartCommand(
            appUpdate(
                trip,
                appStop(eta = 600, observedAtMs = observedJustNow()),
                nextStop = appStop(eta = 800, observedAtMs = observedJustNow()),
            ),
            0, 2,
        )
        refreshRide()

        assertEquals("that bus left five minutes ago, not now", 0L, ride(service).boardingCheckId)
    }

    @Test
    fun anObservationOlderThanOneAlreadyTakenIsNotTheEstimateRollingOver() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val seenByTheScreen = observedJustNow()
        // The monitor's own fetch is answered from a cache made before the
        // screen's: the bus the screen saw at the stop had yet to arrive.
        val before = (seenByTheScreen - 20_000L) / 1_000L
        val stopFetches = java.util.concurrent.atomic.AtomicInteger()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                "[]"
            } else {
                stopFetches.incrementAndGet()
                """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":600,"message":"",""" +
                    """"eta_reference_at":$before,"buses":[{"id":"BBB-002"}],""" +
                    """"etas":[{"plate":"BBB-002","eta":600,"is_arriving":false}]}]}]}"""
            }
        }
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = seenByTheScreen)), 0, 1)
        refreshAndDeliverAlerts()
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()

        assertEquals(1, stopFetches.get())
        assertEquals("nothing was seen to leave: that was the stop before the bus came", 0L, ride(service).boardingCheckId)
    }

    @Test
    fun theSameObservationSentAgainDoesNotPutOffTheMonitorsOwnFetch() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) "[]" else realStopFeed(onTheWay = listOf("BBB-002" to 420))
        }
        fun stopFetches() = requests.count { !it.endsWith("/realtime/buses") }
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)

        // The screen is answered from the backend's cache: every update it
        // sends carries the observation the last one did, and a recent one.
        val current = appStop(eta = 500, observedAtMs = observedJustNow())
        service.onStartCommand(appUpdate(trip, current), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals("the first time, it is news, and stands in for a fetch", 0, stopFetches())
        for (round in 1..3) {
            ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
            beforeTheNextRefresh { service.onStartCommand(appUpdate(trip, current), 0, 1 + round) }
            refreshAndDeliverAlerts()
        }
        assertEquals("after that it is not, and the monitor's own fetch falls due as usual", 3, stopFetches())
    }

    @Test
    fun aTripBegunOnOldDataFromTheScreenFetchesItsOwnAtOnce() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) "[]" else realStopFeed(onTheWay = listOf("BBB-002" to 420))
        }
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        // The screen's refreshes were already failing when the trip began.
        val kept = appStop(eta = 500, observedAtMs = System.currentTimeMillis() - 200_000L, shownEta = 410)
        service.onStartCommand(appUpdate(trip, kept), 0, 1)
        refreshAndDeliverAlerts()

        assertEquals(1, requests.count { !it.endsWith("/realtime/buses") })
        val shown = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1)
        assertEquals("what was fetched is what is shown, not the screen's old copy", 420, shown.seconds)
    }

    /** The family's stop feed: what each of two routes says of the boarding stop, and when. */
    private fun familyStopFeed(
        main: Pair<Int?, Long>,
        variant: Pair<Int?, Long>,
        variantArriving: String? = null,
        mainArriving: String? = null,
    ): (String) -> String? = { path ->
        fun route(estimate: Pair<Int?, Long>, arriving: String? = null) =
            """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":${estimate.first},"message":"",""" +
                """"eta_reference_at":${estimate.second},"buses":[],"etas":[{"plate":""" +
                (arriving?.let { "\"$it\"" } ?: "null") +
                ""","eta":${estimate.first},"is_arriving":${arriving != null}}]}]}]}"""
        when {
            path.endsWith("/realtime/buses") -> "[]"
            path.contains("batchroutes/") ->
                """{"routes":{"TXG1":${route(main, mainArriving)},"TXG2":${route(variant, variantArriving)}}}"""
            path.endsWith("/TXG2/stops") ->
                """{"paths":[{"pathid":0,"stops":[{"stopid":"1","name":"一站",""" +
                    """"lat":${THREE_STOPS[0].first},"lon":${THREE_STOPS[0].second}}]}]}"""
            else -> null
        }
    }

    @Test
    fun aBusOneRouteOfTheFamilyHasDueIsDueWhateverAnotherRoutesEstimateSays() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // One route's estimate ran out some time ago, with nothing counting
        // down to it. The other's has a bus due this moment.
        val t = nowSeconds() - 30
        backend = familyStopFeed(main = -1 to t, variant = 0 to t)
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(0L, ride(service).boardingCheckId)

        // Both roll over to the bus after.
        backend = familyStopFeed(main = 600 to t + 20, variant = 600 to t + 20)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue("the bus that was due has left", ride(service).boardingCheckId != 0L)
    }

    @Test
    fun aRouteOfTheFamilyNotHeardFromAgainIsNotItsBusArrivingAgain() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // The variant has a bus due. The route itself has one ten minutes off.
        val t = nowSeconds() - 60
        backend = familyStopFeed(main = 600 to t, variant = 0 to t)
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        fun dueAt() = ReflectionHelpers.getField<Long>(
            ReflectionHelpers.getField<Any>(service, "detector"), "etaArrivingAtMs",
        )
        val firstDue = dueAt()
        assertTrue(firstDue != 0L)

        // Only the route itself is observed again. The variant's estimate is
        // the one already taken, and is not a bus due all over again.
        Thread.sleep(15)
        backend = familyStopFeed(main = 580 to t + 20, variant = 0 to t)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("nothing new was said of a bus due", firstDue, dueAt())
        assertEquals("nor has it left: nothing new was said of that either", 0L, ride(service).boardingCheckId)

        // Then the variant is, and its bus has gone.
        backend = familyStopFeed(main = 560 to t + 40, variant = 900 to t + 40)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).boardingCheckId != 0L)
    }

    @Test
    fun aRouteOfTheFamilyLongNotHeardFromNoLongerHoldsItsBusAtTheStop() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // The variant's bus is due — as of an observation nearly a minute and
        // a half old, and the last there will be of it.
        val t = nowSeconds()
        backend = familyStopFeed(main = 600 to t - 30, variant = 0 to t - 88)
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(0L, ride(service).boardingCheckId)

        Thread.sleep(3_000)
        backend = familyStopFeed(main = 580 to t - 10, variant = 0 to t - 88)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(
            "what the variant last said is too old to go on meaning a bus at the stop",
            ride(service).boardingCheckId != 0L,
        )
    }

    @Test
    fun aBusARouteOfTheFamilyFlaggedAsArrivingIsNotArrivingAgainWhenAnotherRouteIsObserved() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // The variant flags a bus as arriving, its estimate run out — once.
        // After that the backend goes on answering with that observation.
        val t = nowSeconds() - 60
        backend = familyStopFeed(main = 600 to t, variant = -1 to t, variantArriving = "EAL-5389")
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        val detector = ReflectionHelpers.getField<Any>(service, "detector")
        fun dueAt() = ReflectionHelpers.getField<Long>(detector, "etaArrivingAtMs")
        fun lastPlacedAtTheStop() = ReflectionHelpers.getField<Map<String, Any>>(detector, "etaArrivingVehicles")
            .getValue("EAL-5389").let { ReflectionHelpers.getField<Long>(it, "untilMs") }
        val firstDue = dueAt()
        assertTrue(firstDue != 0L)
        assertEquals(firstDue, lastPlacedAtTheStop())

        // The route itself is observed again, twice, with nothing arriving.
        for (round in 1..2) {
            Thread.sleep(15)
            backend = familyStopFeed(
                main = 600 - 20 * round to t + 20 * round, variant = -1 to t, variantArriving = "EAL-5389",
            )
            ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()
            assertEquals("the flag is the variant's, and the variant said nothing new", firstDue, dueAt())
            assertEquals("nor was its bus seen at the stop again", firstDue, lastPlacedAtTheStop())
            assertEquals("nor has it left", 0L, ride(service).boardingCheckId)
        }

        // The route itself then has a bus of its own due. That is a bus at
        // the stop, and still not the variant's seen there again.
        Thread.sleep(15)
        backend = familyStopFeed(main = 0 to t + 50, variant = -1 to t, variantArriving = "EAL-5389")
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(dueAt() > firstDue)
        assertEquals("what is said of it is as old as it was", firstDue, lastPlacedAtTheStop())

        // The variant is, and its bus has gone.
        backend = familyStopFeed(main = 540 to t + 60, variant = 900 to t + 60)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).boardingCheckId != 0L)
    }

    @Test
    fun aBusTwoRoutesOfTheFamilyListIsSeenAtTheStopWhenEitherIsObservedAgain() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // Both routes list the one bus, flagged as arriving, estimate run out.
        val t = nowSeconds() - 60
        backend = familyStopFeed(
            main = -1 to t, variant = -1 to t, variantArriving = "EAL-5389", mainArriving = "EAL-5389",
        )
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        val detector = ReflectionHelpers.getField<Any>(service, "detector")
        fun lastPlacedAtTheStop() = ReflectionHelpers.getField<Map<String, Any>>(detector, "etaArrivingVehicles")
            .getValue("EAL-5389").let { ReflectionHelpers.getField<Long>(it, "untilMs") }
        val first = lastPlacedAtTheStop()

        // Only the route itself is observed again, and still has it there.
        Thread.sleep(15)
        backend = familyStopFeed(
            main = -1 to t + 20, variant = -1 to t, variantArriving = "EAL-5389", mainArriving = "EAL-5389",
        )
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertTrue("that is the bus seen at the stop again", lastPlacedAtTheStop() > first)
    }

    @Test
    fun whatTheScreenMergedOfAFamilyIsReadRouteByRouteToo() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        backend = { path -> if (path.endsWith("/realtime/buses")) "[]" else null }
        val variantObservedAt = System.currentTimeMillis() - 30_000L
        // The stop as the route screen merges it: the route itself with a bus
        // far off, the variant with one flagged as arriving.
        fun merged(mainEta: Int, mainObservedAt: Long) = mapOf(
            "eta" to mainEta,
            "observedEta" to mainEta,
            "observedAtMs" to mainObservedAt,
            "message" to null,
            "observations" to listOf(
                mapOf("source" to "TXG1", "eta" to mainEta, "atMs" to mainObservedAt, "arriving" to false),
                mapOf("source" to "TXG2", "eta" to -1, "atMs" to variantObservedAt, "arriving" to true),
            ),
            "buses" to emptyList<Any>(),
            "etas" to listOf(
                mapOf(
                    "plate" to "EAL-5389", "eta" to -1, "observedEta" to -1, "is_arriving" to true,
                    "routes" to listOf("TXG2"),
                ),
                mapOf(
                    "plate" to "MAIN-001", "eta" to mainEta, "observedEta" to mainEta, "is_arriving" to false,
                    "routes" to listOf("TXG1"),
                ),
            ),
        )
        service.onStartCommand(appUpdate(trip, merged(600, variantObservedAt)), 0, 1)
        refreshAndDeliverAlerts()
        val detector = ReflectionHelpers.getField<Any>(service, "detector")
        fun dueAt() = ReflectionHelpers.getField<Long>(detector, "etaArrivingAtMs")
        fun lastPlacedAtTheStop() = ReflectionHelpers.getField<Map<String, Any>>(detector, "etaArrivingVehicles")
            .getValue("EAL-5389").let { ReflectionHelpers.getField<Long>(it, "untilMs") }
        val firstDue = dueAt()
        assertTrue("the variant's bus is arriving", firstDue != 0L)

        // The screen refreshes, and only the route itself has anything new.
        Thread.sleep(15)
        service.onStartCommand(appUpdate(trip, merged(580, variantObservedAt + 10_000L)), 0, 2)
        assertEquals("the flag is the variant's, and the variant said nothing new", firstDue, dueAt())
        assertEquals(firstDue, lastPlacedAtTheStop())
        assertEquals(0L, ride(service).boardingCheckId)
    }

    @Test
    fun aNewTripIsToldWhatTheLastOneWasToldAlready() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val observedAt = nowSeconds() - 5
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                "[]"
            } else {
                """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":0,"message":"",""" +
                    """"eta_reference_at":$observedAt,"buses":[],""" +
                    """"etas":[{"plate":null,"eta":0,"is_arriving":false}]}]}]}"""
            }
        }
        fun dueAt() = ReflectionHelpers.getField<Long>(
            ReflectionHelpers.getField<Any>(service, "detector"), "etaArrivingAtMs",
        )
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertTrue(dueAt() != 0L)

        // The same route under another key is another trip, with a detector
        // that has heard nothing: the backend's one observation is news to it.
        service.onStartCommand(startIntent(trip + mapOf("routeKey" to 2)), 0, 2)
        refreshAndDeliverAlerts()
        assertTrue("the bus due is due for the new trip too", dueAt() != 0L)
    }

    @Test
    fun anObservationGrownTooOldToCountIsNotNewsWhenItIsFetchedAgain() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        // The variant's bus is due, as of an observation nearly a minute and a
        // half old — and that is what the backend goes on answering with.
        val t = nowSeconds()
        backend = familyStopFeed(main = 600 to t - 30, variant = 0 to t - 88)
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        fun dueAt() = ReflectionHelpers.getField<Long>(
            ReflectionHelpers.getField<Any>(service, "detector"), "etaArrivingAtMs",
        )
        assertTrue(dueAt() != 0L)

        // It grows too old to mean a bus at the stop, and the route's own
        // estimate moving on is that bus gone.
        Thread.sleep(3_000)
        backend = familyStopFeed(main = 580 to t - 20, variant = 0 to t - 88)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals(0L, dueAt())

        // Fetched once more, it is the observation it was: told already.
        backend = familyStopFeed(main = 560 to t - 10, variant = 0 to t - 88)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("the same observation is not a bus due all over again", 0L, dueAt())
    }

    @Test
    fun theSameObservationFromTheScreenAndFromTheMonitorsOwnFetchIsOneObservation() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val observedAt = (nowSeconds() - 5) * 1_000L
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                "[]"
            } else {
                """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":0,"message":"",""" +
                    """"eta_reference_at":${observedAt / 1_000L},"buses":[],""" +
                    """"etas":[{"plate":null,"eta":0,"is_arriving":false}]}]}]}"""
            }
        }
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = observedAt)), 0, 1)
        refreshAndDeliverAlerts()
        fun dueAt() = ReflectionHelpers.getField<Long>(
            ReflectionHelpers.getField<Any>(service, "detector"), "etaArrivingAtMs",
        )
        val firstDue = dueAt()
        assertTrue(firstDue != 0L)

        // The monitor's own fetch falls due and is answered from the same
        // backend snapshot the screen had.
        Thread.sleep(15)
        ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("it is the route's one observation, whichever way it came", firstDue, dueAt())
    }

    @Test
    fun newsOfOtherStopsDoesNotPutOffFetchingTheBoardingStop() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) "[]" else realStopFeed(onTheWay = listOf("BBB-002" to 420))
        }
        fun stopFetches() = requests.count { !it.endsWith("/realtime/buses") }
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)

        // The screen has nothing for the boarding stop, and news of the next
        // one every time.
        for (round in 0..3) {
            if (round > 0) {
                ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
            }
            beforeTheNextRefresh {
                service.onStartCommand(
                    appUpdate(trip, null, nextStop = appStop(eta = 300, observedAtMs = observedJustNow())),
                    0, 1 + round,
                )
            }
            refreshAndDeliverAlerts()
        }
        assertEquals("the boarding stop is fetched every time it falls due", 4, stopFetches())
    }

    @Test
    fun aMissingStopFeedCannotKeepAnExpiredEstimateInThePostedNotification() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
            "appInForeground" to false,
        )
        val requests = java.util.concurrent.atomic.AtomicInteger()
        val eta = java.util.concurrent.atomic.AtomicInteger(120)
        backend = { path ->
            when {
                path.endsWith("/realtime/buses") -> "[]"
                path.endsWith("/realtime") -> {
                    requests.incrementAndGet()
                    eta.get().takeIf { it >= 0 }?.let { stopFeed(it, "BUS-1") }
                }
                else -> null
            }
        }
        fun postedText(): String {
            refreshAndDeliverAlerts()
            val posted = service.getSystemService(NotificationManager::class.java)
                .activeNotifications.single { it.id == 6021 }.notification
            return posted.extras.getString(Notification.EXTRA_TEXT).orEmpty()
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        assertTrue(postedText().contains("2 分"))
        assertEquals(1, requests.get())
        eta.set(-1)
        ShadowSystemClock.advanceBy(89, TimeUnit.SECONDS)
        assertTrue(postedText().contains("2 分"))
        assertEquals(2, requests.get())
        ShadowSystemClock.advanceBy(2, TimeUnit.SECONDS)
        assertFalse(postedText().contains("2 分"))
        ShadowSystemClock.advanceBy(5, TimeUnit.MINUTES)
        assertFalse(postedText().contains("2 分"))
        assertFalse(ride(service).hasBoarded)
        assertTrue(requests.get() >= 3)
        eta.set(240)
        ShadowSystemClock.advanceBy(3, TimeUnit.MINUTES)
        assertTrue(postedText().contains("4 分"))
    }

    private fun displayedStops(): Map<Int, LiveStopState> {
        awaitQueuedRefreshes()
        val session = ReflectionHelpers.getField<TrackingSession>(service, "session")
        return ReflectionHelpers.callInstanceMethod(
            service, "fetchLiveStopMap", ReflectionHelpers.ClassParameter.from(TrackingSession::class.java, session),
        )
    }

    @Test
    fun replayedSourceOnlyEstimateDoesNotGetAnotherNinetySeconds() =
        expiredSourceCannotBeRenewedByAReference(null)

    @Test
    fun aNewCountdownReferenceCannotRenewExpiredSourceData() =
        expiredSourceCannotBeRenewedByAReference(nowSeconds())

    private fun expiredSourceCannotBeRenewedByAReference(reference: Long?) {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val source = nowSeconds() - 120
        backend = { path ->
            if (path.endsWith("/realtime")) {
                """{"paths":[{"pathid":0,"stops":[{"stopid":1,"eta":120,"updated_at":$source,"eta_reference_at":$reference}]}]}"""
            } else "[]"
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        val raw = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1)
        assertEquals("detector time is independent", reference?.times(1000L), raw.observedAtMs)
        assertNull(displayedStops()[1])
    }

    @Test
    fun aFreshVariantDoesNotRenewTheEarlierArrivalOrAnOldVehicle() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        val t = nowSeconds()
        backend = familyStopFeed(main = 0 to t - 80, variant = 360 to t, mainArriving = "OLD-001")
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(0, displayedStops().getValue(1).seconds)
        ShadowSystemClock.advanceBy(15, TimeUnit.SECONDS)
        val current = displayedStops().getValue(1)
        assertEquals(360, current.seconds)
        assertTrue(current.etaEntries.none { it.vehicleId == "OLD-001" })
        assertFalse(current.vehicleIds.contains("OLD-001"))
        assertEquals(0L, ride(service).boardingCheckId)
    }

    @Test
    fun aFreshEarlierEstimateCannotReviveThePinnedBusOfAnExpiredRoute() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        val t = nowSeconds()
        backend = familyStopFeed(main = 360 to t - 80, variant = 120 to t, mainArriving = "OLD-001")
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        assertTrue(displayedStops().getValue(1).vehicleIds.contains("OLD-001"))
        ShadowSystemClock.advanceBy(15, TimeUnit.SECONDS)
        val current = displayedStops().getValue(1)
        assertEquals(120, current.seconds)
        assertTrue(current.etaEntries.none { it.vehicleId == "OLD-001" })
        assertFalse(current.vehicleIds.contains("OLD-001"))
        assertEquals(listOf("TXG2"), current.observations.map { it.source })
    }

    @Test
    fun handingOffAStopDoesNotRenewTheSourceEvenBeforeTheFirstRefresh() {
        val t = System.currentTimeMillis()
        checkHandoff(appStop(121, t) + mapOf("updatedAtMs" to t - 81_000L), "2 分", "--")
    }

    @Test
    fun handingOffSharedStopsExpiresOnlyTheOlderSource() {
        val t = System.currentTimeMillis()
        val live = appStop(121, t) + mapOf(
            "observations" to listOf(
                mapOf("source" to "TXG307", "eta" to 121, "atMs" to t, "updatedAtMs" to t - 81_000L),
                mapOf("source" to "TXG3072", "eta" to 390, "atMs" to t - 45_000L, "displayEta" to 345),
            ),
        )
        checkHandoff(live, "2 分", "5 分")
    }

    @Test
    fun expiringASiblingCannotRestoreAnArrivalHiddenByTheScreen() =
        checkHandoff(mergedHandoff(0, null), "--", "--")

    @Test
    fun expiringASiblingDoesNotUndoAnUnplatedCountdown() =
        checkHandoff(mergedHandoff(121, 76), "1 分", "1 分")

    @Test
    fun anUnplatedRawEntryCannotOverrideTheDisplayedCountdown() {
        val entry = mapOf("plate" to null, "eta" to 121, "observedEta" to 121, "routes" to listOf("TXG307"))
        checkHandoff(mergedHandoff(121, 76) + mapOf("etas" to listOf(entry)), "1 分", "1 分")
    }

    @Test
    fun expiringASiblingKeepsAnExplicitArrivalWithNoTime() =
        checkHandoff(mergedHandoff(-1, -1), "進站中", "進站中")

    // The old screen protocol omitted per-route display ETAs and source clocks.
    private fun mergedHandoff(raw: Int, shown: Int?): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val t = now - 45_000L
        return mapOf(
            "eta" to shown, "observedEta" to shown?.let { raw }, "observedAtMs" to shown?.let { t },
            "observations" to listOf(
                mapOf("source" to "TXG307", "eta" to raw, "atMs" to t, "arriving" to (raw <= 0)),
                mapOf("source" to "TXG3072", "eta" to 360, "atMs" to now - 81_000L),
            ),
            "etas" to emptyList<Any>(), "buses" to emptyList<Any>(),
        )
    }

    private fun checkHandoff(live: Map<String, Any?>, before: String, after: String) {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG307", "boardingStopId" to 1, "destinationStopId" to 3,
            "appInForeground" to false, "familyRouteIds" to listOf("TXG307", "TXG3072"),
        )
        val requests = java.util.concurrent.atomic.AtomicInteger()
        backend = { path ->
            if (path.endsWith("/realtime")) requests.incrementAndGet()
            if (path.endsWith("/realtime/buses")) "[]" else null
        }
        val notifications = shadowOf(service.getSystemService(NotificationManager::class.java))
        fun checkNotification(expected: String) {
            refreshAndDeliverAlerts()
            val text = notifications.getNotification(6021).extras.getString(Notification.EXTRA_TEXT).orEmpty()
            val arriving = expected == "進站中"
            assertEquals(text, arriving, notifications.getNotification(6022) != null)
            assertEquals(arriving, ReflectionHelpers.getField<Boolean>(service, "boardingAlertSent"))
            assertTrue(text, text.contains(expected))
        }
        service.onStartCommand(appUpdate(trip, live), 0, 1)
        checkNotification(before)
        ShadowSystemClock.advanceBy(12, TimeUnit.SECONDS)
        checkNotification(after)
        assertEquals(0, requests.get())
        assertFalse(ride(service).hasBoarded)
        assertEquals(0L, ride(service).boardingCheckId)
    }

    @Test
    fun updatingTheBoardingStopCannotReviveAnotherStopsEstimate() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 2)
        val t = System.currentTimeMillis() - 5_000L
        service.onStartCommand(appUpdate(trip, appStop(120, t), nextStop = appStop(360, t - 75_000L)), 0, 1)
        assertEquals(360, displayedStops()[2]?.seconds)

        ShadowSystemClock.advanceBy(15, TimeUnit.SECONDS)
        service.onStartCommand(appUpdate(trip, appStop(95, System.currentTimeMillis())), 0, 2)
        val refreshed = displayedStops()
        assertEquals(95, refreshed[1]?.seconds)
        assertNull("the other stop was observed over 90 seconds ago", refreshed[2])
        assertEquals(0L, ride(service).boardingCheckId)
    }

    @Test
    fun whatTheMonitorFetchedIsNotReplacedByAnEarlierObservationFromTheScreen() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val fetchedAt = nowSeconds() - 5
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                "[]"
            } else {
                """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":420,"message":"",""" +
                    """"eta_reference_at":$fetchedAt,"buses":[],"etas":[]}]}]}"""
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        refreshAndDeliverAlerts()
        fun shown() = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1).seconds
        assertEquals(420, shown())

        // The screen is a refresh behind: recent, but from before that.
        service.onStartCommand(
            appUpdate(trip, appStop(eta = 500, observedAtMs = (fetchedAt - 15) * 1_000L)), 0, 2,
        )
        assertEquals(420, shown())
    }

    @Test
    fun theBoardingStopIsNewsWhenItIsEvenIfAnotherStopWasObservedLater() {
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        // The screen's stops are not all observed together. The stop after
        // the boarding stop is already twenty seconds ahead of it.
        val t = System.currentTimeMillis() - 40_000L
        val ahead = appStop(eta = 300, observedAtMs = t + 20_000L)
        service.onStartCommand(appUpdate(trip, appStop(eta = 0, observedAtMs = t), nextStop = ahead), 0, 1)
        refreshRide()
        // The boarding stop catches up: its bus has gone. Nothing else is newer.
        service.onStartCommand(
            appUpdate(trip, appStop(eta = 600, observedAtMs = t + 10_000L), nextStop = ahead), 0, 2,
        )
        refreshRide()

        assertTrue("the boarding stop's own estimate rolled over", ride(service).boardingCheckId != 0L)
        val shown = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1)
        assertEquals("and it is what the monitor shows", 600, shown.seconds)
    }

    @Test
    fun anAnswerForARouteSinceDroppedFromTheFamilyAndPutBackIsNotThisRequestsAnswer() =
        theRequestFromBeforeARouteWasDroppedAndPutBackEnds { "[]" }

    @Test
    fun aFailureForARouteSinceDroppedFromTheFamilyAndPutBackIsNotThisRequestsFailure() =
        theRequestFromBeforeARouteWasDroppedAndPutBackEnds { error("not something the fetch expects") }

    private fun theRequestFromBeforeARouteWasDroppedAndPutBackEnds(itsAnswer: () -> String) {
        val withVariant = threeStopSession() + mapOf(
            "routeId" to "TXG1",
            "familyRouteIds" to listOf("TXG1", "TXG2"),
            "boardingStopId" to 1,
            "destinationStopId" to 3,
        )
        val withoutIt = withVariant + mapOf("familyRouteIds" to listOf("TXG1"))
        val variantRequests = java.util.concurrent.atomic.AtomicInteger()
        val firstAsked = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val releaseLater = CountDownLatch(1)
        backend = { path ->
            when {
                path == "/api/v1/routes/TXG2/realtime/buses" ->
                    if (variantRequests.incrementAndGet() == 1) {
                        firstAsked.countDown()
                        releaseFirst.await(20, TimeUnit.SECONDS)
                        itsAnswer()
                    } else {
                        releaseLater.await(20, TimeUnit.SECONDS)
                        "[]"
                    }
                path.endsWith("/realtime/buses") -> "[]"
                else -> null
            }
        }
        try {
            service.onStartCommand(startIntent(withVariant), 0, 1)
            assertTrue(firstAsked.await(10, TimeUnit.SECONDS))
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            val theRide = ReflectionHelpers.getField<Any>(service, "detector")
            // The screen loses the variant for a moment and finds it again.
            service.onStartCommand(startIntent(withoutIt), 0, 3)
            service.onStartCommand(startIntent(withVariant), 0, 4)
            assertTrue("it is the same ride throughout", ReflectionHelpers.getField<Any>(service, "detector") === theRide)
            awaitOnMainThread("the variant being asked for again") {
                refreshWithoutWaiting()
                variantRequests.get() == 2
            }

            // The first request is answered with the second still out, and
            // nothing else: every other request has come back by now.
            awaitOnMainThread("only the two requests being out") { service.feedFetchesInFlight.get() == 2 }
            releaseFirst.countDown()
            awaitOnMainThread("the first request ending") { service.feedFetchesInFlight.get() == 1 }
            ShadowSystemClock.advanceBy(90, TimeUnit.SECONDS)
            refreshWithoutWaiting()
            // Requests go out on threads of their own; whatever else this
            // refresh asked for comes back, and one request is left out.
            awaitOnMainThread("no request but the one already out") { service.feedFetchesInFlight.get() == 1 }
            assertEquals("the request now out is still out, and is not sent a third time", 2, variantRequests.get())
        } finally {
            releaseFirst.countDown()
            releaseLater.countDown()
        }
        awaitQueuedRefreshes()
    }

    @Test
    fun theMonitorFetchesForItselfWhileTheRouteScreenHasNothingNew() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            if (path.endsWith("/realtime/buses")) "[]" else realStopFeed(onTheWay = listOf("BBB-002" to 420))
        }
        fun stopFetches() = requests.count { !it.endsWith("/realtime/buses") }
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)

        // What the screen has is current: the monitor does not fetch it again.
        service.onStartCommand(appUpdate(trip, appStop(eta = 500, observedAtMs = observedJustNow())), 0, 1)
        refreshAndDeliverAlerts()
        assertEquals(0, stopFetches())

        // Its refreshes begin to fail. It goes on sending what it has, every
        // few seconds; that must not keep putting off the monitor's own fetch.
        val kept = appStop(eta = 500, observedAtMs = System.currentTimeMillis() - 200_000L, shownEta = 410)
        for (round in 1..3) {
            ShadowSystemClock.advanceBy(25, TimeUnit.SECONDS)
            beforeTheNextRefresh { service.onStartCommand(appUpdate(trip, kept), 0, 1 + round) }
            refreshAndDeliverAlerts()
        }
        assertEquals("one fetch for each time the stop feed fell due", 3, stopFetches())
        val shown = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops").getValue(1)
        assertEquals("and what was fetched is what is shown, not the screen's old copy", 420, shown.seconds)
    }

    @Test
    fun aBusNamedAtStopsItHasYetToReachIsNotShownAsHavingReachedThem() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        fun progress(): Int {
            val extras = service.getSystemService(NotificationManager::class.java)
                .activeNotifications.single { it.id == 6021 }.notification.extras
            // Three stops span two legs. A missing progress bar must not count as zero.
            assertEquals(200, extras.getInt(Notification.EXTRA_PROGRESS_MAX, -1))
            return extras.getInt(Notification.EXTRA_PROGRESS, -1)
        }
        // The feed names the tracked bus at each stop still ahead of it, with
        // its estimate there. [reached] is the stop it is flagged arriving at.
        fun stopFeedNamingTheBus(reached: Int?) = (2..3).joinToString(
            ",", prefix = """{"paths":[{"pathid":0,"stops":[""", postfix = "]}]}",
        ) { stopId ->
            val eta = if (stopId == reached) -1 else 450 * (stopId - 1)
            """{"stopid":"$stopId","eta":$eta,"message":"","buses":[{"id":"TRACKED-001"}],""" +
                """"etas":[{"plate":"TRACKED-001","eta":$eta,"is_arriving":${stopId == reached}}]}"""
        }
        var stopFeed = stopFeedNamingTheBus(reached = null)
        var busPath = 0
        var gpsTime = nowSeconds() - 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("TRACKED-001", stopsOf(trip).first(), pathId = busPath, gpsTimeSeconds = gpsTime)
            } else {
                stopFeed
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertEquals("TRACKED-001", ride(service).trackedVehicleId)

        // No phone fix, and the vehicle's position stops being usable.
        busPath = 1
        gpsTime += 30
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("TRACKED-001", ride(service).trackedVehicleId)
        assertEquals(-1, ride(service).progressStopIndex)
        assertEquals(
            "an estimate of 450 s for the second stop is not the bus being there",
            0,
            progress(),
        )

        // The feed has it arriving at the second stop: that much is known.
        stopFeed = stopFeedNamingTheBus(reached = 2)
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("arriving at the second stop completes one of two legs", 100, progress())
    }

    @Test
    fun skippingTheDestinationStillRaisesTheOvershootAlert() {
        jumpPastDestination()
        val arrivalAt = ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs")
        assertTrue("passing the destination must start the arrival clock", arrivalAt > 0L)

        // The service uses the JVM wall clock, not Robolectric's uptime. Age
        // its recorded baseline instead of waiting for the real deadline.
        val beforeDeadline = System.currentTimeMillis() - 30_000L
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", beforeDeadline)
        refreshAndDeliverAlerts()
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals("not told yet", TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)
        assertEquals(
            "later overshot snapshots must not restart the clock",
            beforeDeadline,
            ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"),
        )

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 45_000L)
        refreshAndDeliverAlerts()

        assertToldOfOvershoot()
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("可能坐過站了", alert.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun skippingTheDestinationStillPausesAfterArrivalGraceWhenOffRoute() {
        // A rider who got off and walked away from the road: one fix thrown
        // wide cannot say so, the second can, and the trip ends as arrived.
        boardHeadingForTheSecondStop()
        for (age in 120L downTo 48L step 12) {
            feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = age)
        }
        // About 400 m off the line: beyond the 300 m the route allows here.
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 24L, lateralMeters = 400.0)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertNull("one fix thrown wide is not the rider gone", AppRuntimeStateStore.loadPausedTripMonitor(service))

        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 0L, lateralMeters = 400.0)
        assertEquals(AlightingEvidence.LEFT_THE_ROUTE, ride(service).alightingEvidence)
        refreshAndDeliverAlerts()

        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun aLoneFreshFixOffTheRouteIsNotTheRiderGone() {
        // The fixes on the road have all gone stale; the only fresh one is
        // thrown wide. One fix cannot say the rider left the route.
        boardHeadingForTheSecondStop()
        for (age in 180L downTo 120L step 12) {
            feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = age)
        }
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 24L, lateralMeters = 400.0)
        assertNotEquals(AlightingEvidence.LEFT_THE_ROUTE, ride(service).alightingEvidence)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))

        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 0L, lateralMeters = 400.0)
        assertEquals(AlightingEvidence.LEFT_THE_ROUTE, ride(service).alightingEvidence)
    }

    @Test
    fun ridingOnPastTheDestinationRaisesTheOvershootAlertBeforeTheNextStop() {
        // 茄苳腳, 2026-12-04: the next stop 454 m on. The bus was 227 m past
        // the destination when the trip ended as "arrived", unannounced.
        boardHeadingForTheSecondStop()
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 40)
        feedFixPast(destinationStop = 1, meters = 80.0, ageSeconds = 28)
        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 16)
        feedFixPast(destinationStop = 1, meters = 280.0, ageSeconds = 4)
        assertNull("the next stop is not reached", ride(service).passedDestinationByStops)
        assertTrue(ride(service).carriedPastDestination)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()

        assertToldOfOvershoot()
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("可能坐過站了", alert.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("你已經過 二站", alert.extras.getString(Notification.EXTRA_TEXT))
    }

    @Test
    fun beingCarriedPastTheDestinationStandsThroughTheConfirmationDelay() {
        // The first fixes past the destination already have the rider carried
        // 200 m on, between stops, and the countdown starts from them. Then
        // the bus stops at the lights: by the time the warning is due, the
        // fixes the riding-on window holds are all standing still.
        boardHeadingForTheSecondStop()
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 80)
        feedFixPast(destinationStop = 1, meters = 100.0, ageSeconds = 68)
        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 56)
        assertTrue(ride(service).carriedPastDestination)
        refreshAndDeliverAlerts()
        assertTrue(
            "the countdown starts from being carried past",
            ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs") != 0L,
        )
        assertNull("not confirmed yet", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals("not confirmed yet", TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)

        for (age in 44L downTo 8L step 12) {
            feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = age)
        }
        assertFalse("no longer riding on", ride(service).ridingOnPastDestination)
        assertNull("the next stop is not reached", ride(service).passedDestinationByStops)
        // The countdown started with the fix of 56 s ago; the clock the fixes
        // are stamped by does not move on here.
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 56_000L)
        refreshAndDeliverAlerts()

        assertToldOfOvershoot()
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("可能坐過站了", alert.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun beingCarriedPastOneDestinationSaysNothingOfTheNext() {
        boardHeadingForTheSecondStop()
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 28)
        feedFixPast(destinationStop = 1, meters = 100.0, ageSeconds = 16)
        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 4)
        assertTrue(ride(service).carriedPastDestination)

        // The rider moves the destination on to the third stop, still ahead.
        val trip = stopSession(THREE_STOPS) + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        service.onStartCommand(startIntent(trip), 0, 3)
        awaitQueuedRefreshes()
        refreshRide()

        assertTrue("the same ride goes on", ride(service).hasBoarded)
        assertFalse(ride(service).carriedPastDestination)
    }

    @Test
    fun ridingOnPastTheDestinationHoldsTheTripOpenUntilItIsClear() {
        boardHeadingForTheSecondStop()
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 30)
        feedFixPast(destinationStop = 1, meters = 60.0, ageSeconds = 18)
        feedFixPast(destinationStop = 1, meters = 100.0, ageSeconds = 6)
        assertTrue(ride(service).ridingOnPastDestination)
        assertFalse(ride(service).carriedPastDestination)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertNull("still moving off along the route: not over as arrived", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals(TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)

        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 0)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
    }

    @Test
    fun walkingOnPastTheDestinationEndsTheTripAsArrived() {
        boardHeadingForTheSecondStop()
        // Got off at the stop and walked on along the road, at 1.4 m/s.
        for (step in 0..6) {
            feedFixPast(destinationStop = 1, meters = 30.0 * step, ageSeconds = 130L - 21L * step)
        }
        assertFalse(ride(service).ridingOnPastDestination)
        assertEquals(AlightingEvidence.WALKING, ride(service).alightingEvidence)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()

        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertTrue(
            service.getSystemService(NotificationManager::class.java).activeNotifications
                .none { it.notification.extras.getString(Notification.EXTRA_TITLE) == "可能坐過站了" },
        )
    }

    @Test
    fun aBusStandingAtTheDestinationForMinutesKeepsTheTripOpenForAnOvershoot() {
        boardHeadingForTheSecondStop()
        // At the stop for three minutes — people getting on and off, then the
        // lights — with the rider still on board, still.
        for (age in 240L downTo 60L step 12) {
            feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = age)
        }
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 240_000L)
        refreshAndDeliverAlerts()
        assertNull(ride(service).alightingEvidence)
        assertNull("standing still is not getting off", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals(TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)

        // Then it moves off, with them on it.
        for ((age, meters) in listOf(48L to 30.0, 36L to 80.0, 24L to 130.0, 12L to 180.0, 0L to 230.0)) {
            feedFixPast(destinationStop = 1, meters = meters, ageSeconds = age)
        }
        refreshAndDeliverAlerts()

        assertToldOfOvershoot()
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("你已經過 二站", alert.extras.getString(Notification.EXTRA_TEXT))
    }

    @Test
    fun stopAndGoTrafficPastTheDestinationIsRiddenNotWalked() {
        boardHeadingForTheSecondStop()
        // Out of the stop in bursts — 50 m in 12 s — between the lights and
        // a queue, never more than 140 m on, then stuck.
        val crawl = listOf(
            250L to 0.0, 238L to 0.0, 226L to 0.0, 214L to 0.0,
            202L to 50.0, 190L to 50.0, 178L to 50.0, 166L to 50.0,
            154L to 100.0, 142L to 100.0, 130L to 100.0,
            118L to 140.0, 106L to 140.0, 94L to 140.0,
            82L to 140.0, 70L to 140.0, 60L to 140.0,
        )
        crawl.forEach { (age, meters) -> feedFixPast(destinationStop = 1, meters = meters, ageSeconds = age) }
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 250_000L)
        refreshAndDeliverAlerts()
        assertFalse(ride(service).carriedPastDestination)
        assertNull(ride(service).alightingEvidence)
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertEquals(TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)

        // The queue clears.
        for ((age, meters) in listOf(48L to 170.0, 36L to 220.0, 24L to 270.0, 12L to 320.0, 0L to 370.0)) {
            feedFixPast(destinationStop = 1, meters = meters, ageSeconds = age)
        }
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
    }

    @Test
    fun aCrawlWithNoBurstsIsNotWalkingWhenThePhoneMeasuresItsSpeed() {
        boardHeadingForTheSecondStop()
        // 60 m in 72 s, never 3 m/s between fixes — but the phone has the bus
        // at a vehicle's speed between its stops.
        for ((index, age) in (72L downTo 0L step 12).withIndex()) {
            feedFixPast(
                destinationStop = 1, meters = 10.0 * index, ageSeconds = age,
                speed = if (index % 2 == 0) 0f else 4f,
            )
        }
        assertNull(ride(service).alightingEvidence)
        // The same fixes, with the phone's speed at a walk, are walking.
        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 9)
        boardHeadingForTheSecondStop()
        for ((index, age) in (72L downTo 0L step 12).withIndex()) {
            feedFixPast(destinationStop = 1, meters = 10.0 * index, ageSeconds = age, speed = 1.2f)
        }
        assertEquals(AlightingEvidence.WALKING, ride(service).alightingEvidence)
    }

    @Test
    fun theBusGoingOnWithoutTheRiderEndsTheTripAsArrived() {
        var buses = "[]"
        backend = { path -> if (path.endsWith("/realtime/buses")) buses else null }
        boardHeadingForTheSecondStop(routeId = "TXG1")
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "trackedVehicleId", "RIDE-001",
        )
        // Off the bus and standing at the stop.
        for (age in 120L downTo 0L step 12) {
            feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = age)
        }
        val destination = THREE_STOPS[1]
        fun busAt(metersPast: Double, gpsAgeSeconds: Long) = busFeed(
            "RIDE-001",
            mapOf("lat" to destination.first + metersPast / 111_000.0, "lon" to destination.second),
            pathId = 0,
            gpsTimeSeconds = nowSeconds() - gpsAgeSeconds,
        )
        buses = busAt(0.0, 60)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 70_000L)
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("RIDE-001", ride(service).trackedVehicleId)
        assertNull("the bus is still at the stop with them", AppRuntimeStateStore.loadPausedTripMonitor(service))

        // 45 s on, by the bus's own clock, it is 250 m on; the rider was at
        // the stop at that moment.
        buses = busAt(250.0, 15)
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()

        // The trip ends as arrived only once something shows the rider got off:
        // a bus that stood with them at the stop would hold it open.
        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun walkingOnToTheNextStopWithStopsOnTheWayIsNotAMissedStop() {
        // The next stop 120 m on. The rider got off and walks on to it, in
        // short goes, waiting at crossings: never 50 m in a minute and a half.
        boardHeadingForTheSecondStop(stops = DESTINATION_THEN_A_NEAR_STOP)
        val walk = listOf(
            280L to 0.0, 270L to 13.0, 260L to 27.0, 250L to 40.0,
            240L to 40.0, 230L to 40.0, 220L to 40.0, 210L to 40.0, 200L to 40.0, 190L to 40.0,
            180L to 53.0, 170L to 67.0, 160L to 80.0,
            150L to 80.0, 140L to 80.0, 130L to 80.0, 120L to 80.0, 110L to 80.0, 100L to 80.0,
            90L to 93.0, 80L to 107.0, 70L to 120.0,
            60L to 120.0, 50L to 120.0, 40L to 120.0, 30L to 120.0, 20L to 120.0, 10L to 120.0,
            0L to 125.0,
        )
        walk.forEach { (age, meters) -> feedFixPast(destinationStop = 1, meters = meters, ageSeconds = age) }
        assertEquals("at the next stop", 1, ride(service).passedDestinationByStops)
        assertNull(ride(service).alightingEvidence)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 290_000L)
        refreshAndDeliverAlerts()
        assertNull("reaching it on foot is not riding past it", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertTrue(
            service.getSystemService(NotificationManager::class.java).activeNotifications
                .none { it.notification.extras.getString(Notification.EXTRA_TITLE) == "可能坐過站了" },
        )

        // Nothing has shown them getting off, but the trip is not held open
        // past five minutes for it.
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 301_000L)
        refreshAndDeliverAlerts()
        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun aDestinationAtTheEndOfTheLineIsNotWaitedOn() {
        boardHeadingForTheSecondStop(destinationStopId = 3)
        for (age in 72L downTo 0L step 12) {
            feedFixPast(destinationStop = 2, meters = 0.0, ageSeconds = age)
        }
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertEquals("nothing to ride past", "arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun withNoFixesToTellByTheTripEndsAMinuteAfterArriving() {
        boardHeadingForTheSecondStop()
        // Last heard from at the stop two minutes ago.
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 120)
        assertFalse(ride(service).canTellAlighting)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun aQuestionLeftUnansweredLetsTheNextBusBeAnnounced() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        assertTrue(raiseAQuestionAbout("BUS-A", trip) != 0L)
        assertTrue("BUS-A was announced", ReflectionHelpers.getField<Boolean>(service, "boardingAlertSent"))
        val notifications = service.getSystemService(NotificationManager::class.java)
        notifications.cancel(6022)

        // Five minutes on, no answer, and the rider never seen to leave: the
        // question lapses. The next bus is at the stop.
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"), "pendingCheckSinceMs",
            System.currentTimeMillis() - 301_000L,
        )
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("BUS-B", stopsOf(trip).first(), pathId = 0, gpsTimeSeconds = nowSeconds() - 10)
            } else {
                null
            }
        }
        ShadowSystemClock.advanceBy(20, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()

        assertEquals(0L, ride(service).boardingCheckId)
        assertFalse(ride(service).hasBoarded)
        val ready = notifications.activeNotifications.singleOrNull { it.id == 6022 }?.notification
        assertEquals("準備上車", ready?.extras?.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun anOldStopFetchCannotOverwriteANewerAppUpdateForTheSameTrip() {
        assertNewerAppStopFeedWins(stopFeed(eta = 600, plate = "OLD-001"))
    }

    @Test
    fun anOldStopFetchFailureCannotBackOffANewerAppUpdateForTheSameTrip() {
        assertNewerAppStopFeedWins(null)
    }

    @Test
    fun aFamilyVariantCarriesAConfirmedRideWithoutPhoneFixes() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1",
            "familyRouteIds" to listOf("TXG1", "TXG2"),
            "boardingStopId" to 1,
            "destinationStopId" to 3,
        )
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds()
        backend = { path ->
            when (path) {
                "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                "/api/v1/routes/TXG2/realtime/buses" ->
                    busFeed("VARIANT-001", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
                "/api/v1/routes/TXG2/stops" -> variantTopology(trip, 0, 1, 2)
                else -> null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertFalse(ride(service).hasUsableLocation)
        assertEquals("VARIANT-001", ride(service).trackedVehicleId)
        assertEquals(2, ride(service).remainingStops)

        busStop = stopsOf(trip)[1]
        gpsTime += 30
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()

        assertEquals(1, ride(service).progressStopIndex)
        assertEquals(1, ride(service).remainingStops)
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("準備下車", alert.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun aVariantsBusIsNotFollowedToAStopItsRouteNeverCallsAt() {
        rideAVariantToItsTerminalPlatform(variantServesTheDestination = false)
    }

    @Test
    fun aVariantsBusThatCallsAtTheDestinationArrivesAtIt() {
        rideAVariantToItsTerminalPlatform(variantServesTheDestination = true)
    }

    /**
     * The variant shares the first two stops and then runs to a platform
     * seventy metres from this route's last stop — its own, or, when
     * [variantServesTheDestination], one the feeds treat as the same stop.
     */
    private fun rideAVariantToItsTerminalPlatform(variantServesTheDestination: Boolean) {
        run {
            val trip = threeStopSession() + mapOf(
                "routeId" to "TXG1",
                "familyRouteIds" to listOf("TXG1", "TXG2"),
                "boardingStopId" to 1,
                "destinationStopId" to 3,
            )
            var position = stopsOf(trip).first()
            // Every report is made before now, by the clock the phone runs on.
            var gpsTime = nowSeconds() - 85
            backend = { path ->
                when (path) {
                    "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                    "/api/v1/routes/TXG2/realtime/buses" ->
                        busFeed("VARIANT-001", position, pathId = 0, gpsTimeSeconds = gpsTime)
                    "/api/v1/routes/TXG2/stops" ->
                        if (variantServesTheDestination) variantTopology(trip, 0, 1, 2) else variantTopology(trip, 0, 1)
                    else -> null
                }
            }
            service.onStartCommand(startIntent(trip), 0, 1)
            fetchLiveData()
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            refreshAndDeliverAlerts()
            assertEquals("VARIANT-001", ride(service).trackedVehicleId)

            position = stopsOf(trip)[1]
            gpsTime += 40
            ShadowSystemClock.advanceBy(40, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()
            assertEquals("on the stretch the two routes share it is the ride's progress", 1, ride(service).remainingStops)

            // On to its terminal platform, beside this route's last stop.
            val last = stopsOf(trip)[2]
            position = last + mapOf("lon" to (last["lon"] as Double) + 0.0007)
            gpsTime += 40
            ShadowSystemClock.advanceBy(40, TimeUnit.SECONDS)
            refreshAndDeliverAlerts()

            val arrivedAt = ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs")
            if (variantServesTheDestination) {
                assertEquals(0, ride(service).remainingStops)
                assertTrue("a bus that calls at the destination arrives at it", arrivedAt > 0L)
            } else {
                assertEquals("VARIANT-001", ride(service).trackedVehicleId)
                assertFalse(ride(service).hasRouteValidProgress)
                assertTrue("that platform is not the rider's stop", ride(service).remainingStops != 0)
                assertEquals("so nothing has arrived anywhere", 0L, arrivedAt)
            }
        }
    }

    @Test
    fun aVariantWhoseStopsCannotBeFetchedLendsNoVehicles() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG1", "TXG2"), "boardingStopId" to 1,
        )
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            requests += path
            when (path) {
                "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                "/api/v1/routes/TXG2/realtime/buses" -> busFeed("VARIANT-001", stopsOf(trip).first(), pathId = 0)
                else -> null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        assertNull("where its route runs is not known", ride(service).nextBusVehicleId)

        // And the endpoint is left alone for a while, like any that failed.
        val before = requests.count { it.contains("/TXG2/") }
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()
        assertEquals(before, requests.count { it.contains("/TXG2/") })
    }

    @Test
    fun aFamilyEndpointThatHangsDoesNotHoldBackTheRide() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1",
            "familyRouteIds" to listOf("TXG1", "TXG2"),
            "boardingStopId" to 1,
            "destinationStopId" to 3,
        )
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds() - 85
        val variantRequested = CountDownLatch(1)
        val releaseVariant = CountDownLatch(1)
        var primaryAnswers: CountDownLatch? = null
        backend = { path ->
            when (path) {
                "/api/v1/routes/TXG1/realtime/buses" -> {
                    primaryAnswers?.await(10, TimeUnit.SECONDS)
                    busFeed("MAIN-001", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
                }
                "/api/v1/routes/TXG2/realtime/buses" -> {
                    variantRequested.countDown()
                    releaseVariant.await(20, TimeUnit.SECONDS)
                    null
                }
                else -> null
            }
        }
        try {
            service.onStartCommand(startIntent(trip), 0, 1)
            assertTrue(variantRequested.await(10, TimeUnit.SECONDS))
            // The variant's request is out, and stays out, from here on.
            awaitOnMainThread("the primary route's bus being seen") { ride(service).nextBusVehicleId == "MAIN-001" }
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            assertEquals("MAIN-001", ride(service).trackedVehicleId)

            // The bus runs on to the rider's stop. Its endpoint answers at
            // once; nothing may wait for the variant's.
            busStop = stopsOf(trip)[2]
            gpsTime += 80
            ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
            // Exactly this refresh: the poll now overdue would publish too.
            val mainHandler = ReflectionHelpers.getField<android.os.Handler>(service, "mainHandler")
            mainHandler.removeCallbacksAndMessages(null)
            // Its answer comes after the refresh that asked has published
            // what was known before, so only the answer's own publishing can
            // bring the arrival out.
            primaryAnswers = CountDownLatch(1)
            refreshWithoutWaiting()
            shadowOf(Looper.getMainLooper()).idle()
            assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))
            primaryAnswers!!.countDown()
            awaitOnMainThread("arrival, from the endpoint that answered") {
                ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs") > 0L
            }
            assertEquals(0, ride(service).remainingStops)

            // Nor does the rider's own position wait for it.
            val (lat, lon) = THREE_STOPS[2]
            val fix = Location("fused").apply {
                latitude = lat
                longitude = lon
                accuracy = 10f
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                time = System.currentTimeMillis()
            }
            ReflectionHelpers.setField(service, "latestLocation", fix)
            ReflectionHelpers.callInstanceMethod<Any?>(
                service, "onUserLocation", ReflectionHelpers.ClassParameter.from(Location::class.java, fix),
            )
            assertFalse(ride(service).hasUsableLocation)
            refreshWithoutWaiting()
            assertTrue("the rider's own fix is published at once", ride(service).hasUsableLocation)
            assertTrue("the variant is still out", service.feedFetchesInFlight.get() > 0)
        } finally {
            releaseVariant.countDown()
        }
        awaitQueuedRefreshes()
    }

    @Test
    fun aFeedWithARequestOutIsNotAskedForAgain() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val requests = java.util.concurrent.atomic.AtomicInteger()
        val release = CountDownLatch(1)
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                requests.incrementAndGet()
                release.await(20, TimeUnit.SECONDS)
                "[]"
            } else {
                null
            }
        }
        try {
            service.onStartCommand(startIntent(trip), 0, 1)
            awaitOnMainThread("the initial bus request") { requests.get() > 0 }
            repeat(3) {
                ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
                refreshWithoutWaiting()
            }
            assertEquals(1, requests.get())
        } finally {
            release.countDown()
        }
        awaitQueuedRefreshes()
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()
        assertEquals("once it has been answered the feed is due again as usual", 2, requests.get())
    }

    @Test
    fun aFeedWhoseRequestBlowsUpIsLeftAloneLikeOneThatFailed() {
        val trip = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val requests = java.util.concurrent.atomic.AtomicInteger()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                requests.incrementAndGet()
                error("not something the fetch expects")
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        awaitQueuedRefreshes()
        repeat(3) {
            ShadowSystemClock.advanceBy(5, TimeUnit.SECONDS)
            fetchLiveData()
        }
        assertEquals("it is not asked again on every refresh", 1, requests.get())

        ShadowSystemClock.advanceBy(60, TimeUnit.SECONDS)
        fetchLiveData()
        assertEquals("nor is it left marked as still being fetched", 2, requests.get())
    }

    @Test
    fun aRequestOfTheLastTripThatBlowsUpDoesNotFreeThisTripsFeed() {
        val first = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val requests = java.util.concurrent.atomic.AtomicInteger()
        val releaseFirst = CountDownLatch(1)
        val releaseSecond = CountDownLatch(1)
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                if (requests.incrementAndGet() == 1) {
                    releaseFirst.await(20, TimeUnit.SECONDS)
                    error("not something the fetch expects")
                }
                releaseSecond.await(20, TimeUnit.SECONDS)
                "[]"
            } else {
                null
            }
        }
        try {
            service.onStartCommand(startIntent(first), 0, 1)
            refreshWithoutWaiting()
            awaitOnMainThread("the first trip's request") { requests.get() > 0 }
            assertEquals(1, requests.get())

            // Another trip on the same route: its own request goes out.
            service.onStartCommand(startIntent(first + mapOf("boardingStopId" to 2)), 0, 2)
            refreshWithoutWaiting()
            awaitOnMainThread("the new trip's request") { requests.get() == 2 }

            // The first trip's request now fails outright, with this one's still out.
            awaitOnMainThread("only the two requests being out") { service.feedFetchesInFlight.get() == 2 }
            releaseFirst.countDown()
            awaitOnMainThread("the first trip's request ending") { service.feedFetchesInFlight.get() == 1 }
            ShadowSystemClock.advanceBy(90, TimeUnit.SECONDS)
            refreshWithoutWaiting()
            awaitOnMainThread("no request but the one already out") { service.feedFetchesInFlight.get() == 1 }
            assertEquals("this trip's feed is still being fetched, and is not asked for again", 2, requests.get())
        } finally {
            releaseFirst.countDown()
            releaseSecond.countDown()
        }
        awaitQueuedRefreshes()
    }

    @Test
    fun familyVehicleFetchesAreThrottledAndFailedRoutesBackOffIndependently() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                requests += path
                if (path.contains("/TXG2/")) null else "[]"
            } else {
                null
            }
        }
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1",
            "familyRouteIds" to listOf("TXG1", "TXG2", "TXG3", "TXG2"),
            "boardingStopId" to 1,
        )
        fun assertFetchCounts(primary: Int, failed: Int, healthy: Int) {
            assertEquals(primary, requests.count { it.contains("/TXG1/") })
            assertEquals(failed, requests.count { it.contains("/TXG2/") })
            assertEquals(healthy, requests.count { it.contains("/TXG3/") })
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        assertFetchCounts(primary = 1, failed = 1, healthy = 1)
        fetchLiveData()
        assertFetchCounts(primary = 1, failed = 1, healthy = 1)

        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()
        assertFetchCounts(primary = 2, failed = 1, healthy = 2)

        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        fetchLiveData()
        assertFetchCounts(primary = 3, failed = 2, healthy = 3)
    }

    @Test
    fun aLateFamilyVariantIsFetchedWithoutRefetchingTheFreshPrimary() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 3,
        )
        // The variant's bus is at the stop before the rider confirms; the app
        // only hears of it once the variant is known.
        val reportedAt = nowSeconds()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                requests += path
                if (path.contains("/TXG1/")) {
                    "[]"
                } else {
                    busFeed("VARIANT-001", stopsOf(trip).first(), gpsTimeSeconds = reportedAt)
                }
            } else if (path.endsWith("/TXG2/stops")) {
                variantTopology(trip, 0, 1, 2)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        awaitQueuedRefreshes()
        val originalDetector = ReflectionHelpers.getField<Any>(service, "detector")
        service.onStartCommand(
            startIntent(trip + mapOf("familyRouteIds" to listOf("TXG1", "TXG2"))), 0, 3,
        )
        fetchLiveData()

        assertTrue(originalDetector === ReflectionHelpers.getField<Any>(service, "detector"))
        assertTrue(ride(service).hasBoarded)
        assertEquals("VARIANT-001", ride(service).trackedVehicleId)
        assertEquals(1, requests.count { it.contains("/TXG1/") })
        assertEquals(1, requests.count { it.contains("/TXG2/") })
    }

    @Test
    fun aQueuedRefreshCannotRestartARemovedFamilyFeedAfterBoarding() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG2"),
            "boardingStopId" to 1, "destinationStopId" to 3,
        )
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                requests += path
                "[]"
            } else null
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        awaitQueuedRefreshes()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        awaitQueuedRefreshes()
        assertTrue(ride(service).hasBoarded)
        assertTrue(requests.any { it.contains("/TXG2/") })
        requests.clear()
        backend = { path ->
            requests += path
            when (path) {
                "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                "/api/v1/routes/TXG2/realtime/buses" -> busFeed("REMOVED", stopsOf(trip).first())
                "/api/v1/routes/TXG2/stops" -> variantTopology(trip, 0, 1, 2)
                else -> null
            }
        }

        // A refresh read the old family on the IO thread. Removing a variant
        // keeps the confirmed detector but must invalidate that request plan.
        val oldTrip = ReflectionHelpers.callInstanceMethod<Any>(service, "currentTrip")
        beforeTheNextRefresh {
            service.onStartCommand(startIntent(trip + mapOf("familyRouteIds" to emptyList<String>())), 0, 3)
            ReflectionHelpers.callInstanceMethod<Any?>(
                service,
                "requestLiveData",
                ReflectionHelpers.ClassParameter.from(oldTrip.javaClass, oldTrip),
            )
        }
        awaitQueuedRefreshes()
        val state = ReflectionHelpers.getField<Map<String, Any>>(service, "busFeedRefreshByRoute")
        assertNull("the ride must not lock onto a removed variant", ride(service).trackedVehicleId)
        assertFalse("a stale refresh must not request the removed variant", requests.any { it.contains("/TXG2/") })
        assertFalse("a stale refresh must not recreate the removed feed", "TXG2" in state)
        assertTrue(ride(service).hasBoarded)

        // Putting the variant back is a new request, not a stale cache hit.
        service.onStartCommand(startIntent(trip), 0, 4)
        awaitQueuedRefreshes()
        assertEquals("REMOVED", ride(service).trackedVehicleId)
    }

    @Test
    fun aRemovedFamilyVariantsInFlightResponseCannotReachTheConfirmedRide() {
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "familyRouteIds" to listOf("TXG2"),
            "boardingStopId" to 1, "destinationStopId" to 3,
        )
        val variantFetchStarted = CountDownLatch(1)
        val releaseVariantFetch = CountDownLatch(1)
        backend = { path ->
            when (path) {
                "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                "/api/v1/routes/TXG2/realtime/buses" -> {
                    variantFetchStarted.countDown()
                    check(releaseVariantFetch.await(10, TimeUnit.SECONDS)) { "variant request was never released" }
                    busFeed("REMOVED", stopsOf(trip)[2])
                }
                "/api/v1/routes/TXG2/stops" -> variantTopology(trip, 0, 1, 2)
                else -> null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        try {
            assertTrue(variantFetchStarted.await(10, TimeUnit.SECONDS))
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            val originalDetector = ReflectionHelpers.getField<Any>(service, "detector")
            service.onStartCommand(startIntent(trip + mapOf("familyRouteIds" to emptyList<String>())), 0, 3)
            assertTrue(originalDetector === ReflectionHelpers.getField<Any>(service, "detector"))
        } finally {
            releaseVariantFetch.countDown()
        }
        awaitQueuedRefreshes()
        // A second confirmation would pick any leaked position at the stop.
        service.onStartCommand(command("MARK_BOARDED"), 0, 4)
        awaitQueuedRefreshes()
        assertNull(ride(service).trackedVehicleId)
        val refreshState = ReflectionHelpers.getField<Map<String, Any>>(service, "busFeedRefreshByRoute")
        assertFalse("an obsolete family response must not repopulate its cache", "TXG2" in refreshState)
    }

    @Test
    fun aTrackedBusRaisesAnOvershootAlertWithoutPhoneFixes() {
        assertBusOnlyOvershoot(stalePhoneFix = false)
    }

    @Test
    fun aStaleFarAwayPhoneFixDoesNotHideATrackedBusOvershoot() {
        assertBusOnlyOvershoot(stalePhoneFix = true)
    }

    @Test
    fun manualBoardingWaitsForTheActualBusInsteadOfAnEarlierBusPastTheDestination() {
        val stops = (0..5).map { index ->
            mapOf(
                "stopId" to index + 1, "stopName" to "stop-$index", "sequence" to index + 1,
                "lat" to 24.1 + index * 0.0045, "lon" to 120.6,
            )
        }
        val trip = sessionPayload() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 4, "stops" to stops,
        )
        var actualStop: Map<String, Any?>? = null
        var gpsTime = nowSeconds()
        var actualGpsTime = gpsTime
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                val reports = org.json.JSONArray(busFeed("EARLIER", stops[5], pathId = 0, gpsTimeSeconds = gpsTime))
                actualStop?.let { stop ->
                    reports.put(
                        org.json.JSONArray(busFeed("ACTUAL", stop, pathId = 0, gpsTimeSeconds = actualGpsTime))
                            .getJSONObject(0),
                    )
                }
                reports.toString()
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()

        assertTrue(ride(service).hasBoarded)
        assertNull(ride(service).trackedVehicleId)
        assertNull(ride(service).passedDestinationByStops)
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))

        // The feed catches up half a minute later, with the fix the rider's
        // bus made at the stop just before they confirmed.
        actualStop = stops.first()
        gpsTime += 30
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("ACTUAL", ride(service).trackedVehicleId)
        assertEquals(0, ride(service).progressStopIndex)

        actualStop = stops[1]
        gpsTime += 30
        actualGpsTime = gpsTime
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertEquals("ACTUAL", ride(service).trackedVehicleId)
        assertEquals(2, ride(service).remainingStops)
        assertNull(ride(service).passedDestinationByStops)
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("1 快到了", alert.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun wrongDirectionAndOffRouteVariantsCannotBeConfirmedAsTheRidersBus() {
        for ((pathId, longitudeOffset) in listOf(1 to 0.0, 0 to 0.004)) {
            val trip = threeStopSession() + mapOf(
                "routeId" to "TXG1", "familyRouteIds" to listOf("TXG2"),
                "boardingStopId" to 1, "destinationStopId" to 3,
            )
            val busStop = stopsOf(trip).first() + mapOf("lon" to 120.6 + longitudeOffset)
            backend = { path ->
                when (path) {
                    "/api/v1/routes/TXG1/realtime/buses" -> "[]"
                    "/api/v1/routes/TXG2/realtime/buses" -> busFeed("INVALID", busStop, pathId = pathId)
                    else -> null
                }
            }
            service.onStartCommand(startIntent(trip), 0, 1)
            fetchLiveData()
            service.onStartCommand(command("MARK_BOARDED"), 0, 2)
            awaitQueuedRefreshes()
            assertTrue(ride(service).hasBoarded)
            assertNull(ride(service).trackedVehicleId)
            assertEquals(-1, ride(service).progressStopIndex)
            service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 3)
        }
    }

    @Test
    fun anOvershootKeepsTheTripUpAndAsksForHelpUntilTheRiderSaysTheyKnow() {
        val seen = mutableListOf<TripPresence>()
        RouteTripMonitorService.tripPresenceListener = { seen += it }
        jumpPastDestination()
        val pastIt = TripPresence(TripPresencePhase.BOARDED, remainingStops = 0, routeName = "1", provider = "txg")
        assertEquals("past it, not yet sure enough to say", pastIt, RouteTripMonitorService.tripPresence)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 45_000L)
        refreshAndDeliverAlerts()

        val overshot = TripPresence(TripPresencePhase.OVERSHOT, routeName = "1", provider = "txg", passedStops = 1)
        assertEquals(overshot, RouteTripMonitorService.tripPresence)
        assertToldOfOvershoot()
        assertEquals("你已超過 二站 1 站", overshootAlert()!!.extras.getString(Notification.EXTRA_TEXT))
        refreshAndDeliverAlerts()
        assertEquals(overshot, RouteTripMonitorService.tripPresence)
        assertEquals(
            "the trip's own notification says it too",
            "已超過 二站 1 站",
            trackingNotification().extras.getString(Notification.EXTRA_TEXT),
        )

        service.onStartCommand(buttonIntent(notificationId = 6022, title = "我知道了"), 0, 3)

        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertNull("known, so put away", overshootAlert())
        assertNull(ReflectionHelpers.getField<Any?>(service, "session"))
        assertEquals(listOf(pastIt, overshot, TripPresence.IDLE), seen.takeLast(3))
    }

    @Test
    fun anOvershootWhosePositionIsLostTellsNoCountOfStopsPassed() {
        assertBusOnlyOvershoot(stalePhoneFix = false)
        assertEquals(
            TripPresence(TripPresencePhase.OVERSHOT, routeName = "1", provider = "txg", passedStops = 1),
            RouteTripMonitorService.tripPresence,
        )

        // The bus is next heard of a kilometre off the route, and the phone
        // has no fix: nothing says how far on the ride has got.
        val offTheRoute = stopsOf(threeStopSession())[2] + mapOf("lon" to 120.61)
        val heardAt = nowSeconds() + 60
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("TRACKED-001", offTheRoute, pathId = 0, gpsTimeSeconds = heardAt)
            } else {
                null
            }
        }
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertNull("${ride(service)}", ride(service).passedDestinationByStops)

        assertToldOfOvershoot()
        // The count last measured is not passed off as how many there are now.
        assertEquals(
            TripPresence(TripPresencePhase.OVERSHOT, routeName = "1", provider = "txg"),
            RouteTripMonitorService.tripPresence,
        )
        assertEquals("已經過 二站", trackingNotification().extras.getString(Notification.EXTRA_TEXT))
    }

    @Test
    fun anOvershootWarningSurvivesAStickyRestart() {
        rideOnPastTheSecondStop()
        val acknowledge = buttonIntent(notificationId = 6022, title = "我知道了")

        controller.destroy()
        assertTrue(ioExecutor().awaitTermination(5, TimeUnit.SECONDS))
        setUp()

        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(null, 0, 1))
        assertTrue(shadow.isStoppedBySelf)
        assertTrue(shadow.isForegroundStopped)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertNotNull(overshootAlert())

        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(appInForeground(true), 0, 2))
        assertNotNull(overshootAlert())

        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(acknowledge, 0, 3))
        assertNull(overshootAlert())
    }

    @Test
    fun theOvershootAlertComesAgainEveryMinuteFiveTimesInAll() {
        rideOnPastTheSecondStop()
        assertEquals(1, overshootAlertsPosted())

        refreshAndDeliverAlerts()
        assertEquals("not again within the minute", 1, overshootAlertsPosted())
        repeat(4) {
            ReflectionHelpers.setField(service, "lastOvershootAlertAtMs", System.currentTimeMillis() - 60_000L)
            refreshAndDeliverAlerts()
        }
        assertEquals(5, overshootAlertsPosted())
        assertEquals(
            "each one is to be heard",
            0,
            overshootAlert()!!.flags and Notification.FLAG_ONLY_ALERT_ONCE,
        )

        ReflectionHelpers.setField(service, "lastOvershootAlertAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertEquals("five in all", 5, overshootAlertsPosted())
        assertToldOfOvershoot()
    }

    @Test
    fun theOvershootIsNotAlertedAgainAfterABriefForegroundVisit() {
        rideOnPastTheSecondStop()

        service.onStartCommand(appInForeground(true), 0, 4)
        service.onStartCommand(appInForeground(false), 0, 5)
        ReflectionHelpers.setField(service, "lastOvershootAlertAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertEquals(1, overshootAlertsPosted())
        assertToldOfOvershoot()
    }

    @Test
    fun theOvershootIsNotAlertedAgainWhenConfirmedInTheForeground() {
        rideOnPastTheSecondStop(confirmInForeground = true)

        service.onStartCommand(appInForeground(false), 0, 4)
        ReflectionHelpers.setField(service, "lastOvershootAlertAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertEquals(1, overshootAlertsPosted())
        assertToldOfOvershoot()
    }

    @Test
    fun dismissingTheOvershootAlertIsSayingTheRiderKnows() {
        rideOnPastTheSecondStop()

        service.onStartCommand(shadowOf(overshootAlert()!!.deleteIntent).savedIntent, 0, 4)

        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertNull(ReflectionHelpers.getField<Any?>(service, "session"))
    }

    @Test
    fun gettingOffPastTheDestinationEndsTheOvershoot() {
        rideOnPastTheSecondStop()

        feedFixPast(destinationStop = 1, meters = 280.0, ageSeconds = 40, lateralMeters = 400.0)
        feedFixPast(destinationStop = 1, meters = 280.0, ageSeconds = 20, lateralMeters = 400.0)
        assertEquals(AlightingEvidence.LEFT_THE_ROUTE, ride(service).alightingEvidence)
        refreshAndDeliverAlerts()

        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertNotNull("what it says is so: it is left up", overshootAlert())
    }

    @Test
    fun comingBackToTheDestinationEndsTheTripAsArrived() {
        rideOnPastTheSecondStop()

        feedFixPast(destinationStop = 1, meters = 150.0, ageSeconds = 40)
        feedFixPast(destinationStop = 1, meters = 50.0, ageSeconds = 20)
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 0)
        assertNull(ride(service).alightingEvidence)
        refreshAndDeliverAlerts()

        assertEquals("arrived", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertNotNull("one fix thrown wide can say as much: it is left up", overshootAlert())
    }

    @Test
    fun anOvershootIsFollowedForTenMinutesAtMost() {
        rideOnPastTheSecondStop()

        ReflectionHelpers.setField(service, "overshootConfirmedAtMs", System.currentTimeMillis() - 590_000L)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()

        ReflectionHelpers.setField(service, "overshootConfirmedAtMs", System.currentTimeMillis() - 600_000L)
        refreshAndDeliverAlerts()
        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
        assertEquals(TripPresence.IDLE, RouteTripMonitorService.tripPresence)
        assertNotNull("left up, as it may not have been seen", overshootAlert())

        // Answered once the trip is over, it is put away all the same.
        service.onStartCommand(buttonIntent(notificationId = 6022, title = "我知道了"), 0, 4)
        assertNull(overshootAlert())
    }

    @Test
    fun aDelayedAcknowledgementCannotDismissTheNextTripsOvershoot() {
        rideOnPastTheSecondStop()
        val old = buttonIntent(notificationId = 6022, title = "我知道了")
        service.onStartCommand(command("STOP_TRIP_MONITOR"), 0, 4)
        rideOnPastTheSecondStop()
        val current = buttonIntent(notificationId = 6022, title = "我知道了")
        assertNotEquals(old.data, current.data)

        service.onStartCommand(old, 0, 5)

        assertToldOfOvershoot()
        service.onStartCommand(current, 0, 6)
        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun aDelayedAcknowledgementCannotPauseANewOvershootOnTheSameRide() {
        rideOnPastTheSecondStop()
        val old = buttonIntent(notificationId = 6022, title = "我知道了")
        val trip = threeStopSession() + mapOf("boardingStopId" to 1)
        val originalId = ReflectionHelpers.getField<Long>(service, "tripId")
        service.onStartCommand(startIntent(trip + ("destinationStopId" to 3)), 0, 4)
        assertNull(overshootAlert())
        service.onStartCommand(startIntent(trip + ("destinationStopId" to 2)), 0, 5)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
        assertEquals(originalId, ReflectionHelpers.getField<Long>(service, "tripId"))

        service.onStartCommand(old, 0, 6)

        assertToldOfOvershoot()
        service.onStartCommand(buttonIntent(notificationId = 6022, title = "我知道了"), 0, 7)
        assertEquals("overshot", AppRuntimeStateStore.loadPausedTripMonitor(service)?.reason)
    }

    @Test
    fun anOvershootAlertLeftUpIsPutAwayWhenAnsweredDuringTheNextTrip() {
        rideOnPastTheSecondStop()
        ReflectionHelpers.setField(service, "overshootConfirmedAtMs", System.currentTimeMillis() - 600_000L)
        refreshAndDeliverAlerts()
        assertNull(ReflectionHelpers.getField<Any?>(service, "session"))
        val iKnow = buttonIntent(notificationId = 6022, title = "我知道了")

        // Walked back, the rider sets off again from the stop they missed.
        val nextTrip = threeStopSession() + mapOf("boardingStopId" to 2, "destinationStopId" to 3)
        service.onStartCommand(startIntent(nextTrip), 0, 5)
        awaitQueuedRefreshes()
        val nextTripId = ReflectionHelpers.getField<Long>(service, "tripId")
        assertNotNull("left up into the next trip, as before", overshootAlert())

        service.onStartCommand(iKnow, 0, 6)

        assertNull("the button does what it says", overshootAlert())
        assertNotNull("the next trip goes on", ReflectionHelpers.getField<Any?>(service, "session"))
        assertEquals(nextTripId, ReflectionHelpers.getField<Long>(service, "tripId"))
        assertEquals(TripPresencePhase.WAITING, RouteTripMonitorService.tripPresence.phase)
    }

    @Test
    fun choosingAStopFurtherOnRidesOnToIt() {
        jumpPastDestination()
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 45_000L)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
        val iKnow = buttonIntent(notificationId = 6022, title = "我知道了")

        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 3)
        service.onStartCommand(startIntent(trip), 0, 3)
        assertNull("withdrawn: the ride goes on to the new stop", overshootAlert())
        refreshAndDeliverAlerts()

        assertTrue(ride(service).hasBoarded)
        assertEquals(TripPresencePhase.BOARDED, RouteTripMonitorService.tripPresence.phase)
        assertNull(overshootAlert())
        // The alert answered late speaks of an overshoot that is no more.
        service.onStartCommand(iKnow, 0, 4)
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertNotNull(ReflectionHelpers.getField<Any?>(service, "session"))
    }

    @Test
    fun notOnTheBusAfterAllWithdrawsTheOvershoot() {
        rideOnPastTheSecondStop()

        service.onStartCommand(buttonIntent(notificationId = 6021, title = "還沒上車"), 0, 4)
        assertNull(overshootAlert())
        refreshAndDeliverAlerts()

        assertEquals(TripPresencePhase.WAITING, RouteTripMonitorService.tripPresence.phase)
        assertNull(overshootAlert())
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "overshootConfirmedAtMs"))
    }

    /**
     * On board for the second stop and carried 280 m past it at a bus's pace
     * — short of the next stop — and told of it.
     * The last fix is a minute old, which leaves room for later ones.
     */
    private fun rideOnPastTheSecondStop(confirmInForeground: Boolean = false) {
        boardHeadingForTheSecondStop()
        service.onStartCommand(appInForeground(confirmInForeground), 0, 3)
        feedFixPast(destinationStop = 1, meters = 0.0, ageSeconds = 100)
        feedFixPast(destinationStop = 1, meters = 80.0, ageSeconds = 88)
        feedFixPast(destinationStop = 1, meters = 200.0, ageSeconds = 76)
        feedFixPast(destinationStop = 1, meters = 280.0, ageSeconds = 64)
        assertTrue(ride(service).carriedPastDestination)
        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
        assertEquals("你已經過 二站", overshootAlert()!!.extras.getString(Notification.EXTRA_TEXT))
        assertEquals(
            TripPresence(TripPresencePhase.OVERSHOT, routeName = "1", provider = "txg"),
            RouteTripMonitorService.tripPresence,
        )
    }

    /** The rider has been told they rode past their stop, and the trip is kept up to remind them. */
    private fun assertToldOfOvershoot() {
        assertNull("kept up, not ended", AppRuntimeStateStore.loadPausedTripMonitor(service))
        assertNotNull(ReflectionHelpers.getField<Any?>(service, "session"))
        assertEquals(TripPresencePhase.OVERSHOT, RouteTripMonitorService.tripPresence.phase)
        assertNotNull("told", overshootAlert())
    }

    /** The overshoot alert, while it is up. */
    private fun overshootAlert(): Notification? = service.getSystemService(NotificationManager::class.java)
        .activeNotifications.firstOrNull { it.id == 6022 }?.notification
        ?.takeIf { it.extras.getString(Notification.EXTRA_TITLE) == "可能坐過站了" }

    private fun overshootAlertsPosted(): Int = ReflectionHelpers.getField(service, "overshootAlertsPosted")

    private fun trackingNotification(): Notification = service.getSystemService(NotificationManager::class.java)
        .activeNotifications.single { it.id == 6021 }.notification

    private fun appInForeground(inForeground: Boolean) =
        command("SET_TRIP_MONITOR_APP_FOREGROUND").putExtra("app_in_foreground", inForeground)

    private fun assertBusOnlyOvershoot(stalePhoneFix: Boolean) {
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val trip = threeStopSession() + mapOf(
            "routeId" to "TXG1", "boardingStopId" to 1, "destinationStopId" to 2,
        )
        var busStop = stopsOf(trip).first()
        var gpsTime = nowSeconds()
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("TRACKED-001", busStop, pathId = 0, gpsTimeSeconds = gpsTime)
            } else {
                null
            }
        }
        service.onStartCommand(startIntent(trip), 0, 1)
        fetchLiveData()
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertEquals("TRACKED-001", ride(service).trackedVehicleId)
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))
        if (stalePhoneFix) {
            feedFix(stopIndex = 0, ageMinutes = 5, longitudeOffset = 0.01)
        }

        busStop = stopsOf(trip)[2]
        gpsTime += 30
        ShadowSystemClock.advanceBy(30, TimeUnit.SECONDS)
        refreshAndDeliverAlerts()
        assertFalse(ride(service).hasUsableLocation)
        assertEquals(1, ride(service).passedDestinationByStops)
        assertTrue(ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs") > 0L)

        ReflectionHelpers.setField(service, "arrivalDetectedAtMs", System.currentTimeMillis() - 60_000L)
        refreshAndDeliverAlerts()
        assertToldOfOvershoot()
        val alert = service.getSystemService(NotificationManager::class.java)
            .activeNotifications.single { it.id == 6022 }.notification
        assertEquals("可能坐過站了", alert.extras.getString(Notification.EXTRA_TITLE))
    }

    private fun assertNewerAppStopFeedWins(oldResponse: String?) {
        val initial = threeStopSession() + mapOf("routeId" to "TXG1", "boardingStopId" to 1)
        val oldFetchStarted = CountDownLatch(1)
        val releaseOldFetch = CountDownLatch(1)
        backend = { path ->
            if (path.endsWith("/realtime/buses")) {
                busFeed("CURRENT-001", stopsOf(initial).first())
            } else {
                oldFetchStarted.countDown()
                check(releaseOldFetch.await(10, TimeUnit.SECONDS)) { "old stop request was never released" }
                oldResponse
            }
        }
        service.onStartCommand(startIntent(initial), 0, 1)
        try {
            assertTrue("the old stop request never started", oldFetchStarted.await(10, TimeUnit.SECONDS))
            val originalDetector = ReflectionHelpers.getField<Any>(service, "detector")
            val currentStops = stopsOf(initial).map { stop ->
                stop + mapOf("liveData" to mapOf("eta" to 0, "observedAtMs" to observedJustNow()))
            }
            service.onStartCommand(startIntent(initial + mapOf("stops" to currentStops)), 0, 2)
            assertTrue(
                "an ordinary update must keep the detector",
                originalDetector === ReflectionHelpers.getField<Any>(service, "detector"),
            )
        } finally {
            releaseOldFetch.countDown()
        }
        awaitQueuedRefreshes()
        refreshRide()

        val stops = ReflectionHelpers.getField<Map<Int, LiveStopState>>(service, "cachedLiveStops")
        assertEquals("the app's arrival is newer than the pending response", 0, stops.getValue(1).seconds)
        assertEquals(
            "an obsolete failure must not back off the current stop feed",
            0L,
            ReflectionHelpers.getField<Long>(service, "liveStopBackoffUntilMs"),
        )
        assertEquals(
            "an old ETA must not invent a departure after the app reported an arrival",
            0L,
            ride(service).boardingCheckId,
        )
        assertEquals(
            "discarding the stop response must not discard valid vehicle positions",
            "CURRENT-001",
            ride(service).nextBusVehicleId,
        )
    }

    private fun jumpPastDestination(longitudeOffset: Double = 0.0) {
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val trip = threeStopSession() + mapOf("boardingStopId" to 1, "destinationStopId" to 2)
        service.onStartCommand(startIntent(trip), 0, 1)
        awaitQueuedRefreshes()
        feedFix(stopIndex = 0, ageMinutes = 1)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).hasBoarded)
        assertEquals(1, ride(service).remainingStops)
        assertEquals(0L, ReflectionHelpers.getField<Long>(service, "arrivalDetectedAtMs"))

        // No fix at the destination: progress goes straight from before it to
        // the following stop after a gap in location updates.
        feedFix(stopIndex = 2, ageMinutes = 0, longitudeOffset = longitudeOffset)
        refreshAndDeliverAlerts()
        assertEquals(
            "the fix must jump past the destination: ${ride(service)}; " +
                "pause=${AppRuntimeStateStore.loadPausedTripMonitor(service)}",
            1,
            ride(service).passedDestinationByStops,
        )
        assertNull(AppRuntimeStateStore.loadPausedTripMonitor(service))
    }

    private fun refreshAndDeliverAlerts() {
        // Run exactly this refresh: advancing Android uptime can otherwise make
        // an overdue poll race its main-thread alert with another IO snapshot.
        awaitQueuedRefreshes()
        ReflectionHelpers.getField<android.os.Handler>(service, "mainHandler").removeCallbacksAndMessages(null)
        fetchLiveData()
        shadowOf(Looper.getMainLooper()).idle()
    }

    /** The other direction of [session]: the same stops, called at in the opposite order. */
    private fun reversed(session: Map<String, Any?>): Map<String, Any?> = session + mapOf(
        "pathId" to 1,
        "stops" to stopsOf(session).reversed()
            .mapIndexed { index, stop -> stop + mapOf("sequence" to index + 1) },
    )

    @Suppress("UNCHECKED_CAST")
    private fun stopsOf(session: Map<String, Any?>) = session.getValue("stops") as List<Map<String, Any?>>

    private fun stopFeed(eta: Int, plate: String, stopId: Int = 1) =
        """{"paths":[{"stops":[{"stopid":"$stopId","eta":$eta,"etas":[{"plate":"$plate","eta":$eta}]}]}]}"""

    /** One vehicle at [stop]; direction is unknown unless supplied. */
    /** What tapping the button called [title] on a posted notification sends the service. */
    private fun buttonIntent(notificationId: Int, title: String): Intent {
        val posted = service.getSystemService(NotificationManager::class.java).activeNotifications
        val buttons = posted.firstOrNull { it.id == notificationId }?.notification?.actions.orEmpty()
        val button = buttons.firstOrNull { it.title.toString() == title } ?: throw AssertionError(
            "no \"$title\" on notification $notificationId; posted: " +
                posted.joinToString { n -> "${n.id}${n.notification.actions.orEmpty().map { it.title }}" },
        )
        return shadowOf(button.actionIntent).savedIntent
    }

    /**
     * The boarding stop as the backend really reports it. `buses` lists every
     * vehicle heading for the stop next, however far off; [atStop] are the
     * plates flagged as arriving, and [onTheWay] those still coming, with
     * their ETAs. [unnamedAtStop] puts a bus at the stop with no plate.
     * [atStopEta] is the estimate the arriving ones carry: run out, as a rule,
     * but the flag comes from the vehicle and can be up before the countdown ends.
     */
    private fun realStopFeed(
        atStop: List<String> = emptyList(),
        onTheWay: List<Pair<String, Int>> = emptyList(),
        unnamedAtStop: Boolean = false,
        atStopEta: Int = -1,
    ): String {
        val buses = (atStop + onTheWay.map { it.first })
            .joinToString(",") { """{"id":"$it","type":"normal","source":"tdx"}""" }
        val etas = (
            atStop.map { """{"plate":"$it","eta":$atStopEta,"is_arriving":true,"source":"tdx","estimated":false}""" } +
                listOfNotNull(
                    """{"plate":null,"eta":-1,"is_arriving":true,"source":"tdx","estimated":false}"""
                        .takeIf { unnamedAtStop },
                ) +
                onTheWay.map { (plate, eta) ->
                    """{"plate":"$plate","eta":$eta,"is_arriving":false,"source":"tdx","estimated":false}"""
                }
            ).joinToString(",")
        val eta = if (atStop.isNotEmpty() || unnamedAtStop) atStopEta else onTheWay.minOfOrNull { it.second }
        return """{"paths":[{"pathid":0,"stops":[{"stopid":"1","eta":$eta,"message":"",""" +
            """"buses":[$buses],"etas":[$etas]}]}]}"""
    }

    /** Raises the pending question as if its 40 s had passed, and answers "I have boarded". */
    private fun answerTheQuestionWithYes() {
        // The service reads the JVM wall clock, so the departure is aged
        // rather than waited for.
        ReflectionHelpers.setField(
            ReflectionHelpers.getField<Any>(service, "detector"),
            "pendingCheckSinceMs",
            System.currentTimeMillis() - 45_000L,
        )
        refreshAndDeliverAlerts()
        service.onStartCommand(buttonIntent(notificationId = 6023, title = "我已上車"), 0, 2)
    }

    private var observations = 0L

    /** When the backend made an observation the app passes on: moments ago, each later than the last. */
    private fun observedJustNow(): Long = System.currentTimeMillis() - 5_000L + observations++

    /** The route screen's update for [session], with [liveData] as its copy of the boarding stop's feed. */
    private fun appUpdate(
        session: Map<String, Any?>,
        liveData: Map<String, Any?>?,
        nextStop: Map<String, Any?>? = null,
    ): Intent {
        val stops = stopsOf(session).mapIndexed { index, stop ->
            stop + mapOf(
                // Every stop comes with live data; for most it is a placeholder.
                "liveData" to if (index == 0 && liveData != null) {
                    liveData
                } else if (index == 1 && nextStop != null) {
                    nextStop
                } else {
                    mapOf("eta" to null, "observedEta" to null, "observedAtMs" to null, "message" to null)
                },
            )
        }
        return startIntent(session + mapOf("stops" to stops))
    }

    /** The boarding stop as the route screen passes it on: [eta] as observed at [observedAtMs]. */
    private fun appStop(eta: Int?, observedAtMs: Long?, shownEta: Int? = eta): Map<String, Any?> = mapOf(
        "eta" to shownEta,
        "observedEta" to eta,
        "observedAtMs" to observedAtMs,
        "message" to "",
        "buses" to emptyList<Any>(),
        "etas" to listOfNotNull(
            eta?.let { mapOf("plate" to null, "eta" to shownEta, "observedEta" to it, "is_arriving" to (it <= 0)) },
        ),
    )

    /** Several vehicles in one response. */
    private fun busFeeds(vararg feeds: String): String =
        feeds.joinToString(prefix = "[", postfix = "]", separator = ",") { it.removeSurrounding("[", "]") }

    /** Vehicles stamp their reports with the same clock the phone runs on. */
    private fun nowSeconds() = System.currentTimeMillis() / 1000

    private fun busFeed(
        vehicleId: String,
        stop: Map<String, Any?>,
        pathId: Int? = null,
        gpsTimeSeconds: Long = nowSeconds(),
    ) = """[{"id":"$vehicleId","direction":$pathId,"lat":${stop["lat"]},"lon":${stop["lon"]},"time":$gpsTimeSeconds}]"""

    /** One refresh as the service runs it, after anything it already queued, with its requests answered. */
    private fun fetchLiveData() {
        refreshWithoutWaiting()
        awaitQueuedRefreshes()
    }

    /** Waits until every refresh queued so far, and every request it sent, has been dealt with. */
    private fun awaitQueuedRefreshes() {
        val fetches = service.feedFetchesInFlight
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (true) {
            ioExecutor().submit {}.get(10, TimeUnit.SECONDS)
            // A response publishes the ride on the IO thread before its
            // request counts as finished.
            if (fetches.get() == 0) {
                ioExecutor().submit {}.get(10, TimeUnit.SECONDS)
                if (fetches.get() == 0) {
                    return
                }
            }
            check(System.nanoTime() < deadline) { "a feed request never finished" }
            Thread.sleep(2)
        }
    }

    /** One refresh, without waiting for the requests it sends to be answered. */
    private fun refreshWithoutWaiting() {
        ioExecutor().submit {
            ReflectionHelpers.callInstanceMethod<Any?>(
                service,
                "refreshTrip",
                ReflectionHelpers.ClassParameter.from(Boolean::class.javaPrimitiveType, false),
            )
        }.get(10, TimeUnit.SECONDS)
    }

    /** Polls, delivering what refreshes leave for the main thread, until [condition] holds. */
    private fun awaitOnMainThread(what: String, condition: () -> Boolean) {
        repeat(400) {
            shadowOf(Looper.getMainLooper()).idle()
            if (condition()) {
                return
            }
            Thread.sleep(10)
        }
        throw AssertionError("never happened: $what")
    }

    /** The stops of [session] that a variant route calls at, as `/routes/{id}/stops` gives them. */
    private fun variantTopology(session: Map<String, Any?>, vararg stopIndices: Int): String =
        stopIndices.joinToString(",", prefix = """{"paths":[{"pathid":0,"stops":[""", postfix = "]}]}") { index ->
            val stop = stopsOf(session)[index]
            """{"stopid":"${stop["stopId"]}","name":"${stop["stopName"]}","lat":${stop["lat"]},"lon":${stop["lon"]}}"""
        }

    /**
     * Runs [block] with the refresh it sets off held back, so that what the
     * last refresh left for the main thread is all that can happen in it.
     */
    private fun beforeTheNextRefresh(block: () -> Unit) {
        val held = CountDownLatch(1)
        ioExecutor().execute { held.await(10, TimeUnit.SECONDS) }
        try {
            block()
        } finally {
            held.countDown()
        }
    }

    private fun ioExecutor(): ExecutorService = ReflectionHelpers.getField(service, "ioExecutor")

    /**
     * A ride confirmed with nowhere to get off is paused within moments to ask
     * for a destination, so tests about a ride that carries on give it one.
     */
    private fun tripWithDestination(): Map<String, Any?> = sessionPayload() + mapOf(
        "destinationStopId" to 1,
        "destinationStopName" to "測試站",
    )

    private fun threeStopSession(): Map<String, Any?> = stopSession(THREE_STOPS)

    private fun stopSession(stops: List<Pair<Double, Double>>): Map<String, Any?> = sessionPayload() + mapOf(
        "stops" to stops.mapIndexed { index, (lat, lon) ->
            mapOf(
                "stopId" to index + 1,
                "stopName" to "${"一二三四"[index]}站",
                "sequence" to index + 1,
                "lat" to lat,
                "lon" to lon,
            )
        },
    )

    /**
     * On board from the first stop, getting off at the second (or
     * [destinationStopId]); in [THREE_STOPS] the third is 500 m beyond it.
     */
    private fun boardHeadingForTheSecondStop(
        routeId: String? = null,
        stops: List<Pair<Double, Double>> = THREE_STOPS,
        destinationStopId: Int = 2,
    ) {
        ShadowSystemClock.advanceBy(10, TimeUnit.MINUTES)
        val trip = stopSession(stops) + mapOf("boardingStopId" to 1, "destinationStopId" to destinationStopId) +
            listOfNotNull(routeId?.let { "routeId" to it }).toMap()
        service.onStartCommand(startIntent(trip), 0, 1)
        awaitQueuedRefreshes()
        // Older than any fix the tests go on to deliver.
        feedFix(stopIndex = 0, ageMinutes = 5)
        service.onStartCommand(command("MARK_BOARDED"), 0, 2)
        refreshAndDeliverAlerts()
        assertTrue(ride(service).hasBoarded)
    }

    /**
     * Delivers a fix [meters] on along the route (north) from [destinationStop]
     * of [THREE_STOPS], with the phone's own [speed] when it measured one.
     */
    private fun feedFixPast(
        destinationStop: Int,
        meters: Double,
        ageSeconds: Long,
        speed: Float? = null,
        lateralMeters: Double = 0.0,
    ) {
        val (lat, lon) = THREE_STOPS[destinationStop]
        val fix = Location("fused").apply {
            latitude = lat + meters / 111_000.0
            longitude = lon + lateralMeters / (111_320.0 * Math.cos(Math.toRadians(lat)))
            accuracy = 10f
            speed?.let { this.speed = it }
            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos() - TimeUnit.SECONDS.toNanos(ageSeconds)
            time = System.currentTimeMillis() - TimeUnit.SECONDS.toMillis(ageSeconds)
        }
        ReflectionHelpers.setField(service, "latestLocation", fix)
        ReflectionHelpers.callInstanceMethod<Any?>(
            service,
            "onUserLocation",
            ReflectionHelpers.ClassParameter.from(Location::class.java, fix),
        )
        refreshRide()
    }

    /** Delivers a fix at a stop, as the location callback does, and re-reads the ride. */
    private fun feedFix(stopIndex: Int, ageMinutes: Long, longitudeOffset: Double = 0.0) {
        val (lat, lon) = THREE_STOPS[stopIndex]
        val fix = Location("fused").apply {
            latitude = lat
            longitude = lon + longitudeOffset
            accuracy = 10f
            elapsedRealtimeNanos =
                SystemClock.elapsedRealtimeNanos() - TimeUnit.MINUTES.toNanos(ageMinutes)
            time = System.currentTimeMillis() - TimeUnit.MINUTES.toMillis(ageMinutes)
        }
        ReflectionHelpers.setField(service, "latestLocation", fix)
        ReflectionHelpers.callInstanceMethod<Any?>(
            service,
            "onUserLocation",
            ReflectionHelpers.ClassParameter.from(Location::class.java, fix),
        )
        refreshRide()
    }

    private fun refreshRide() {
        ReflectionHelpers.callInstanceMethod<Any?>(
            service,
            "refreshRideSnapshot",
            ReflectionHelpers.ClassParameter.from(Long::class.javaPrimitiveType, System.currentTimeMillis()),
        )
    }

    /** Lets the service's own refresh loop run until it pauses the trip. */
    private fun awaitPause(): TripMonitorPauseState {
        repeat(100) {
            AppRuntimeStateStore.loadPausedTripMonitor(service)?.let { return it }
            shadowOf(Looper.getMainLooper()).idleFor(500, TimeUnit.MILLISECONDS)
            Thread.sleep(50)
        }
        throw AssertionError("the monitor never paused to ask for a destination")
    }

    private fun ride(service: RouteTripMonitorService): RideSnapshot =
        ReflectionHelpers.getField(service, "latestRide")

    private fun assertStoppedWithoutNotification() {
        assertTrue(shadow.isStoppedBySelf)
        assertTrue(shadow.isForegroundStopped)
        assertNull(shadow.lastForegroundNotification)
        assertTrue(service.getSystemService(NotificationManager::class.java).activeNotifications.isEmpty())
    }

    /**
     * A command as the app or a notification sends it. The boarding buttons
     * speak for the trip they were made for, so those name the current one —
     * as a button on the notification now showing would.
     */
    private fun command(action: String) = Intent(service, RouteTripMonitorService::class.java)
        .setAction("tw.avianjay.taiwanbus.flutter.action.$action")
        .apply {
            if (action == "MARK_BOARDED" || action == "NOT_BOARDED") {
                val tripId = ReflectionHelpers.getField<Long>(service, "tripId")
                val setup = ReflectionHelpers.getField<TrackingSession?>(service, "session")?.tripSessionId
                putExtra("trip_id", tripId)
                data = Uri.parse("yabus-trip-monitor://boarding/$tripId/0").buildUpon()
                    .appendPath(setup.orEmpty()).build()
            }
        }

    private fun startIntent(payload: Map<String, Any?> = sessionPayload()) =
        command("START_OR_UPDATE_TRIP_MONITOR")
            .putExtra("session_json", org.json.JSONObject(payload).toString())

    private fun sessionPayload(): Map<String, Any?> = mapOf(
        "provider" to "txg",
        "routeKey" to 1,
        "routeName" to "1",
        "pathId" to 0,
        "appInForeground" to true,
        "backgroundLocationAlwaysGranted" to false,
        "stops" to listOf(mapOf("stopId" to 1, "stopName" to "測試站", "lat" to 24.1, "lon" to 120.6)),
    )
}

/** Three stops about 500 m apart, running north. */
private val THREE_STOPS = listOf(24.1000 to 120.6, 24.1045 to 120.6, 24.1090 to 120.6)

/** The first two of [THREE_STOPS], then one 120 m past the second, and one more. */
private val DESTINATION_THEN_A_NEAR_STOP =
    THREE_STOPS.take(2) + listOf(24.1045 + 120 / 111_000.0 to 120.6, 24.1100 to 120.6)

@Implements(Service::class)
class RecordingTripServiceShadow : ShadowService() {
    @RealObject
    private lateinit var realService: Service

    var promotionAttempts = 0
    var promotionFailure: RuntimeException? = null
    var sessionAtPromotion: Any? = null
    var locationClientAtPromotion: Any? = null
    var startupNotification: Notification? = null

    /** stopSelf() with no start id: stops the service whatever start was sent since. */
    var unconditionalStops = 0

    @Implementation
    override fun stopSelf() {
        unconditionalStops++
        super.stopSelf()
    }

    @Implementation
    override fun startForeground(id: Int, notification: Notification) {
        promotionAttempts++
        sessionAtPromotion = ReflectionHelpers.getField(realService, "session")
        locationClientAtPromotion = ReflectionHelpers.getField(realService, "fusedLocationClient")
        startupNotification = notification
        promotionFailure?.let { throw it }
        super.startForeground(id, notification)
    }
}
