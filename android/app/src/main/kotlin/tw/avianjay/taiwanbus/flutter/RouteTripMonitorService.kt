package tw.avianjay.taiwanbus.flutter

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.drawable.Icon
import android.location.Location
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.core.location.LocationRequestCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import java.lang.ref.WeakReference
import java.net.HttpURLConnection
import java.net.URLEncoder
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject

class RouteTripMonitorService : Service() {
    /** Works out what the detector now knows and what to show for it. Never waits for the network. */
    private val ioExecutor = Executors.newSingleThreadExecutor()

    /**
     * Fetches the feeds, each request on a thread of its own. A request can
     * hang for twenty seconds before it times out, and a route's family can
     * be half a dozen endpoints: none of them may hold up the others, or the
     * ride. A feed is asked for again only once its last request has ended,
     * so there are never more threads than a trip has feeds — and, for as
     * long as its requests take to end, those of the trip before it.
     */
    private val feedExecutor = Executors.newCachedThreadPool()

    /** Feed requests asked for and not yet finished. */
    internal val feedFetchesInFlight = AtomicInteger()
    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var fusedLocationClient: FusedLocationProviderClient

    /** Takes the fused client's place on a device without Google Play services. */
    private val platformLocationUpdates by lazy { PlatformLocationUpdates(this, ::takeUpLocation) }
    private val hasPlayServices by lazy { GooglePlayServices.isAvailable(this) }
    private lateinit var notificationManager: NotificationManagerCompat
    private val refreshLock = Any()
    private val familyRealtime = TripMonitorFamilyRealtime(::fetchBackendJson)

    @Volatile
    private var session: TrackingSession? = null
    @Volatile
    private var appInForeground = true
        set(value) {
            field = value
            if (value && overshootConfirmedAtMs != 0L) {
                overshootSeenInApp = true
            }
        }
    private var foregroundStarted = false

    /** Why the last promotion to the foreground failed, as [TripStartOutcome] reasons go. */
    private var foregroundFailureReason = TripStartOutcome.REASON_OTHER

    /**
     * The id of the latest start command delivered. Stopping goes by it, so
     * a start the app has sent since — not yet delivered — keeps the service:
     * one sent with startForegroundService() still owes startForeground(), and
     * bringing the service down before then crashes the app. "Resume" followed
     * at once by the trip did that (ForegroundServiceDidNotStartInTimeException).
     */
    @Volatile
    private var latestStartId = 0
    @Volatile
    private var latestLocation: Location? = null

    /**
     * Owns the "is the user on the bus" question. It is fed the user's own fixes
     * and the live vehicle positions, and never looks at whether the app is in
     * the foreground — a trip does not stop being a trip when the user opens
     * the app.
     */
    private var detector: TripRideDetector? = null

    /**
     * Names the trip [detector] was built for. Every "I have boarded" / "not
     * yet" button carries the id of the trip it was made for, and one made for
     * another trip is not acted on: a tap can be delivered, or a notification
     * linger, after the rider has moved on to another route or direction.
     */
    @Volatile
    private var tripId = 0L
    private var latestRide = RideSnapshot()
    private val detectorLock = Any()
    /** Under detectorLock: newer app-provided stop data supersedes pending stop requests. */
    private var stopFeedRevision = 0L

    /**
     * Under detectorLock: the latest observation of the boarding stop the
     * detector has been told of, from each route that estimates for it. None
     * is told twice.
     */
    private val boardingStopObservations = HashMap<String, StopObservation>()

    /**
     * Under detectorLock: when the latest observation of the boarding stop
     * the detector has been told of was made, for each route — kept for the
     * whole trip. [boardingStopObservations] lets go of an observation once
     * it is too old to stand, and it is then no less one already told: the
     * backend can go on answering with it.
     */
    private val boardingStopObservationsToldAtMs = HashMap<String, Long>()

    /**
     * Under detectorLock: when the latest observation taken up so far was
     * made, for each stop and each route that estimates for it — whether the
     * route screen sent it or the monitor fetched it. What the screen sends is
     * news only if it is later than that.
     */
    private val stopObservationsTaken = HashMap<Pair<Int, String>, Long>()
    private var boardingAlertSent = false
    /** The question about a departed bus the detector had open at the last refresh; 0 when none. */
    private var openBoardingCheckId = 0L
    /** When the "準備上車" reminder now up was posted; 0 when this trip has not posted one. */
    private var boardingAlertPostedAtMs = 0L
    /** The question whose buttons the boarding prompt on screen carries; 0 when none is shown. */
    private var boardingCheckNotificationId = 0L
    private var boardingCheckSetupId: String? = null
    /** The question the rider has been alerted to. */
    private var boardingCheckAlertedId = 0L
    private var destinationSetupPromptSent = false
    private var arrivalDetectedAtMs = 0L
    private var destinationAlertStage = 0

    /**
     * When the rider was first told they had ridden past their destination;
     * 0 while they have not been. From then on the trip is kept up to remind
     * them, rather than ended there and then: see [followOvershoot]. Read
     * off the main thread only to word the tracking notification.
     */
    @Volatile
    private var overshootConfirmedAtMs = 0L

    /** How many times the rider has been alerted to the overshoot, the first time included. */
    private var overshootAlertsPosted = 0
    private var overshootAlertToken: String? = null
    private var lastOvershootAlertAtMs = 0L

    /** The rider has had the app in front of them since the overshoot was confirmed. */
    private var overshootSeenInApp = false
    private var lastWentBackgroundAtMs = 0L
    private var refreshInFlight = false
    private var refreshPending = false
    private var lastRefreshStartedAtMs = 0L
    private var cachedLiveRouteIds: List<String> = emptyList()
    private var cachedLivePathId: Int? = null
    private var cachedLiveFetchedAtMs = 0L
    private var cachedLiveStops: Map<Int, LiveStopState> = emptyMap()
    /** Under refreshLock: a request for the stop feed is out. */
    private var liveStopFetchInFlight = false
    /** Under refreshLock: every family route shares the same polling policy. */
    private val busFeedRefreshByRoute = mutableMapOf<String, BusFeedRefresh>()
    private var liveStopBackoffUntilMs = 0L
    private var wakeLock: PowerManager.WakeLock? = null
    private var tripStartedAtMs = 0L

    /** The boarding stop's ETA as of the last published snapshot; main thread. */
    private var latestBoardingEtaSeconds: Int? = null

    /**
     * How hard the monitor works right now: location rate, polling rate and
     * whether the CPU is held awake all follow it. See [computePace].
     */
    private enum class Pace { FULL, MID, FAR }

    @Volatile private var pace = Pace.FULL

    /** The pace the location request in force was made for; null if none. */
    private var activeLocationPace: Pace? = null

    /** A short lock held while an alarm-driven poll runs without the main lock. */
    private var pollWakeLock: PowerManager.WakeLock? = null

    /**
     * What the tracking notification last showed, to skip identical posts. Set
     * on the main thread; cleared from others when a post must be repeated.
     */
    @Volatile private var lastPostedSession: TrackingSession? = null
    @Volatile private var lastPostedSnapshot: TrackingSnapshot? = null

    private val pollingRunnable = object : Runnable {
        override fun run() {
            if (!foregroundStarted) {
                return
            }
            // Refresh in the foreground too: the notification, the ETA text and
            // the boarding question all depend on this loop, and skipping it
            // while the app is open was why boarding went unnoticed.
            refreshNotification()
            mainHandler.postDelayed(this, pollIntervalMs())
            schedulePollAlarmIfUnlocked()
        }
    }

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(locationResult: LocationResult) {
            locationResult.lastLocation?.let(::takeUpLocation)
        }
    }

    private fun takeUpLocation(location: Location) {
        latestLocation = location
        onUserLocation(location)
        refreshNotification()
    }

    private fun onUserLocation(location: Location): Unit = synchronized(detectorLock) {
        val currentDetector = detector ?: return
        currentDetector.onUserLocation(
            RideGeoPoint(
                latitude = location.latitude,
                longitude = location.longitude,
                // The fix's real age, so that a cached one from minutes ago is
                // recognised as stale instead of passing for the present.
                timestampMs = rideFixTimestampMs(location),
                accuracyMeters = if (location.hasAccuracy()) location.accuracy else 0f,
                speedMetersPerSecond = location.speed.takeIf { location.hasSpeed() && it > 0f },
            ),
        )
    }

    override fun onCreate() {
        super.onCreate()
        notificationManager = NotificationManagerCompat.from(this)
        runningInstance = WeakReference(this)
    }

    /** The trip a new one would have to replace; see [ActiveTrip]. */
    internal fun currentActiveTrip(nowMs: Long = System.currentTimeMillis()): ActiveTrip? =
        activeTripOf(
            session = session,
            tripId = tripId,
            hasBoarded = currentRideSnapshot().hasBoarded,
            paused = AppRuntimeStateStore.loadPausedTripMonitor(this),
            nowMs = nowMs,
        )

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        latestStartId = startId
        // Fulfil the foreground-service deadline before parsing the route,
        // reading preferences, initializing Play Services or building OEM extras.
        // A queued start can reach this instance after a stop, so do this for
        // every start command, not just in onCreate().
        if (intent == null || intent.action == null) {
            ensureForegroundStarted()
            // The trip was lost, but Android can still be showing its warning.
            stopTracking(cancelAlertNotification = !hasPostedOvershootAlert())
            return START_NOT_STICKY
        }
        if (intent.action == ACTION_START_OR_UPDATE && !ensureForegroundStarted()) {
            stopTracking()
            deliverStartOutcome(
                intent.getStringExtra(EXTRA_START_TOKEN),
                TripStartOutcome.failed(foregroundFailureReason),
            )
            return START_NOT_STICKY
        }

        when (intent.action) {
            ACTION_STOP -> {
                AppRuntimeStateStore.clearPausedTripMonitor(this)
                stopTracking()
                return START_NOT_STICKY
            }

            ACTION_RELEASE -> {
                // Only a trip that screen set up is its to end: not one set up
                // elsewhere since, nor a ride paused on board to ask where to
                // get off.
                val setUpAs = intent.getStringArrayExtra(EXTRA_TRIP_SESSION_IDS).orEmpty()
                val paused = AppRuntimeStateStore.loadPausedTripMonitor(this)
                if (paused?.tripSessionId in setUpAs &&
                    paused?.awaitsADestinationOnBoard(System.currentTimeMillis()) == false
                ) {
                    // Paused by the rider, or over: done with, like the trip.
                    AppRuntimeStateStore.clearPausedTripMonitor(this)
                }
                if (session == null) {
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                if (session?.tripSessionId !in setUpAs) {
                    return START_STICKY
                }
                stopTracking()
                return START_NOT_STICKY
            }

            ACTION_PAUSE -> {
                // The app sends a reason or an explicit session. A notification
                // speaks only for its own trip; an old, unscoped button speaks
                // for none, even if it starts the service after a stop.
                val appRequest = intent.data == null && !intent.hasExtra(EXTRA_TRIP_ID) &&
                    (intent.hasExtra(EXTRA_PAUSE_REASON) || intent.hasExtra(EXTRA_SESSION_JSON))
                if (!appRequest) {
                    if (session == null) {
                        stopSelf(startId)
                        return START_NOT_STICKY
                    }
                    if (!isForTheCurrentTrip(intent) || intent.data != pauseUri(tripId)) {
                        return START_STICKY
                    }
                }
                val reason = intent.getStringExtra(EXTRA_PAUSE_REASON)
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() }
                    ?: PAUSE_REASON_USER
                val explicitSession = intent.getStringExtra(EXTRA_SESSION_JSON)?.let(::parseSessionJson)
                pauseTracking(reason, explicitSession)
                return START_NOT_STICKY
            }

            ACTION_SET_APP_FOREGROUND -> {
                appInForeground = intent.getBooleanExtra(EXTRA_APP_IN_FOREGROUND, true)
                lastWentBackgroundAtMs = if (appInForeground) {
                    0L
                } else {
                    System.currentTimeMillis()
                }
                AppRuntimeStateStore.setAppInForeground(this, appInForeground)
                if (session == null) {
                    stopTracking(cancelAlertNotification = !hasPostedOvershootAlert())
                    return START_NOT_STICKY
                }
                lastPostedSnapshot = null
                syncPace()
                syncWakeLock()
                refreshNotification(force = true)
                startPolling()
                return START_STICKY
            }

            ACTION_POLL -> {
                // The alarm that stands in for the handler's timer while the
                // CPU is allowed to sleep. A stray one after the trip ended
                // has nothing to refresh.
                if (session == null) {
                    stopTracking(cancelAlertNotification = !hasPostedOvershootAlert())
                    return START_NOT_STICKY
                }
                acquirePollWakeLock()
                refreshNotification()
                startPolling()
                return START_STICKY
            }

            ACTION_RESUME -> {
                AppRuntimeStateStore.clearPausedTripMonitor(this)
                if (session == null) {
                    // Started solely to clear the paused flag — nothing to keep
                    // running until the next startOrUpdate arrives. The app
                    // sends that straight after, so this must not stop the
                    // service under it (see latestStartId).
                    stopSelf(startId)
                }
                return START_NOT_STICKY
            }

            ACTION_MARK_BOARDED -> {
                if (session == null) {
                    // A delayed button is not acknowledgement of a missed-stop warning.
                    stopTracking(cancelAlertNotification = false)
                    return START_NOT_STICKY
                }
                if (!isCurrentBoardingAnswer(intent)) {
                    // The rider has since set up another trip, possibly at the same stops.
                    return START_STICKY
                }
                val now = System.currentTimeMillis()
                val answered = synchronized(detectorLock) {
                    val heard = detector?.confirmBoardedByUser(now, answeredBoardingCheckId(intent)) == true
                    if (heard) {
                        latestRide = detector?.snapshot(now) ?: RideSnapshot()
                    }
                    heard
                }
                if (!answered) {
                    // "Yes" to a question that is over — answered since, or
                    // replaced. Whatever is pending now is not what it was
                    // said of, and stays to be answered.
                    return START_STICKY
                }
                boardingAlertSent = true
                cancelBoardingCheckPrompt()
                refreshNotification(force = true)
                return START_STICKY
            }

            ACTION_NOT_BOARDED -> {
                if (session == null) {
                    stopTracking(cancelAlertNotification = false)
                    return START_NOT_STICKY
                }
                if (!isCurrentBoardingAnswer(intent)) {
                    return START_STICKY
                }
                val now = System.currentTimeMillis()
                val answered = synchronized(detectorLock) {
                    // Only the bus that was asked about is set aside; the next
                    // one still gets detected and asked about in its turn.
                    val changed = detector?.declineBoarding(now, answeredBoardingCheckId(intent)) == true
                    if (changed) {
                        latestRide = detector?.snapshot(now) ?: RideSnapshot()
                    }
                    changed
                }
                if (!answered) {
                    // "Not yet" to a question no longer pending: the ride as
                    // it now stands, its alerts and any newer question are
                    // not what it was said of.
                    return START_STICKY
                }
                boardingAlertSent = false
                boardingAlertPostedAtMs = 0L
                destinationSetupPromptSent = false
                arrivalDetectedAtMs = 0L
                destinationAlertStage = 0
                // Not on that bus, so not carried past anything on it either.
                forgetOvershoot(withdrawAlert = true)
                cancelBoardingCheckPrompt()
                refreshNotification(force = true)
                return START_STICKY
            }

            ACTION_ACKNOWLEDGE_OVERSHOOT -> {
                val token = intent.getStringExtra(EXTRA_OVERSHOOT_TOKEN)
                val matchesPosted = token != null && notificationManager.activeNotifications.any {
                    it.id == ALERT_NOTIFICATION_ID &&
                        it.notification.extras.getString(EXTRA_OVERSHOOT_TOKEN) == token
                }
                if (session == null) {
                    // The trip has ended; dismiss only the warning this button names.
                    stopTracking(cancelAlertNotification = matchesPosted)
                    return START_NOT_STICKY
                }
                if (!isForTheCurrentTrip(intent) || token == null ||
                    token != overshootAlertToken || overshootConfirmedAtMs == 0L
                ) {
                    // A delayed button can belong to another trip or an earlier
                    // destination. Never dismiss a newer warning for the rider.
                    if (matchesPosted) {
                        notificationManager.cancel(ALERT_NOTIFICATION_ID)
                    }
                    return START_STICKY
                }
                // The rider knows: there is nothing left to remind them of.
                pauseTracking(PAUSE_REASON_OVERSHOT)
                return START_NOT_STICKY
            }

            ACTION_START_OR_UPDATE -> {
                val startToken = intent.getStringExtra(EXTRA_START_TOKEN)
                val sessionJson = intent.getStringExtra(EXTRA_SESSION_JSON)
                val parsedSession = sessionJson?.let(::parseSessionJson)
                if (parsedSession == null) {
                    stopTracking()
                    deliverStartOutcome(startToken, TripStartOutcome.failed(TripStartOutcome.REASON_OTHER))
                    return START_NOT_STICKY
                }
                // The ride paused on board that the rider agreed to give up
                // for this start; its pause goes with it.
                var replacedPausedRide = false
                if (intent.getBooleanExtra(EXTRA_GUARD_ACTIVE_TRIP, false)) {
                    // Asked for from outside the trip being tracked — a remote
                    // request — this start must not take another trip's place
                    // unless the rider agreed to give up that very trip. It is
                    // checked here, where starts are taken one at a time, so
                    // two arriving together cannot each replace the other.
                    val active = currentActiveTrip()
                    val replaceTripKey = intent.getStringExtra(EXTRA_REPLACE_TRIP_KEY)
                    if (active != null &&
                        !active.allowsGuardedStartOf(parsedSession, replaceTripKey)
                    ) {
                        deliverStartOutcome(
                            startToken,
                            TripStartOutcome(status = TripStartOutcome.ACTIVE_TRIP, activeTrip = active),
                        )
                        if (session == null) {
                            // Only promoted for this start; the ride paused on
                            // board stays paused, still asking the rider where
                            // to get off, and nothing runs meanwhile.
                            stopTracking(cancelAlertNotification = false)
                            return START_NOT_STICKY
                        }
                        return START_STICKY
                    }
                    replacedPausedRide = active != null &&
                        active.awaitingDestination &&
                        active.key == replaceTripKey
                }

                val previousDestination = session?.destinationStopId
                val previousBoarding = session?.boardingStopId
                val previousRouteId = session?.routeId
                val previousRouteKey = session?.routeKey
                val previousPathId = session?.pathId
                val previousStopIds = session?.stops?.map { it.stopId }
                val previousFamily = session?.realtimeRouteIds?.toSet()
                val hadSession = session != null
                val hadDetector = session != null && detectorExists()
                if (AppRuntimeStateStore.isTripMonitorPausedFor(this, parsedSession)) {
                    appInForeground = parsedSession.appInForeground
                    stopTracking()
                    deliverStartOutcome(startToken, TripStartOutcome(status = TripStartOutcome.PAUSED))
                    return START_NOT_STICKY
                }
                val startedAtMs = System.currentTimeMillis()
                val storedPause = AppRuntimeStateStore.loadPausedTripMonitor(this)
                val resumedRide = storedPause?.takeIf { paused ->
                    !hadDetector && continuesBoardedRide(paused, parsedSession, startedAtMs)
                }
                val continuesBoardedRide = resumedRide != null
                if (!continuesBoardedRide && storedPause?.matches(parsedSession) == true) {
                    // The trip that pause was made on, set up again or a day
                    // on, is being watched afresh. Left standing, it would hold
                    // off this trip the next time the route screen sends it
                    // without saying it was set up — opened again, say.
                    AppRuntimeStateStore.clearPausedTripMonitor(this)
                } else if (!continuesBoardedRide && replacedPausedRide) {
                    // Another trip took the place of the ride paused on board.
                    // Left standing, the pause would be that ride again — the
                    // active trip later starts are held against — as soon as
                    // this one is not tracked, ended or lost with the process.
                    AppRuntimeStateStore.clearPausedTripMonitor(this)
                }
                appInForeground = parsedSession.appInForeground
                // The route screen's display state: placeholders for stops
                // with nothing to show, and the last data it had for as long
                // as its refreshes fail. Whether any of it is news is decided
                // below, where the trip it belongs to is known.
                val providedStops = parsedSession.stops.mapNotNull { stop ->
                    stop.liveData?.let { stop.stopId to it }
                }.toMap()
                if (!appInForeground && lastWentBackgroundAtMs == 0L) {
                    lastWentBackgroundAtMs = System.currentTimeMillis()
                }
                AppRuntimeStateStore.setAppInForeground(this, appInForeground)
                val tripOriginChanged =
                    previousBoarding != parsedSession.boardingStopId ||
                        previousRouteId != parsedSession.routeId ||
                        // Some providers leave routeId blank, so the route key
                        // is what actually tells two routes apart.
                        previousRouteKey != parsedSession.routeKey ||
                        // The other direction of the same route can share a
                        // boarding stop, yet it is another line of stops: the
                        // detector measures everything along the one it was
                        // built with.
                        previousPathId != parsedSession.pathId ||
                        previousStopIds != parsedSession.stops.map { it.stopId }
                val destinationChanged =
                    previousDestination != parsedSession.destinationStopId
                val familyChanged = previousFamily != parsedSession.realtimeRouteIds.toSet()
                // A preliminary primary-route response must not keep a waiting
                // reminder locked to that bus once the family arrives, and the
                // detector must exist before anything can consult it. A ride the
                // user already confirmed is never rebuilt out from under them.
                val rideAlreadyConfirmed = currentRideSnapshot().hasBoarded
                val startsNewTrip = tripOriginChanged ||
                    (familyChanged && !rideAlreadyConfirmed) ||
                    !hadDetector
                if (startsNewTrip) {
                    tripStartedAtMs = startedAtMs
                    boardingAlertSent = false
                    openBoardingCheckId = 0L
                    boardingAlertPostedAtMs = 0L
                    destinationSetupPromptSent = false
                    arrivalDetectedAtMs = 0L
                    destinationAlertStage = 0
                    forgetOvershoot(withdrawAlert = true)
                    cancelBoardingCheckPrompt()
                } else if (destinationChanged) {
                    // Choosing a destination after boarding must not unlock the
                    // current vehicle and fall back to the next bus at the
                    // boarding stop. Only the destination alert lifecycle is new.
                    // A rider who missed their stop and chose one further on
                    // rides on to it, told of that as of any other.
                    destinationSetupPromptSent = false
                    arrivalDetectedAtMs = 0L
                    destinationAlertStage = 0
                    forgetOvershoot(withdrawAlert = true)
                }
                // The session and the detector built for it change hands in one
                // step: a refresh still fetching for the previous trip looks
                // for exactly this before it applies what it brought back.
                synchronized(detectorLock) {
                    // Sent by a screen that did not set it up — opened again
                    // on the trip being watched — this is still that trip, and
                    // it keeps the setting-up a pause of it will belong to.
                    session = if (!startsNewTrip && parsedSession.tripSessionId == null) {
                        parsedSession.copy(tripSessionId = session?.tripSessionId)
                    } else {
                        parsedSession
                    }
                    // A new trip waits until its first ride is published; an
                    // update of the trip being watched keeps how far it got.
                    if (startsNewTrip || !tripPresence.isActive) {
                        publishTripPresence(TripPresence.waitingFor(parsedSession))
                    }
                    val tracking = if (startsNewTrip) {
                        createDetector(parsedSession).also { created ->
                            if (resumedRide != null) {
                                // Choosing where to get off, in answer to "you
                                // have boarded", is the rider confirming it —
                                // but of a ride that began some stops back, on
                                // the bus it was on then if that was known.
                                created.resumeConfirmedRide(resumedRide.rideVehicleId)
                            }
                            detector = created
                            tripId = maxOf(tripId + 1, System.currentTimeMillis())
                            latestRide = RideSnapshot()
                            boardingStopObservations.clear()
                            boardingStopObservationsToldAtMs.clear()
                            stopObservationsTaken.clear()
                            // It starts knowing nothing, so both feeds are due
                            // at once, and the last trip's failures are not its
                            // own to sit out.
                            forgetLiveFeeds()
                        }
                    } else {
                        if (familyChanged) {
                            synchronized(refreshLock) {
                                busFeedRefreshByRoute.keys.retainAll(parsedSession.realtimeRouteIds.toSet())
                            }
                        }
                        detector?.also { it.updateDestination(parsedSession.destinationStopId) }
                    }
                    takeUpStopsFromTheApp(parsedSession, providedStops, startedAtMs)
                    // While the app is open it does the fetching, and this is
                    // all the detector hears of the boarding stop's ETA. What
                    // of it is news is decided there, stop by stop and route
                    // by route.
                    tracking?.let { feedBoardingEta(it, parsedSession, providedStops, fromTheApp = true) }
                }
                if (startsNewTrip) {
                    if (continuesBoardedRide) {
                        boardingAlertSent = true
                        AppRuntimeStateStore.clearPausedTripMonitor(this)
                    }
                    refreshRideSnapshot(System.currentTimeMillis())
                    // Only the very first update seeds the detector from the
                    // session's stale position; a later re-seed would replay an
                    // old fix as if it were current.
                    if (!hadSession) {
                        latestLocation = createSessionLocation(parsedSession) ?: latestLocation
                        latestLocation?.let(::onUserLocation)
                    }
                }

                createAlertNotificationChannel()
                lastPostedSnapshot = null
                requestLocationUpdates()
                syncWakeLock()
                refreshNotification(force = true)
                startPolling()
                deliverStartOutcome(startToken, TripStartOutcome.started(session, tripId))
            }
        }
        return START_STICKY
    }

    /**
     * Takes up, under detectorLock, the stops of the route screen's update
     * that are news: observed recently, and later than anything taken up for
     * that stop so far. The same observation sent again, or one grown old,
     * leaves what the monitor has alone.
     *
     * Each stop is judged by itself. The screen's stops are not all observed
     * at one moment — the routes of a family are fetched and merged stop by
     * stop — so a stop can be news in an update where no other is, and where
     * the newest observation in it is one already taken.
     *
     * News of the boarding stop stands in for the monitor's own fetch of the
     * stop feed, which is put off; while the screen has none, the monitor
     * fetches for itself, on its own schedule. With no boarding stop chosen,
     * news of any stop does.
     */
    private fun takeUpStopsFromTheApp(
        session: TrackingSession,
        providedStops: Map<Int, LiveStopState>,
        nowMs: Long,
    ) {
        val routeIds = session.realtimeRouteIds
        val known = synchronized(refreshLock) {
            if (cachedLiveRouteIds == routeIds && cachedLivePathId == session.pathId) cachedLiveStops else emptyMap()
        }
        val news = providedStops.filter { (stopId, stop) ->
            stop.observations.any { observation ->
                observation.wasMadeRecently(nowMs) &&
                    (observation.atMs ?: 0L) > (stopObservationsTaken[stopId to observation.source] ?: 0L)
            }
        }
        if (news.isEmpty()) {
            return
        }
        noteStopObservationsTaken(news)
        val standsInForAFetch = session.boardingStopId?.let(news::containsKey) ?: true
        if (standsInForAFetch) {
            // A request already out was asked before this was observed.
            stopFeedRevision++
        }
        synchronized(refreshLock) {
            cachedLiveStops = known + news
            val nowElapsed = SystemClock.elapsedRealtime()
            if (standsInForAFetch) {
                cachedLiveFetchedAtMs = nowElapsed
            } else if (cachedLiveRouteIds != routeIds || cachedLivePathId != session.pathId) {
                // Nothing has been fetched for this trip yet: it is due.
                // The longest interval any pace asks for, so it is due at all
                // of them.
                cachedLiveFetchedAtMs = nowElapsed - maxOf(LIVE_STOP_REFRESH_INTERVAL_MS, FAR_POLL_INTERVAL_MS)
            }
            cachedLiveRouteIds = routeIds
            cachedLivePathId = session.pathId
        }
    }

    /** Under detectorLock. */
    private fun noteStopObservationsTaken(stops: Map<Int, LiveStopState>) {
        stops.forEach { (stopId, stop) ->
            stop.observations.forEach { observation ->
                val atMs = observation.atMs ?: return@forEach
                val key = stopId to observation.source
                stopObservationsTaken[key] = maxOf(stopObservationsTaken[key] ?: 0L, atMs)
            }
        }
    }

    private fun detectorExists(): Boolean = synchronized(detectorLock) { detector != null }

    /** A trip as one refresh sees it: the session, and the detector built for it. */
    private class TrackedTrip(
        val session: TrackingSession,
        val detector: TripRideDetector,
        val stopFeedRevision: Long,
    )

    private data class BusFeedRefresh(
        val fetchedAtElapsedMs: Long? = null,
        val retryAtElapsedMs: Long = 0L,
        /**
         * The request for this route's vehicles that is out, if one is. Only
         * its own answer, or its own failure, may say what happens next: a
         * route dropped from the family and put back starts over, and an
         * answer to the request from before is not this one's.
         */
        val request: Any? = null,
    )

    private fun currentTrip(): TrackedTrip? = synchronized(detectorLock) {
        val currentSession = session ?: return null
        val currentDetector = detector ?: return null
        TrackedTrip(currentSession, currentDetector, stopFeedRevision)
    }

    /**
     * Applies what a request brought back for [trip], unless the trip has been
     * replaced while the request was out; returns whether it was applied.
     *
     * The rider can open another route, or the other direction, while a request
     * is in flight. The check and [apply] share the lock the detector is
     * replaced under, so what was fetched for one trip never lands in the next.
     */
    private fun applyToTrip(trip: TrackedTrip, apply: () -> Unit): Boolean =
        synchronized(detectorLock) {
            if (detector !== trip.detector) {
                return false
            }
            apply()
            true
        }

    /**
     * Runs [action] on the main thread unless by then [trackedSession] has been
     * replaced, or the ride has moved on from [ride] — the rider has answered
     * the boarding question, say. Sessions are only ever replaced on the main
     * thread and answers arrive there, so once the check has passed neither can
     * happen before [action] has run.
     */
    private fun postIfStillTracking(
        trackedSession: TrackingSession,
        ride: RideSnapshot? = null,
        action: () -> Unit,
    ) {
        mainHandler.post {
            if (session === trackedSession && (ride == null || currentRideSnapshot() === ride)) {
                action()
            }
        }
    }

    /**
     * Whether [session] is the ride that was paused for want of a destination,
     * now given one.
     *
     * On board with nowhere to get off there is nothing to remind the rider of,
     * so the monitor asks them to choose a stop and pauses. Their answer starts
     * it again — on the same bus. Coming back as "waiting to board" would throw
     * the ride away at the very moment the reminders it was chosen for become
     * possible, and mid-route there may be nothing left to detect it from.
     *
     * It is the same ride when it is the same route, direction and boarding
     * stop. A ride paused with no boarding stop chosen is matched by any: the
     * route screen fills in the stop nearest the rider when none is chosen,
     * and by the time they answer, that is a stop further down the route.
     */
    private fun continuesBoardedRide(
        paused: TripMonitorPauseState,
        session: TrackingSession,
        nowMs: Long,
    ): Boolean {
        return paused.reason == PAUSE_REASON_BOARDED_NO_DESTINATION &&
            paused.destinationStopId == null &&
            session.destinationStopId != null &&
            paused.provider == session.provider &&
            paused.routeKey == session.routeKey &&
            paused.pathId == session.pathId &&
            (paused.boardingStopId == null || paused.boardingStopId == session.boardingStopId) &&
            nowMs - paused.pausedAtMs in 0L..BOARDED_RIDE_RESUME_WINDOW_MS
    }

    override fun onDestroy() {
        if (runningInstance?.get() === this) {
            runningInstance = null
        }
        // A refresh still in flight has no trip left to apply itself to.
        synchronized(detectorLock) {
            session = null
            publishTripPresence(TripPresence.IDLE)
            detector = null
        }
        mainHandler.removeCallbacksAndMessages(null)
        stopLocationUpdates()
        releaseWakeLock()
        releasePollWakeLock()
        cancelPollAlarm()
        ioExecutor.shutdownNow()
        feedExecutor.shutdownNow()
        super.onDestroy()
    }

    /**
     * A partial wake lock for as long as a trip is being tracked.
     *
     * With the screen off and the phone still, the CPU suspends between wakeups
     * and the 15-second refresh loop stalls — the app cannot then tell "still
     * waiting at the stop" from "already on the bus". Holding this keeps the
     * loop and the detector's timers running for the length of the trip.
     *
     * This covers the idle/screen-off case. Deep Doze ignores wake locks
     * outright, so a phone that has been motionless for half an hour is still
     * at the mercy of the platform and the OEM; the lock is a mitigation, not
     * a guarantee.
     */
    private fun acquireWakeLock() {
        val manager = getSystemService(PowerManager::class.java) ?: return
        if (wakeLock?.isHeld == true) {
            return
        }
        val lock = runCatching {
            manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
        }.getOrNull() ?: return
        lock.setReferenceCounted(false)
        runCatching { lock.acquire(WAKE_LOCK_TIMEOUT_MS) }
        wakeLock = lock
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        runCatching { if (lock.isHeld) lock.release() }
    }

    private fun buildStartupSnapshot(session: TrackingSession): TrackingSnapshot {
        val startupLocation = latestLocation ?: createSessionLocation(session)
        val nearestIndex = startupLocation?.let { location ->
            findNearestStopIndex(session.stops, location)
        } ?: -1
        val subTextParts = mutableListOf<String>()
        if (session.pathName.isNotBlank()) {
            subTextParts += session.pathName
        }
        session.boardingStopName?.takeIf { it.isNotBlank() }?.let { stopName ->
            subTextParts += "上車站 $stopName"
        }
        session.destinationStopName?.takeIf { it.isNotBlank() }?.let { stopName ->
            subTextParts += "下車站 $stopName"
        }
        val content = when {
            nearestIndex >= 0 -> "最近站牌 ${session.stops[nearestIndex].stopName}"
            session.destinationStopName?.isNotBlank() == true ->
                "已啓動 ${session.destinationStopName} 下車提醒"
            session.boardingStopName?.isNotBlank() == true ->
                "已啓動 ${session.boardingStopName} 乘車提醒"
            appInForeground -> "已啓動這條路線的乘車提醒"
            else -> "背景乘車提醒已啓動"
        }
        return TrackingSnapshot(
            title = session.routeName,
            content = content,
            subText = subTextParts.ifEmpty { listOf("背景乘車提醒已啓動") }.joinToString(" · "),
            progressMax = null,
            progressValue = null,
            shortCriticalText = null,
        )
    }

    private fun createSessionLocation(session: TrackingSession): Location? {
        return session.initialLatitude?.let { latitude ->
            session.initialLongitude?.let { longitude ->
                Location("trip_monitor_session").apply {
                    this.latitude = latitude
                    this.longitude = longitude
                    // The route screen's last position can be minutes old by
                    // the time the trip starts; carrying when it was taken lets
                    // the detector judge that for itself.
                    session.initialLocationTimestampMs?.let { time = it }
                }
            }
        }
    }

    private fun createDetector(session: TrackingSession): TripRideDetector {
        return TripRideDetector(
            stops = session.stops,
            pathId = session.pathId,
            boardingStopId = session.boardingStopId,
            destinationStopId = session.destinationStopId,
        )
    }

    private fun ensureForegroundStarted(): Boolean {
        if (foregroundStarted) {
            return true
        }
        foregroundFailureReason = TripStartOutcome.REASON_OTHER
        return runCatching {
            createTrackingNotificationChannel()
            val notification = NotificationCompat.Builder(this, TRACKING_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_status_bus)
                .setContentTitle("YABus")
                .setContentText("正在啟動乘車提醒…")
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .build()
            startForegroundInternal(notification)
        }.getOrDefault(false)
    }

    private fun startForegroundInternal(notification: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    TRACKING_NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
                )
            } else {
                startForeground(TRACKING_NOTIFICATION_ID, notification)
            }
            foregroundStarted = true
            true
        } catch (error: Exception) {
            foregroundFailureReason = TripStartOutcome.reasonFor(error)
            // Android 12+ can reject the promotion (app judged background) and
            // Android 14+ throws SecurityException when the location grant no
            // longer allows a location-type foreground service. Both used to
            // crash the process right as the user switched back to the app —
            // degrade to stopping the monitor instead.
            foregroundStarted = false
            false
        }
    }

    private fun requestLocationUpdates() {
        // Detection needs the user's own track, so updates are requested
        // whenever any location permission is held. Requiring the "allow all
        // the time" grant here is what used to leave the whole boarding state
        // machine inert: a location-type foreground service started while the
        // app was visible keeps while-in-use access after it goes to the
        // background, so the stricter grant is not needed to keep tracking.
        pace = computePace()
        if (!hasLocationPermission()) {
            return
        }
        if (activeLocationPace == pace) {
            // Already requested at this pace; re-requesting on every start
            // command would only restart the provider.
            return
        }
        activeLocationPace = pace
        if (!hasPlayServices) {
            platformLocationUpdates.start(
                buildPlatformLocationRequest(pace),
                precise = pace == Pace.FULL,
            )
            return
        }
        if (!::fusedLocationClient.isInitialized) {
            fusedLocationClient = LocationServices.getFusedLocationProviderClient(this)
        }
        val request = buildLocationRequest(pace)

        runCatching {
            fusedLocationClient.requestLocationUpdates(
                request,
                locationCallback,
                Looper.getMainLooper(),
            )
        }
        runCatching {
            fusedLocationClient.lastLocation.addOnSuccessListener { location ->
                location?.let(::takeUpLocation)
            }
        }
    }

    private fun stopLocationUpdates() {
        runCatching {
            if (::fusedLocationClient.isInitialized) {
                fusedLocationClient.removeLocationUpdates(locationCallback)
            }
        }
        if (!hasPlayServices) {
            platformLocationUpdates.stop()
        }
    }

    /**
     * Location request for [pace].
     *
     * Only FULL is the unfiltered high-accuracy request detection was built
     * on. While the rider merely waits with the bus far off, the user's track
     * is not needed often: a distance filter keeps a phone that is standing
     * still silent, and a maximum delay lets the system batch what it does
     * deliver. The cost is that a stationary rider's last fix ages past the
     * detector's staleness limit (see LOCATION_STALE_MS); the first fix of the
     * FULL request that follows, as the bus nears, makes it current again.
     */
    private fun buildLocationRequest(pace: Pace): LocationRequest = when (pace) {
        Pace.FULL -> LocationRequest.Builder(
            Priority.PRIORITY_HIGH_ACCURACY,
            LOCATION_UPDATE_INTERVAL_MS,
        )
            .setMinUpdateIntervalMillis(LOCATION_MIN_UPDATE_INTERVAL_MS)
            .setMinUpdateDistanceMeters(0f)

        Pace.MID -> LocationRequest.Builder(
            Priority.PRIORITY_BALANCED_POWER_ACCURACY,
            WAITING_LOCATION_UPDATE_INTERVAL_MS,
        )
            .setMinUpdateIntervalMillis(WAITING_LOCATION_MIN_UPDATE_INTERVAL_MS)
            .setMinUpdateDistanceMeters(WAITING_LOCATION_MIN_DISTANCE_METERS)
            .setMaxUpdateDelayMillis(WAITING_LOCATION_MAX_DELAY_MS)

        Pace.FAR -> LocationRequest.Builder(
            Priority.PRIORITY_LOW_POWER,
            FAR_LOCATION_UPDATE_INTERVAL_MS,
        )
            .setMinUpdateIntervalMillis(FAR_LOCATION_MIN_UPDATE_INTERVAL_MS)
            .setMinUpdateDistanceMeters(FAR_LOCATION_MIN_DISTANCE_METERS)
            .setMaxUpdateDelayMillis(FAR_LOCATION_MAX_DELAY_MS)
    }.setWaitForAccurateLocation(false).build()

    /** [buildLocationRequest] for Android's own providers. */
    private fun buildPlatformLocationRequest(pace: Pace): LocationRequestCompat = when (pace) {
        Pace.FULL -> LocationRequestCompat.Builder(LOCATION_UPDATE_INTERVAL_MS)
            .setQuality(LocationRequestCompat.QUALITY_HIGH_ACCURACY)
            .setMinUpdateIntervalMillis(LOCATION_MIN_UPDATE_INTERVAL_MS)

        Pace.MID -> LocationRequestCompat.Builder(WAITING_LOCATION_UPDATE_INTERVAL_MS)
            .setQuality(LocationRequestCompat.QUALITY_BALANCED_POWER_ACCURACY)
            .setMinUpdateIntervalMillis(WAITING_LOCATION_MIN_UPDATE_INTERVAL_MS)
            .setMinUpdateDistanceMeters(WAITING_LOCATION_MIN_DISTANCE_METERS)
            .setMaxUpdateDelayMillis(WAITING_LOCATION_MAX_DELAY_MS)

        Pace.FAR -> LocationRequestCompat.Builder(FAR_LOCATION_UPDATE_INTERVAL_MS)
            .setQuality(LocationRequestCompat.QUALITY_LOW_POWER)
            .setMinUpdateIntervalMillis(FAR_LOCATION_MIN_UPDATE_INTERVAL_MS)
            .setMinUpdateDistanceMeters(FAR_LOCATION_MIN_DISTANCE_METERS)
            .setMaxUpdateDelayMillis(FAR_LOCATION_MAX_DELAY_MS)
    }.build()

    /**
     * How hard to work now. FULL while the app is open, the rider is on the
     * bus, or the bus is close to the boarding stop; otherwise the farther the
     * bus, the slower everything runs. With no ETA to go on it is MID, never
     * FAR: not knowing is no reason to relax further.
     *
     * Each step has a wider margin on the way back out than on the way in, so
     * an ETA wobbling around a threshold does not flip the pace (and restart
     * the location provider) on every refresh.
     */
    private fun computePace(): Pace {
        if (appInForeground || currentRideSnapshot().hasBoarded) {
            return Pace.FULL
        }
        val etaSeconds = latestBoardingEtaSeconds ?: return Pace.MID
        val fullLimit = if (pace == Pace.FULL) APPROACHING_ETA_LEAVE_SECONDS else APPROACHING_ETA_ENTER_SECONDS
        if (etaSeconds <= fullLimit) {
            return Pace.FULL
        }
        val farLimit = if (pace == Pace.FAR) FAR_ETA_LEAVE_SECONDS else FAR_ETA_ENTER_SECONDS
        return if (etaSeconds > farLimit) Pace.FAR else Pace.MID
    }

    /** How often the refresh loop runs at the current pace. */
    private fun pollIntervalMs(): Long = when (pace) {
        Pace.FULL -> POLL_INTERVAL_MS
        Pace.MID -> MID_POLL_INTERVAL_MS
        Pace.FAR -> FAR_POLL_INTERVAL_MS
    }

    /**
     * Re-evaluates the pace and moves everything that follows it: the location
     * request, the refresh cadence, and whether the CPU is held awake.
     */
    private fun syncPace() {
        if (session == null) {
            return
        }
        val previous = pace
        pace = computePace()
        if (activeLocationPace != null && activeLocationPace != pace) {
            requestLocationUpdates()
        }
        // Whether the lock is needed can change with the ETA alone (unknown to
        // known-far) without the pace changing, so this is checked every time.
        syncWakeLock()
        if (pace != previous) {
            // A pending slow tick must not delay the faster pace that has just
            // started, so the loop is re-armed at the new interval.
            startPolling()
        }
    }

    /**
     * Whether the CPU has to be kept awake rather than woken by alarm: only at
     * FULL pace, or while there is no ETA to say the bus is far.
     */
    private fun needsWakeLock(): Boolean =
        pace == Pace.FULL || latestBoardingEtaSeconds == null

    /**
     * Holds the wake lock when [needsWakeLock], and otherwise lets the CPU
     * sleep and relies on [schedulePollAlarmIfUnlocked] (and the location
     * callbacks) to wake it for the next refresh.
     */
    private fun syncWakeLock() {
        if (needsWakeLock()) {
            if (wakeLock?.isHeld != true) {
                acquireWakeLock()
                cancelPollAlarm()
            }
        } else if (wakeLock != null) {
            // Only on the change: the polling loop keeps the alarm armed, and
            // re-arming it on every call would keep pushing it out.
            releaseWakeLock()
            schedulePollAlarmIfUnlocked()
        }
    }

    private fun createPollPendingIntent(): PendingIntent {
        val intent = Intent(this, RouteTripMonitorService::class.java).apply {
            action = ACTION_POLL
        }
        return PendingIntent.getService(
            this,
            POLL_ALARM_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * Without the wake lock the handler's timer stops while the CPU sleeps, so
     * the next refresh is also set as an inexact alarm that may fire in Doze.
     * Doze still rations these (roughly one per several minutes), so a long
     * motionless wait can run later than the pace asks; the rate the platform
     * allows is the floor.
     */
    private fun schedulePollAlarmIfUnlocked() {
        if (!foregroundStarted || session == null || wakeLock?.isHeld == true) {
            return
        }
        runCatching {
            val alarmManager = getSystemService(AlarmManager::class.java) ?: return
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + pollIntervalMs(),
                createPollPendingIntent(),
            )
        }
    }

    private fun cancelPollAlarm() {
        runCatching {
            getSystemService(AlarmManager::class.java)?.cancel(createPollPendingIntent())
        }
    }

    /** Keeps the CPU up just long enough for one alarm-driven refresh. */
    private fun acquirePollWakeLock() {
        val manager = getSystemService(PowerManager::class.java) ?: return
        val lock = pollWakeLock ?: runCatching {
            manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG + ":poll")
        }.getOrNull()?.also {
            it.setReferenceCounted(false)
            pollWakeLock = it
        } ?: return
        runCatching { lock.acquire(POLL_WAKE_LOCK_TIMEOUT_MS) }
    }

    private fun releasePollWakeLock() {
        val lock = pollWakeLock ?: return
        pollWakeLock = null
        runCatching { if (lock.isHeld) lock.release() }
    }

    private fun hasLocationPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            android.Manifest.permission.ACCESS_FINE_LOCATION,
        ) == android.content.pm.PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                this,
                android.Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
    }

    private fun startPolling() {
        mainHandler.removeCallbacks(pollingRunnable)
        if (!foregroundStarted) {
            return
        }
        mainHandler.postDelayed(pollingRunnable, pollIntervalMs())
        schedulePollAlarmIfUnlocked()
    }

    private fun stopPolling() {
        mainHandler.removeCallbacks(pollingRunnable)
        cancelPollAlarm()
    }

    private fun refreshNotification(force: Boolean = false) {
        if (session == null) {
            return
        }
        synchronized(refreshLock) {
            val now = SystemClock.elapsedRealtime()
            if (refreshInFlight) {
                refreshPending = true
                return
            }
            if (
                !force &&
                lastRefreshStartedAtMs != 0L &&
                now - lastRefreshStartedAtMs < MIN_REFRESH_INTERVAL_MS
            ) {
                return
            }
            refreshInFlight = true
            lastRefreshStartedAtMs = now
        }
        val submitted = runCatching {
            ioExecutor.execute {
                try {
                    runCatching { refreshTrip(force) }
                } finally {
                    var shouldRefreshAgain = false
                    synchronized(refreshLock) {
                        refreshInFlight = false
                        if (refreshPending) {
                            refreshPending = false
                            shouldRefreshAgain = true
                        } else {
                            refreshPending = false
                        }
                    }
                    if (shouldRefreshAgain) {
                        mainHandler.postDelayed(
                            { refreshNotification() },
                            MIN_REFRESH_INTERVAL_MS,
                        )
                    }
                }
            }
        }.isSuccess
        if (!submitted) {
            // Executor already shut down (service destroyed mid-refresh).
            synchronized(refreshLock) {
                refreshInFlight = false
                refreshPending = false
            }
        }
    }

    /**
     * One refresh, on the IO thread: ask for whatever feeds are due, let the
     * detector look again at what it already has, and hand what is to be shown
     * and alerted to the main thread.
     *
     * Nothing here waits for the network. The rider's own fixes and the
     * timers — the boarding question, the arrival countdown — move whether or
     * not a request is out, and a request that hangs must not stop them: every
     * feed is fetched on [feedExecutor], and each response, as it is applied,
     * has the ride published again.
     *
     * The trip is read here rather than where the refresh was asked for,
     * because the main thread can replace it at any moment.
     */
    private fun refreshTrip(force: Boolean) {
        val trip = currentTrip() ?: return
        val trackedSession = trip.session
        if (force) {
            // The startup notification replaces whatever is showing, so the
            // next publish must post even if its content is what was posted
            // before it.
            lastPostedSnapshot = null
            // Rich notifications (including OEM integrations) are built off the
            // main thread, after foreground promotion.
            val startup = buildTrackingNotification(buildStartupSnapshot(trackedSession))
            postIfStillTracking(trackedSession) {
                notificationManager.notify(TRACKING_NOTIFICATION_ID, startup)
                lastPostedSnapshot = null
            }
        }
        requestLiveData(trip)
        publishRide(trip)
    }

    /**
     * Lets [trip]'s detector look again and publishes what it makes of the
     * ride. Advanced on every refresh, not just when a feed came back, because
     * the question timing and the user's own progress move independently.
     */
    private fun publishRide(trip: TrackedTrip) {
        val trackedSession = trip.session
        val ride = advanceRide(trip, System.currentTimeMillis()) ?: return
        val trackingSnapshot = buildSnapshot(
            trackedSession,
            latestLocation ?: createSessionLocation(trackedSession),
            ride,
        )
        // Rebuilding and re-posting a notification that would read exactly the
        // same costs more than it looks, especially for the OEM surfaces. The
        // distances are left out of the comparison: only the alerts use them,
        // and they change with every fix without changing what is shown.
        val postKey = trackingSnapshot.copy(
            boardingDistanceMeters = null,
            destinationDistanceMeters = null,
            nearestStopDistanceMeters = null,
        )
        val unchanged = lastPostedSession === trackedSession && lastPostedSnapshot == postKey
        val notification = if (unchanged) null else buildTrackingNotification(trackingSnapshot)
        // Alerts can pause or stop the trip, so they are decided where trips
        // are replaced and the rider's answers arrive: one worked out for the
        // last trip, or from before "I am not on it", must not be acted on.
        // A snapshot overtaken by a later one is dropped there too.
        postIfStillTracking(trackedSession, ride) {
            if (notification != null) {
                notificationManager.notify(TRACKING_NOTIFICATION_ID, notification)
                lastPostedSession = trackedSession
                lastPostedSnapshot = postKey
            }
            latestBoardingEtaSeconds = trackingSnapshot.boardingEtaSeconds
            syncPace()
            // Before the alerts, which can end the trip and with it presence.
            publishTripPresence(
                tripPresenceOf(trackedSession, trackingSnapshot, overshot = overshootConfirmedAtMs != 0L),
            )
            maybeSendTripAlerts(trackedSession, trackingSnapshot)
        }
    }

    /** Publishes [trip]'s ride from a fetch thread, by way of the IO thread. */
    private fun publishRideSoon(trip: TrackedTrip) {
        // Rejected once the service has been destroyed; nothing to publish then.
        runCatching { ioExecutor.execute { runCatching { publishRide(trip) } } }
    }

    /**
     * Asks the backend for whatever the detector is due: the boarding stop's
     * ETA, and the live positions of every vehicle on the route and its
     * family. Returns at once; each response is applied when it arrives.
     *
     * Both feeds share one rate-limit bucket with the rest of the app, so they
     * are throttled by age rather than fetched on every refresh, and a failed
     * request backs that endpoint off instead of hammering the server. Every
     * family route uses that same interval/back-off policy independently, and
     * is fetched independently: a variant that fails, or hangs, silences only
     * itself. A feed with a request already out is not asked for again.
     *
     * A feed is marked as asked for under the lock the trip is replaced under,
     * and only for the trip still being tracked. A refresh reads its trip
     * before it gets here, and the rider can have moved on in between: the
     * new trip starts with nothing asked for, and a mark put on its feeds for
     * the old one would never come off, since whatever a request brings back
     * for a trip that is over is dropped along with its bookkeeping.
     */
    private fun requestLiveData(trip: TrackedTrip) {
        val session = trip.session
        val routeIds = session.realtimeRouteIds
        if (routeIds.isEmpty()) {
            return
        }
        val nowElapsed = SystemClock.elapsedRealtime()
        val (wantsStops, busRouteIdsDue) = synchronized(detectorLock) {
            if (detector !== trip.detector) {
                return
            }
            // A confirmed ride keeps its detector when its family changes.
            // Don't let an older refresh recreate a feed just removed under
            // this same lock; the updated session schedules its own refresh.
            if (this.session !== session && this.session?.realtimeRouteIds != routeIds) {
                return
            }
            synchronized(refreshLock) {
                val stopsDue = !liveStopFetchInFlight && nowElapsed >= liveStopBackoffUntilMs && (
                    cachedLiveRouteIds != routeIds ||
                        cachedLivePathId != session.pathId ||
                        nowElapsed - cachedLiveFetchedAtMs >= maxOf(LIVE_STOP_REFRESH_INTERVAL_MS, pollIntervalMs())
                    )
                if (stopsDue) {
                    liveStopFetchInFlight = true
                }
                val busesDue = routeIds.filter { routeId ->
                    val state = busFeedRefreshByRoute[routeId]
                    state == null || (state.request == null && nowElapsed >= state.retryAtElapsedMs &&
                        (state.fetchedAtElapsedMs == null ||
                            nowElapsed - state.fetchedAtElapsedMs >= maxOf(LIVE_BUS_REFRESH_INTERVAL_MS, pollIntervalMs())))
                }.associateWith { Any() }
                busesDue.forEach { (routeId, request) ->
                    busFeedRefreshByRoute[routeId] =
                        (busFeedRefreshByRoute[routeId] ?: BusFeedRefresh()).copy(request = request)
                }
                stopsDue to busesDue
            }
        }
        if (wantsStops) {
            fetchInBackground(
                trip,
                fetch = { fetchStopFeed(trip, nowElapsed) },
                abandon = { retryAtElapsedMs ->
                    liveStopFetchInFlight = false
                    liveStopBackoffUntilMs = retryAtElapsedMs
                },
            )
        }
        busRouteIdsDue.forEach { (routeId, request) ->
            fetchInBackground(
                trip,
                fetch = { fetchBusFeed(trip, routeId, request) },
                abandon = { retryAtElapsedMs ->
                    busFeedRefreshByRoute[routeId]?.takeIf { it.request === request }?.let {
                        busFeedRefreshByRoute[routeId] =
                            it.copy(request = null, retryAtElapsedMs = retryAtElapsedMs)
                    }
                },
            )
        }
    }

    /**
     * Runs [fetch] for [trip] on a fetch thread. Should it never run, or fail
     * in a way it does not itself account for, [abandon] — under refreshLock —
     * marks its feed as no longer being fetched and as not to be asked for
     * again before the time it is given: something that failed once in an
     * unforeseen way would otherwise be asked for on every refresh.
     *
     * Only for the trip the request was made for. A feed's bookkeeping passes
     * to the next trip when the trip is replaced, and by then says that trip's
     * own request is out.
     */
    private fun fetchInBackground(trip: TrackedTrip, fetch: () -> Unit, abandon: (retryAtElapsedMs: Long) -> Unit) {
        val abandonForTrip = {
            applyToTrip(trip) {
                synchronized(refreshLock) { abandon(SystemClock.elapsedRealtime() + LIVE_FETCH_BACKOFF_MS) }
            }
        }
        feedFetchesInFlight.incrementAndGet()
        val submitted = runCatching {
            feedExecutor.execute {
                try {
                    if (runCatching(fetch).isFailure) {
                        abandonForTrip()
                    }
                } finally {
                    feedFetchesInFlight.decrementAndGet()
                }
            }
        }.isSuccess
        if (!submitted) {
            // Executor already shut down (service destroyed mid-refresh).
            feedFetchesInFlight.decrementAndGet()
            abandonForTrip()
        }
    }

    /**
     * Fetches the stop feed for [trip] and applies it. What was fetched for a
     * trip since replaced is dropped, and its bookkeeping left alone: that
     * belongs to the new trip now.
     */
    private fun fetchStopFeed(trip: TrackedTrip, requestedAtElapsedMs: Long) {
        val session = trip.session
        val liveStops = fetchLiveStopMapFromBackend(session)
        val applied = applyToTrip(trip) {
            synchronized(refreshLock) { liveStopFetchInFlight = false }
            // The same detector can receive a newer foreground update while
            // this request is out. Discard its stop data and back-off only;
            // the independently fetched vehicle positions remain useful.
            if (stopFeedRevision != trip.stopFeedRevision) {
                return@applyToTrip
            }
            // familyRealtime folds a failed request into an empty map, and a
            // route with stops to look up that answers with nothing is a
            // failure rather than an empty feed — so back off rather than
            // spend the shared rate limit on retries.
            if (liveStops.isEmpty()) {
                synchronized(refreshLock) {
                    liveStopBackoffUntilMs = requestedAtElapsedMs + LIVE_FETCH_BACKOFF_MS
                }
            } else {
                synchronized(refreshLock) {
                    cachedLiveRouteIds = session.realtimeRouteIds
                    cachedLivePathId = session.pathId
                    cachedLiveFetchedAtMs = requestedAtElapsedMs
                    cachedLiveStops = liveStops
                }
                noteStopObservationsTaken(liveStops)
                feedBoardingEta(trip.detector, session, liveStops, fromTheApp = false)
            }
        }
        if (applied) {
            publishRideSoon(trip)
        }
    }

    /**
     * Fetches the vehicles of [routeId] for [trip] and hands them to its
     * detector, unless the trip has been replaced meanwhile.
     *
     * Each route's vehicles go to the detector as they arrive. A plate can
     * occur in more than one endpoint and is still one bus: the detector keeps
     * a vehicle's reports in the order they were made, and drops one no newer
     * than the last, so which endpoint answered first decides nothing.
     *
     * [request] is what [requestLiveData] marked the route's feed with when
     * it asked. The answer is used only while that mark stands.
     */
    private fun fetchBusFeed(trip: TrackedTrip, routeId: String, request: Any) {
        val reports = fetchBusReportsFromBackend(trip.session, routeId)
        var used = false
        applyToTrip(trip) {
            // A confirmed ride survives family updates, but an endpoint
            // removed from its family must not publish an in-flight result —
            // nor, put back since and asked for again, answer for the request
            // now out: that would free the feed to be asked for a third time,
            // or leave the newer request's route backing off for this one's
            // failure.
            used = synchronized(refreshLock) {
                if (busFeedRefreshByRoute[routeId]?.request !== request) {
                    return@synchronized false
                }
                val receivedAt = SystemClock.elapsedRealtime()
                busFeedRefreshByRoute[routeId] = if (reports == null) {
                    BusFeedRefresh(retryAtElapsedMs = receivedAt + LIVE_FETCH_BACKOFF_MS)
                } else {
                    BusFeedRefresh(fetchedAtElapsedMs = receivedAt)
                }
                true
            }
            if (used) {
                reports?.let(trip.detector::onBusReports)
            }
        }
        if (used && reports != null) {
            publishRideSoon(trip)
        }
    }

    /**
     * Tells the detector what the stop feed now says of the boarding stop.
     *
     * Each observation the backend made is told once. The detector reads a
     * departure from the order things were observed in, and the same
     * observation over again — the backend answering from its cache, the route
     * screen sending what it already sent, or what it kept from before its
     * refreshes began to fail — is not the stop having stayed as it was, nor,
     * followed by something older, the estimate having rolled over.
     *
     * What the route screen sends must say when it was observed and be recent:
     * a stop it has no data for comes as a placeholder, and a null estimate
     * there is not an estimate that has vanished. A response just fetched from
     * the backend is trusted to be current even unstamped.
     *
     * A stop the routes of a family share has an observation from each, made
     * at different moments. Each is news, or not, by itself; the detector is
     * told when any is, and is given the others as they last stood — for as
     * long as that was recent — marked as nothing new. That goes for all a
     * route says of the stop: its estimate, its flagging a bus as arriving,
     * and the buses it lists.
     *
     * An observation that has stood too long is let go of, and stays one
     * already told: fetched again, it is not news.
     */
    private fun feedBoardingEta(
        target: TripRideDetector,
        session: TrackingSession,
        liveStops: Map<Int, LiveStopState>,
        fromTheApp: Boolean,
    ) {
        val boardingStopId = session.boardingStopId ?: return
        val liveStop = liveStops[boardingStopId] ?: return
        val now = System.currentTimeMillis()
        val told = boardingStopObservations
        val toldAtMs = boardingStopObservationsToldAtMs
        val news = liveStop.observations.filter { observation ->
            val atMs = observation.atMs
            if (atMs == null) {
                !fromTheApp
            } else {
                atMs > (toldAtMs[observation.source] ?: 0L) && (!fromTheApp || observation.wasMadeRecently(now))
            }
        }
        if (news.isEmpty()) {
            return
        }
        news.forEach { observation ->
            told[observation.source] = observation
            observation.atMs?.let { toldAtMs[observation.source] = it }
        }
        told.values.retainAll { it in news || it.wasMadeRecently(now) }
        val sourcesObservedNow = news.map { it.source }.toSet()
        // With no estimate for the stop, the first bus's own stands for it.
        val firstBus = liveStop.etaEntries.firstOrNull { !it.listedOnly }?.observedSeconds
            .takeIf { liveStop.observations.size == 1 }
        val estimates = told.values.map { observation ->
            StopEstimate(
                source = observation.source,
                seconds = observation.seconds ?: firstBus.takeIf { observation in news },
                observedNow = observation in news,
                arriving = observation.arriving,
            )
        }
        // The detector is told what the feed says of each bus, and decides for
        // itself which of them that places at the stop. Being listed for the
        // stop — on an ETA entry, or in `buses` — is a bus on its way to it,
        // possibly a quarter of an hour out. And what is said of a bus by
        // routes none of which was observed again is what was said before.
        val buses = liveStop.etaEntries.map { entry ->
            StopFeedBus(
                vehicleId = normalizeVehicleId(entry.vehicleId),
                etaSeconds = entry.observedSeconds.takeUnless { entry.listedOnly },
                arriving = entry.isArriving,
                observedNow = entry.sources.any(sourcesObservedNow::contains),
            )
        } + liveStop.vehicleIds
            .mapNotNull(::normalizeVehicleId)
            .filter { id -> liveStop.etaEntries.none { normalizeVehicleId(it.vehicleId) == id } }
            .map { StopFeedBus(vehicleId = it, etaSeconds = null) }
        synchronized(detectorLock) {
            target.onBoardingStopFeed(estimates = estimates, nowMs = now, buses = buses)
        }
    }

    private fun refreshRideSnapshot(nowMs: Long) {
        synchronized(detectorLock) {
            latestRide = detector?.snapshot(nowMs) ?: RideSnapshot()
        }
    }

    /**
     * Lets [trip]'s detector look again and returns what it now makes of the
     * ride; null when the trip has been replaced.
     */
    private fun advanceRide(trip: TrackedTrip, nowMs: Long): RideSnapshot? = synchronized(detectorLock) {
        if (detector !== trip.detector) {
            return null
        }
        trip.detector.snapshot(nowMs).also { latestRide = it }
    }

    private fun currentRideSnapshot(): RideSnapshot = synchronized(detectorLock) { latestRide }

    /**
     * Builds the notification from the detector's view of the trip plus the
     * live stop feed. The detector owns every "where is the user in the trip"
     * decision; this only renders it.
     */
    private fun buildSnapshot(
        session: TrackingSession,
        location: Location?,
        ride: RideSnapshot,
    ): TrackingSnapshot {
        val liveStops = fetchLiveStopMap(session)
        if (this.session !== session) return buildStartupSnapshot(session)
        // A missing fix is not an early exit: the detector can still raise the
        // boarding question without any location at all, and the notification
        // is built from what it knows rather than from a nearest-stop guess.
        val nearestIndex = location?.let { findNearestStopIndex(session.stops, it) } ?: -1
        val nearestStop = session.stops.getOrNull(nearestIndex)
        val nearestLiveStop = nearestStop?.let { liveStops[it.stopId] }
        val nearestEtaText = displayEtaText(nearestLiveStop)
        val nearestStopDistanceMeters = if (location != null && nearestStop != null) {
            distanceMeters(location.latitude, location.longitude, nearestStop.lat, nearestStop.lon)
        } else {
            null
        }
        val destinationIndex = session.destinationStopId
            ?.let { id -> session.stops.indexOfFirst { it.stopId == id } }
            ?.takeIf { it >= 0 }
            ?: -1
        val destinationStop = session.stops.getOrNull(destinationIndex)
        val boardingIndex = ride.boardingStopIndex.takeIf { it >= 0 }
            ?: session.boardingStopId
                ?.let { id -> session.stops.indexOfFirst { it.stopId == id } }
                ?.takeIf { it >= 0 }
            ?: -1
        val boardingStop = session.stops.getOrNull(boardingIndex)

        val boardingLiveStop = boardingStop?.let { liveStops[it.stopId] }
        // Prefer the vehicle the detector is following; fall back to whatever
        // the stop-level feed says so the countdown still works where the ETA
        // entries carry no plate (雙北).
        val boardingVehicleId = ride.nextBusVehicleId
        val boardingEtaText = displayEtaText(boardingLiveStop, boardingVehicleId)
        val boardingEtaSeconds = resolveEtaSeconds(boardingLiveStop, boardingVehicleId)
        val boardingEtaShort = displayShortEtaText(boardingLiveStop, boardingVehicleId)
        val busStopsUntilBoarding = ride.busStopsUntilBoarding

        if (ride.hasBoarded && destinationStop == null) {
            // On board with nowhere to get off yet. This comes before every
            // waiting branch — including the one for a trip with neither end
            // chosen — because a confirmed ride has to be reported as one:
            // that is what makes the destination-setup prompt fire.
            val travelIndex = ride.progressStopIndex.takeIf { it >= 0 }
                ?: ride.nearestStopIndexOnBoard(liveStops, session.stops)
                ?: nearestIndex
            val currentStop = session.stops.getOrNull(travelIndex)
            return TrackingSnapshot(
                title = session.routeName,
                content = if (currentStop != null) {
                    "已上車 · 最近站牌 ${currentStop.stopName}"
                } else {
                    "已上車 · 追蹤中"
                },
                subText = buildOnboardTripSubText(
                    currentStop?.stopName ?: session.pathName.ifBlank { "乘車中" },
                ),
                progressMax = null,
                progressValue = null,
                shortCriticalText = null,
                hasBoarded = true,
                boardingName = boardingStop?.stopName,
                boardingVehicleId = ride.trackedVehicleId ?: boardingVehicleId,
                nearestStopDistanceMeters = nearestStopDistanceMeters,
            )
        }

        if (boardingStop == null && destinationStop == null) {
            // Neither end of the trip is known: just report the nearest stop.
            return TrackingSnapshot(
                title = session.routeName,
                content = if (nearestStop != null) {
                    "${nearestStop.stopName} · $nearestEtaText"
                } else {
                    session.pathName.ifBlank { "乘車提醒進行中" }
                },
                subText = if (nearestStop != null) {
                    buildNearestStatusText(session, nearestStop, nearestEtaText, busStopsUntilBoarding)
                } else {
                    session.pathName.ifBlank { "背景乘車提醒進行中" }
                },
                progressMax = null,
                progressValue = null,
                shortCriticalText = buildShortCriticalText(
                    busStopsUntilBoarding,
                    displayShortEtaText(nearestLiveStop),
                ),
                nearestStopDistanceMeters = nearestStopDistanceMeters,
            )
        }

        if (destinationStop == null || !ride.hasBoarded) {
            val waitingStop = boardingStop ?: nearestStop
            if (waitingStop == null) {
                return TrackingSnapshot(
                    title = session.routeName,
                    content = "等待目前位置...",
                    subText = session.pathName.ifBlank { "背景乘車提醒進行中" },
                    progressMax = null,
                    progressValue = null,
                    shortCriticalText = "定位中",
                )
            }
            val boardingPointCount = boardingIndex.takeIf { it >= 0 }?.plus(1) ?: 1
            // Where the approaching bus is comes from its reported position,
            // through the detector. Which stops' entries name it does not say:
            // it is named at every stop it has yet to reach.
            val busPoint = busStopsUntilBoarding
                ?.let { (boardingPointCount - it).coerceIn(0, boardingPointCount) }
                ?: 0
            return TrackingSnapshot(
                title = if (destinationStop == null) {
                    session.routeName
                } else {
                    "${session.routeName} · ${waitingStop.stopName}"
                },
                content = buildWaitingTripContent(
                    stopName = waitingStop.stopName,
                    etaText = if (destinationStop == null) {
                        displayEtaText(liveStops[waitingStop.stopId])
                    } else {
                        boardingEtaText
                    },
                    hasDestination = destinationStop != null,
                ),
                subText = if (destinationStop == null) {
                    buildNearestStatusText(
                        session = session,
                        nearestStop = waitingStop,
                        nearestEtaText = displayEtaText(liveStops[waitingStop.stopId]),
                        busStopsAway = busStopsUntilBoarding,
                    )
                } else {
                    buildWaitingBoardingText(
                        session = session,
                        boardingStop = waitingStop,
                        destinationStop = destinationStop,
                        busStopsUntilBoarding = busStopsUntilBoarding,
                    )
                },
                progressMax = toProgressMax(boardingPointCount),
                progressValue = toProgressValue(busPoint, boardingPointCount),
                shortCriticalText = buildShortCriticalText(
                    busStopsUntilBoarding,
                    if (destinationStop == null) {
                        displayShortEtaText(liveStops[waitingStop.stopId])
                    } else {
                        boardingEtaShort
                    },
                ),
                hasBoarded = false,
                boardingName = waitingStop.stopName,
                boardingEtaText = boardingEtaText,
                boardingEtaSeconds = boardingEtaSeconds,
                boardingStopsAway = busStopsUntilBoarding,
                boardingDistanceMeters = ride.boardingStopDistanceMeters,
                boardingVehicleId = boardingVehicleId,
                boardingVehiclePassedStop = false,
                boardingQuestionId = ride.boardingCheckId.takeIf { ride.boardingPromptDue && it != 0L },
                destinationName = destinationStop?.stopName,
                nearestStopDistanceMeters = nearestStopDistanceMeters,
            )
        }

        // On board: progress comes from the user's own position, falling back to
        // the vehicle they are riding when the phone stops reporting.
        val travelIndex = ride.progressStopIndex.takeIf { it >= 0 }
            ?: ride.nearestStopIndexOnBoard(liveStops, session.stops)
            ?: nearestIndex
        val journeyStartIndex = boardingIndex.coerceAtLeast(0).coerceAtMost(destinationIndex)
        val journeyPointCount = (destinationIndex - journeyStartIndex + 1).coerceAtLeast(1)
        val currentProgressPoint = if (travelIndex >= 0) {
            (travelIndex.coerceAtLeast(journeyStartIndex) - journeyStartIndex) + 1
        } else {
            1
        }.coerceIn(1, journeyPointCount)
        val destinationLive = liveStops[destinationStop.stopId]
        val destinationEtaText = displayEtaText(
            destinationLive,
            ride.trackedVehicleId,
            fallbackToAnyVehicle = ride.trackedVehicleId == null,
        )
        val destinationEtaShort = displayShortEtaText(
            destinationLive,
            ride.trackedVehicleId,
            fallbackToAnyVehicle = ride.trackedVehicleId == null,
        )
        val remainingStops = ride.remainingStops ?: (destinationIndex - journeyStartIndex)
            .coerceAtLeast(0)

        val onBoard = TrackingSnapshot(
            title = "${session.routeName} · ${destinationStop.stopName}",
            content = when {
                remainingStops == 0 -> "已接近 ${destinationStop.stopName}"
                else -> "距離 ${destinationStop.stopName} 還有 $remainingStops 站 · $destinationEtaText"
            },
            subText = buildOnboardTripSubText(
                nearestStop?.stopName ?: destinationStop.stopName,
            ),
            progressMax = toProgressMax(journeyPointCount),
            progressValue = toProgressValue(currentProgressPoint, journeyPointCount),
            shortCriticalText = buildShortCriticalText(remainingStops, destinationEtaShort),
            hasBoarded = true,
            destinationName = destinationStop.stopName,
            remainingStops = remainingStops,
            measuredRemainingStops = ride.remainingStops,
            destinationDistanceMeters = ride.destinationDistanceMeters,
            boardingName = boardingStop?.stopName,
            boardingVehicleId = ride.trackedVehicleId ?: boardingVehicleId,
            passedDestinationByStops = ride.passedDestinationByStops,
            nearestStopDistanceMeters = nearestStopDistanceMeters,
            hasRouteValidProgress = ride.hasRouteValidProgress,
            ridingOnPastDestination = ride.ridingOnPastDestination,
            carriedPastDestination = ride.carriedPastDestination,
            alighted = ride.alightingEvidence != null,
            canTellAlighting = ride.canTellAlighting,
        )
        // Once the rider has been told, the notification kept up to remind
        // them says what they were told, not that the stop is near.
        if (overshootConfirmedAtMs == 0L) {
            return onBoard
        }
        return onBoard.copy(
            content = overshootText(destinationStop.stopName, onBoard.stopsPastDestination),
            shortCriticalText = "坐過站",
        )
    }

    /**
     * Last resort for on-board progress when the rider's own fixes and the
     * vehicle's positions are both gone: the stop the stop feed has the tracked
     * vehicle at. Null when it has it at none — which is most of the time, and
     * then where the ride has got to is not known.
     */
    private fun RideSnapshot.nearestStopIndexOnBoard(
        liveStops: Map<Int, LiveStopState>,
        stops: List<TrackingStop>,
    ): Int? {
        val vehicleId = trackedVehicleId ?: return null
        return findStopTheFeedHasVehicleAt(stops, liveStops, vehicleId)
    }

    private fun findNearestStopIndex(
        stops: List<TrackingStop>,
        location: Location,
    ): Int {
        return stops.indices.minByOrNull { index ->
            val stop = stops[index]
            distanceMeters(
                location.latitude,
                location.longitude,
                stop.lat,
                stop.lon,
            )
        } ?: -1
    }

    private fun buildNearestStatusText(
        session: TrackingSession,
        nearestStop: TrackingStop,
        nearestEtaText: String,
        busStopsAway: Int?,
    ): String {
        val parts = mutableListOf<String>()
        if (session.pathName.isNotBlank()) {
            parts += session.pathName
        }
        parts += "最近站牌 ${nearestStop.stopName}"
        if (nearestEtaText != "--") {
            parts += nearestEtaText
        }
        buildBusDistanceSummary(busStopsAway)?.let(parts::add)
        return parts.joinToString(" · ")
    }

    private fun buildWaitingBoardingText(
        session: TrackingSession,
        boardingStop: TrackingStop,
        destinationStop: TrackingStop,
        busStopsUntilBoarding: Int?,
    ): String {
        val parts = mutableListOf<String>()
        if (session.pathName.isNotBlank()) {
            parts += session.pathName
        }
        parts += "尚未上車"
        parts += "上車站 ${boardingStop.stopName}"
        parts += "目的地 ${destinationStop.stopName}"
        buildBusDistanceSummary(busStopsUntilBoarding)?.let(parts::add)
        return parts.joinToString(" · ")
    }

    private fun buildBusDistanceSummary(stopsAway: Int?): String? {
        return when (stopsAway) {
            null -> null
            0 -> "公車即將進站"
            else -> "公車還有 $stopsAway 站"
        }
    }

    private fun displayEtaText(
        liveStopState: LiveStopState?,
        preferredVehicleId: String? = null,
        fallbackToAnyVehicle: Boolean = true,
    ): String {
        val selectedEta = findEtaForVehicle(liveStopState, preferredVehicleId)
        return composeEtaText(
            seconds = selectedEta?.seconds ?: if (fallbackToAnyVehicle) liveStopState?.seconds else null,
            message = selectedEta?.message ?: if (fallbackToAnyVehicle) liveStopState?.message else null,
        )
    }

    private fun displayShortEtaText(
        liveStopState: LiveStopState?,
        preferredVehicleId: String? = null,
        fallbackToAnyVehicle: Boolean = true,
    ): String {
        val selectedEta = findEtaForVehicle(liveStopState, preferredVehicleId)
        return composeShortEtaText(
            seconds = selectedEta?.seconds ?: if (fallbackToAnyVehicle) liveStopState?.seconds else null,
            message = selectedEta?.message ?: if (fallbackToAnyVehicle) liveStopState?.message else null,
        )
    }

    private fun findEtaForVehicle(
        stopState: LiveStopState?,
        preferredVehicleId: String?,
    ): LiveEtaEntry? {
        val normalizedVehicleId = normalizeVehicleId(preferredVehicleId) ?: return null
        return stopState?.etaEntries?.firstOrNull { etaEntry ->
            normalizeVehicleId(etaEntry.vehicleId) == normalizedVehicleId
        }
    }

    private fun normalizeVehicleId(vehicleId: String?): String? {
        val cleaned = vehicleId
            ?.trim()
            ?.replace(" ", "")
            .orEmpty()
        if (cleaned.isEmpty()) {
            return null
        }
        return cleaned.uppercase()
    }

    private fun resolveEtaSeconds(
        stopState: LiveStopState?,
        preferredVehicleId: String? = null,
    ): Int? {
        val selectedEta = findEtaForVehicle(stopState, preferredVehicleId)
        return selectedEta?.seconds ?: stopState?.seconds
    }

    private fun composeEtaText(seconds: Int?, message: String?): String {
        val trimmedMessage = message?.trim().orEmpty()
        if (trimmedMessage.isNotEmpty()) {
            return when {
                trimmedMessage.contains("進站") || trimmedMessage.contains("到站") -> "進站中"
                trimmedMessage.contains("即將") -> "即將進站"
                trimmedMessage.contains("未發車") -> "未發車"
                trimmedMessage.contains("末班") -> "末班已過"
                else -> trimmedMessage
            }
        }

        val etaSeconds = seconds ?: return "--"
        if (etaSeconds <= 0) {
            return "進站中"
        }
        if (etaSeconds < 60) {
            return "即將進站"
        }
        return "${etaSeconds / 60} 分"
    }

    private fun composeShortEtaText(seconds: Int?, message: String?): String {
        val trimmedMessage = message?.trim().orEmpty()
        if (trimmedMessage.isNotEmpty()) {
            return when {
                trimmedMessage.contains("進站") || trimmedMessage.contains("到站") -> "進站"
                trimmedMessage.contains("即將") -> "即將"
                trimmedMessage.contains("未發車") -> "未發"
                trimmedMessage.contains("末班") -> "末班"
                else -> trimmedMessage.take(6)
            }
        }

        val etaSeconds = seconds ?: return "--"
        if (etaSeconds <= 0) {
            return "進站"
        }
        if (etaSeconds < 60) {
            return "<1分"
        }
        return "${etaSeconds / 60}分"
    }

    private fun isImmediateEtaText(etaText: String?): Boolean {
        val value = etaText?.trim().orEmpty()
        return value.contains("進站") || value.contains("即將")
    }

    /**
     * The button that lets the user answer the boarding question by hand. It is
     * offered while waiting for the bus as well, so detection is never the only
     * way to start a trip.
     */
    private fun TrackingSnapshot.boardingActions(): String? {
        return when {
            hasBoarded -> null
            boardingName != null -> "我已上車"
            else -> null
        }
    }

    /**
     * The island sometimes shows a question where the ongoing notification
     * always offers a manual action. Bind both answers to the question in this
     * snapshot, not a potentially newer one in the detector.
     */
    private fun TrackingSnapshot.islandBoardedIntent(manual: PendingIntent): PendingIntent? =
        when {
            boardingActions() == null -> null
            boardingQuestionId != null -> createMarkBoardedPendingIntent(boardingQuestionId)
            else -> manual
        }

    /** The counterpart button, offered once a ride is being tracked. */
    private fun TrackingSnapshot.notBoardedAction(): String? {
        return if (hasBoarded) "還沒上車" else null
    }

    private fun buildTrackingNotification(snapshot: TrackingSnapshot): Notification {
        val currentSession = session ?: return buildStoppedNotification()
        return if (supportsFrameworkLiveUpdate()) {
            buildFrameworkTrackingNotification(currentSession, snapshot)
        } else {
            buildCompatTrackingNotification(currentSession, snapshot)
        }
    }

    private fun applyShortCriticalPresentation(
        builder: NotificationCompat.Builder,
        shortCriticalText: String?,
    ) {
        val trimmed = shortCriticalText?.trim().orEmpty()
        val countdownWhen = parseShortCriticalCountdownWhen(trimmed)
        if (countdownWhen != null) {
            builder
                .setShowWhen(true)
                .setWhen(countdownWhen)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
            return
        }
        builder
            .setShowWhen(false)
            .setUsesChronometer(false)
        trimmed.takeIf { it.isNotEmpty() }?.let(builder::setShortCriticalText)
    }

    private fun applyShortCriticalPresentation(
        builder: Notification.Builder,
        shortCriticalText: String?,
    ) {
        val trimmed = shortCriticalText?.trim().orEmpty()
        val countdownWhen = parseShortCriticalCountdownWhen(trimmed)
        if (countdownWhen != null) {
            builder
                .setShowWhen(true)
                .setWhen(countdownWhen)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
            return
        }
        builder
            .setShowWhen(false)
            .setUsesChronometer(false)
        trimmed.takeIf { it.isNotEmpty() }?.let(builder::setShortCriticalText)
    }

    private fun parseShortCriticalCountdownWhen(shortCriticalText: String): Long? {
        val match = SHORT_CRITICAL_COUNTDOWN_REGEX.matchEntire(shortCriticalText) ?: return null
        val minutes = match.groupValues[1].toLongOrNull() ?: return null
        val seconds = match.groupValues[2].toLongOrNull() ?: return null
        val totalMillis = (minutes * 60L + seconds) * 1_000L
        return System.currentTimeMillis() + totalMillis
    }


    private fun buildProgressPointPositions(progressMax: Int): List<Int> {
        if (progressMax <= 0) {
            return emptyList()
        }
        val pointOffset = (PROGRESS_POINT_UNIT / 2).coerceAtLeast(1)
        val lastPointPosition = (progressMax - pointOffset).coerceAtLeast(pointOffset)
        return generateSequence(pointOffset) { current ->
            (current + PROGRESS_POINT_UNIT).takeIf { it <= lastPointPosition }
        }.toList()
    }

    private fun toProgressMax(pointCount: Int): Int {
        return pointCount.coerceAtLeast(1) * PROGRESS_POINT_UNIT
    }

    private fun toProgressValue(pointIndex: Int, pointCount: Int): Int {
        return pointIndex.coerceIn(0, pointCount.coerceAtLeast(1)) * PROGRESS_POINT_UNIT
    }

    private fun buildStoppedNotification(): Notification {
        return NotificationCompat.Builder(this, TRACKING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_status_bus)
            .setContentTitle("YABus")
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
    }

    private fun buildCompatTrackingNotification(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ): Notification {
        val openRouteIntent = createOpenRoutePendingIntent(session)
        val stopIntent = createStopPendingIntent()
        val markBoardedIntent = createMarkBoardedPendingIntent()
        val notBoardedIntent = createNotBoardedPendingIntent()
        val builder = NotificationCompat.Builder(this, TRACKING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_status_bus)
            .setContentTitle(snapshot.title)
            .setContentText(snapshot.content)
            .setSubText(snapshot.subText)
            .setContentIntent(openRouteIntent)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPublicVersion(buildPublicTrackingNotification(session, snapshot))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(
                NotificationCompat.Action.Builder(
                    0,
                    "停止",
                    stopIntent,
                ).build(),
            )

        snapshot.boardingActions()?.let { action ->
            builder.addAction(
                NotificationCompat.Action.Builder(0, action, markBoardedIntent).build(),
            )
        }
        snapshot.notBoardedAction()?.let { action ->
            builder.addAction(
                NotificationCompat.Action.Builder(0, action, notBoardedIntent).build(),
            )
        }

        applyShortCriticalPresentation(builder, snapshot.shortCriticalText)

        requestPromotedOngoing(builder)
        val progressMax = snapshot.progressMax
        val progressValue = snapshot.progressValue
        if (progressMax != null && progressValue != null && progressMax > 0) {
            val clampedValue = progressValue.coerceIn(0, progressMax)
            val progressPoints = buildProgressPointPositions(progressMax)
            builder.setProgress(progressMax, clampedValue, false)
            val progressStyle = NotificationCompat.ProgressStyle()
                .setStyledByProgress(true)
                .setProgress(clampedValue)
                .setProgressTrackerIcon(
                    IconCompat.createWithResource(this, R.drawable.ic_progress_bus),
                )
                .setProgressSegments(
                    mutableListOf(
                        NotificationCompat.ProgressStyle.Segment(progressMax),
                    ),
                )
                .setProgressPoints(
                    progressPoints.mapTo(mutableListOf()) { position ->
                        NotificationCompat.ProgressStyle.Point(position)
                            .setColor(PROGRESS_POINT_COLOR)
                    },
                )
                .setProgressEndIcon(
                    IconCompat.createWithResource(this, R.drawable.ic_progress_flag),
                )
            builder.setStyle(progressStyle)
        } else {
            builder.setProgress(0, 0, false)
        }

        val notification = builder.build()
        return TripMonitorEnhancedSurfaceSupport.apply(
            context = this,
            notification = notification,
            session = session,
            snapshot = snapshot,
            contentIntent = openRouteIntent,
            stopIntent = stopIntent,
            markBoardedIntent = snapshot.islandBoardedIntent(markBoardedIntent),
            notBoardedIntent = snapshot.boardingQuestionId?.let(::createNotBoardedPendingIntent),
        )
    }

    private fun buildFrameworkTrackingNotification(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ): Notification {
        val openRouteIntent = createOpenRoutePendingIntent(session)
        val stopIntent = createStopPendingIntent()
        val markBoardedIntent = createMarkBoardedPendingIntent()
        val notBoardedIntent = createNotBoardedPendingIntent()
        val builder = Notification.Builder(this, TRACKING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_status_bus)
            .setContentTitle(snapshot.title)
            .setContentText(snapshot.content)
            .setSubText(snapshot.subText)
            .setContentIntent(openRouteIntent)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setPublicVersion(buildPublicTrackingNotification(session, snapshot))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "停止",
                    stopIntent,
                ).build(),
            )

        snapshot.boardingActions()?.let { action ->
            builder.addAction(Notification.Action.Builder(null, action, markBoardedIntent).build())
        }
        snapshot.notBoardedAction()?.let { action ->
            builder.addAction(Notification.Action.Builder(null, action, notBoardedIntent).build())
        }

        applyShortCriticalPresentation(builder, snapshot.shortCriticalText)

        requestPromotedOngoing(builder)
        val progressMax = snapshot.progressMax
        val progressValue = snapshot.progressValue
        if (progressMax != null && progressValue != null && progressMax > 0) {
            val clampedValue = progressValue.coerceIn(0, progressMax)
            val progressPoints = buildProgressPointPositions(progressMax)
            builder.setProgress(progressMax, clampedValue, false)
            val progressStyle = Notification.ProgressStyle()
                .setStyledByProgress(true)
                .setProgress(clampedValue)
                .setProgressTrackerIcon(
                    Icon.createWithResource(this, R.drawable.ic_progress_bus),
                )
                .setProgressSegments(
                    mutableListOf(
                        Notification.ProgressStyle.Segment(progressMax),
                    ),
                )
                .setProgressPoints(
                    progressPoints.mapTo(mutableListOf()) { position ->
                        Notification.ProgressStyle.Point(position)
                            .setColor(PROGRESS_POINT_COLOR)
                    },
                )
                .setProgressEndIcon(
                    Icon.createWithResource(this, R.drawable.ic_progress_flag),
                )
            builder.setStyle(progressStyle)
        }

        val notification = builder.build()
        return TripMonitorEnhancedSurfaceSupport.apply(
            context = this,
            notification = notification,
            session = session,
            snapshot = snapshot,
            contentIntent = openRouteIntent,
            stopIntent = stopIntent,
            markBoardedIntent = snapshot.islandBoardedIntent(markBoardedIntent),
            notBoardedIntent = snapshot.boardingQuestionId?.let(::createNotBoardedPendingIntent),
        )
    }

    private fun buildPublicTrackingNotification(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ): Notification {
        val notification = NotificationCompat.Builder(this, TRACKING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_status_bus)
            .setContentTitle(snapshot.title)
            .setContentText(snapshot.content)
            .setSubText(snapshot.subText)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return TripMonitorEnhancedSurfaceSupport.apply(
            context = this,
            notification = notification,
            session = session,
            snapshot = snapshot,
            contentIntent = createOpenRoutePendingIntent(session),
            stopIntent = createStopPendingIntent(),
            includeHyperIsland = false,
        )
    }

    private fun maybeSendTripAlerts(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ) {
        if (overshootConfirmedAtMs != 0L) {
            followOvershoot(session, snapshot)
            return
        }
        if (snapshot.passedDestinationByStops != null || snapshot.carriedPastDestination) {
            // Fixes can skip the destination entirely. Passing it is also an
            // arrival baseline, without restarting a countdown already running.
            if (arrivalDetectedAtMs == 0L) {
                arrivalDetectedAtMs = System.currentTimeMillis()
            }
            if (maybeConfirmOvershoot(session, snapshot)) {
                return
            }
            maybePauseAfterArrivalGrace(session, snapshot)
            return
        }
        if (snapshot.hasBoarded && snapshot.destinationName == null) {
            if (
                lastWentBackgroundAtMs > 0L &&
                System.currentTimeMillis() - lastWentBackgroundAtMs <
                    BACKGROUND_AUTO_PAUSE_GRACE_MS
            ) {
                return
            }
            maybeSendDestinationSetupPrompt(session, snapshot)
            pauseTracking(
                PAUSE_REASON_BOARDED_NO_DESTINATION,
                preserveAlertNotification = true,
            )
            return
        }
        if (!snapshot.hasBoarded) {
            if (
                tripStartedAtMs > 0L &&
                System.currentTimeMillis() - tripStartedAtMs >= WAITING_IDLE_TIMEOUT_MS
            ) {
                // Never boarded: a trip somebody forgot to turn off. Stop
                // the GPS, wake lock and polling rather than run all day.
                pauseTracking(PAUSE_REASON_WAITING_TIMEOUT)
                return
            }
            rearmBoardingAlertOnceTheQuestionLapses()
            maybeSendBoardingAlert(session, snapshot)
            maybeSendBoardingCheckPrompt(session, snapshot)
            return
        }
        cancelBoardingCheckPrompt()
        maybeSendDestinationAlert(session, snapshot)
        maybePauseAfterArrivalGrace(session, snapshot)
    }

    /**
     * The question about a bus that left, gone with no answer and no ride
     * detected — the rider stayed, or never said — leaves them waiting for
     * the next bus, which is told as the first one was: "準備上車" once it is
     * near, as after "還沒上車". Until then a rider who did get on and has not
     * been detected yet is not told to get ready for the bus behind theirs.
     */
    private fun rearmBoardingAlertOnceTheQuestionLapses() {
        val checkId = currentRideSnapshot().boardingCheckId
        if (openBoardingCheckId != 0L && checkId == 0L) {
            boardingAlertSent = false
        }
        openBoardingCheckId = checkId
    }

    private fun maybeSendBoardingAlert(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ) {
        if (boardingAlertSent) {
            return
        }
        val boardingName = snapshot.boardingName ?: return
        val destinationName = snapshot.destinationName ?: return
        val busStopsAway = snapshot.boardingStopsAway
        val shouldAlert = (busStopsAway != null && busStopsAway <= 1) ||
            isImmediateEtaText(snapshot.boardingEtaText)
        if (!shouldAlert) {
            return
        }

        boardingAlertSent = true
        boardingAlertPostedAtMs = System.currentTimeMillis()
        notificationManager.notify(
            ALERT_NOTIFICATION_ID,
            NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_status_bus)
                .setContentTitle("準備上車")
                .setContentText("$boardingName 的公車快到了")
                .setSubText(session.pathName)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setPublicVersion(
                    NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                        .setSmallIcon(R.drawable.ic_status_bus)
                        .setContentTitle("準備上車")
                        .setContentText("$boardingName 的公車快到了")
                        .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                        .build(),
                )
                .setStyle(
                    NotificationCompat.BigTextStyle().bigText(
                        "$boardingName 的公車快到了，請準備上車。上車後會繼續提醒你前往 $destinationName。",
                    ),
                )
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setAutoCancel(true)
                .setContentIntent(createOpenRoutePendingIntent(session))
                .build(),
        )
    }

    private fun maybeSendBoardingCheckPrompt(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ) {
        val ride = currentRideSnapshot()
        if (ride.boardingCheckId == 0L || (!ride.boardingPromptDue && snapshot.hasBoarded)) {
            // The question was answered, retired or overtaken by a detection.
            cancelBoardingCheckPrompt()
            return
        }
        // An answer counts only for the question pending when it arrives. So
        // when another bus leaves and the rider is to be asked afresh, a
        // question still on screen from before is given the new one's buttons
        // at once, quietly, rather than left up with buttons that do nothing
        // until the new one falls due; it then alerts when it does.
        val alerts = ride.boardingPromptDue && boardingCheckAlertedId != ride.boardingCheckId
        if (!alerts) {
            if (boardingCheckNotificationId == 0L) return
            if (boardingCheckNotificationId == ride.boardingCheckId) {
                if (boardingCheckSetupId == session.tripSessionId) return
                // The same detector can keep the question across a fresh setup.
                // Retarget only a visible prompt, silently; don't revive a dismissed one.
                if (notificationManager.activeNotifications.none { it.id == BOARDING_CHECK_NOTIFICATION_ID }) {
                    boardingCheckNotificationId = 0L
                    return
                }
            }
        }
        val boardingName = snapshot.boardingName ?: return

        boardingCheckNotificationId = ride.boardingCheckId
        boardingCheckSetupId = session.tripSessionId
        if (alerts) {
            boardingCheckAlertedId = ride.boardingCheckId
            // A bus that left after the reminder went up may be the one it
            // announced, so the reminder no longer applies. One posted after
            // every bus asked about had left is about a later bus, still on
            // its way, and stays.
            if (boardingAlertPostedAtMs != 0L &&
                ride.boardingCheckLastDepartureMs > boardingAlertPostedAtMs
            ) {
                notificationManager.cancel(ALERT_NOTIFICATION_ID)
                boardingAlertPostedAtMs = 0L
            }
        }
        notificationManager.notify(
            BOARDING_CHECK_NOTIFICATION_ID,
            NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_status_bus)
                .setContentTitle("你有上車嗎？")
                .setContentText("$boardingName 的公車剛剛離站了。")
                .setSubText(session.pathName)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setAutoCancel(true)
                .setOnlyAlertOnce(!alerts)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(createOpenRoutePendingIntent(session))
                .addAction(
                    NotificationCompat.Action.Builder(
                        0,
                        "我已上車",
                        createMarkBoardedPendingIntent(ride.boardingCheckId),
                    ).build(),
                )
                .addAction(
                    NotificationCompat.Action.Builder(
                        0,
                        "還沒上車",
                        createNotBoardedPendingIntent(ride.boardingCheckId),
                    ).build(),
                )
                .build(),
        )
    }

    private fun cancelBoardingCheckPrompt() {
        boardingCheckNotificationId = 0L
        boardingCheckSetupId = null
        boardingCheckAlertedId = 0L
        notificationManager.cancel(BOARDING_CHECK_NOTIFICATION_ID)
    }

    private fun maybeSendDestinationSetupPrompt(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ) {
        if (destinationSetupPromptSent) {
            return
        }
        destinationSetupPromptSent = true
        val boardingName = snapshot.boardingName
        val contentText = if (boardingName.isNullOrBlank()) {
            "已偵測到可能上車，要設定下車站嗎？"
        } else {
            "已偵測在 $boardingName 上車，要設定下車站嗎？"
        }
        notificationManager.notify(
            ALERT_NOTIFICATION_ID,
            NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_status_bus)
                .setContentTitle("已偵測上車")
                .setContentText(contentText)
                .setSubText(session.pathName)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setAutoCancel(true)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(createOpenRoutePendingIntent(session))
                .build(),
        )
    }

    /**
     * Two heads-up alerts. "Stops remaining" counts the destination itself, so
     * one remaining means the next stop is the user's — that, rather than a
     * fixed distance, is what should prompt them to get ready, because a
     * long segment can easily run past a couple of hundred metres.
     */
    private fun maybeSendDestinationAlert(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ) {
        val destinationName = snapshot.destinationName ?: return
        val remainingStops = snapshot.remainingStops ?: return
        val distanceMeters = snapshot.destinationDistanceMeters ?: return
        val now = System.currentTimeMillis()
        val nextStopIsDestination = remainingStops <= 1

        if (remainingStops <= 2 && destinationAlertStage < 1) {
            destinationAlertStage = 1
            notificationManager.notify(
                ALERT_NOTIFICATION_ID,
                NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                    .setSmallIcon(R.drawable.ic_status_bus)
                    .setContentTitle("${session.routeName} 快到了")
                    .setContentText("$destinationName 還有 $remainingStops 站")
                    .setSubText(session.pathName)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setPublicVersion(
                        NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                            .setSmallIcon(R.drawable.ic_status_bus)
                            .setContentTitle("${session.routeName} 快到了")
                            .setContentText("$destinationName 還有 $remainingStops 站")
                            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                            .build(),
                    )
                    .setStyle(
                        NotificationCompat.BigTextStyle().bigText(
                            "$destinationName 大約還有 $remainingStops 站，請留意站序，準備下車。",
                        ),
                    )
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setCategory(NotificationCompat.CATEGORY_REMINDER)
                    .setAutoCancel(true)
                    .setContentIntent(createOpenRoutePendingIntent(session))
                    .build(),
            )
        }

        if ((nextStopIsDestination || distanceMeters <= DESTINATION_ARRIVED_DISTANCE_METERS) &&
            destinationAlertStage < 2
        ) {
            destinationAlertStage = 2
            notificationManager.notify(
                ALERT_NOTIFICATION_ID,
                NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                    .setSmallIcon(R.drawable.ic_status_bus)
                    .setContentTitle("準備下車")
                    .setContentText("你已接近 $destinationName")
                    .setSubText(session.pathName)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setPublicVersion(
                        NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                            .setSmallIcon(R.drawable.ic_status_bus)
                            .setContentTitle("準備下車")
                            .setContentText("你已接近 $destinationName")
                            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                            .build(),
                    )
                    .setStyle(
                        NotificationCompat.BigTextStyle().bigText(
                            "你已接近 $destinationName，請準備下車。",
                        ),
                    )
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setCategory(NotificationCompat.CATEGORY_ALARM)
                    .setAutoCancel(true)
                    .setContentIntent(createOpenRoutePendingIntent(session))
                    .build(),
            )
        }

        // Arrival — not "the next stop is yours" — is what starts the countdown
        // to the auto-pause and the overshoot check.
        if (arrivalDetectedAtMs == 0L &&
            (remainingStops == 0 || distanceMeters <= DESTINATION_ARRIVED_DISTANCE_METERS)
        ) {
            arrivalDetectedAtMs = now
        }
    }

    /**
     * Whether the rider has now ridden past their destination, sure enough
     * to tell them; they are told, the first time, if so.
     */
    private fun maybeConfirmOvershoot(
        session: TrackingSession,
        snapshot: TrackingSnapshot,
    ): Boolean {
        if (arrivalDetectedAtMs == 0L) {
            return false
        }
        val now = System.currentTimeMillis()
        val sinceArrivalMs = now - arrivalDetectedAtMs
        if (sinceArrivalMs < OVERSHOOT_CONFIRM_DELAY_MS) {
            return false
        }
        if (snapshot.destinationName == null) {
            return false
        }
        val passedByStops = snapshot.passedDestinationByStops
        val destinationDistanceMeters = snapshot.destinationDistanceMeters ?: return false
        if (destinationDistanceMeters <= DESTINATION_OVERSHOOT_DISTANCE_METERS) {
            return false
        }
        // Reaching a later stop is checked against being near one, which a
        // fix on another road is not. Being carried on past the destination
        // is judged from fixes on the route, wherever between stops it is.
        //
        // Held open past the minute after arrival, a trip can see a rider
        // who got off walk on as far as the next stop; then reaching it
        // counts only at a vehicle's pace. Without fixes to tell walking by,
        // nothing holds the trip open that long.
        val passedAStop = passedByStops != null && snapshot.hasRouteValidProgress &&
            (
                sinceArrivalMs < ARRIVAL_AUTO_PAUSE_DELAY_MS ||
                    !snapshot.canTellAlighting ||
                    snapshot.ridingOnPastDestination
                )
        if (!passedAStop && !snapshot.carriedPastDestination) {
            return false
        }

        overshootConfirmedAtMs = now
        overshootAlertToken = "$tripId:$now"
        overshootSeenInApp = appInForeground
        publishTripPresence(tripPresenceOf(session, snapshot, overshot = true))
        postOvershootAlert(session, snapshot, now)
        return true
    }

    /**
     * Keeps on at a rider who has been told they rode past their destination.
     *
     * Ending the trip with the one alert, as the monitor used to, left a
     * rider who missed it — the phone in a pocket, the bus loud — riding on
     * with nothing more said, and their Discord presence gone. So the trip is
     * kept up: the alert comes again every [OVERSHOOT_REMINDER_INTERVAL_MS],
     * up to [OVERSHOOT_MAX_ALERTS] times in all, for as long as the app stays
     * out of sight (in front of them, it has been seen); and presence asks
     * friends to tell them.
     *
     * Then it ends, so that it neither nags nor runs the GPS on: as arrived,
     * when the rider is back at their destination; as overshot, when they
     * get off, or [OVERSHOOT_MAX_FOLLOW_MS] on. The alert is left up then,
     * as it was when the trip ended with it: it may not have been seen, and
     * one fix thrown wide can put the rider back at the stop. Saying they
     * know (the alert's "我知道了", or dismissing it), choosing another
     * destination, "還沒上車" and stopping the trip end it where those are
     * handled.
     */
    private fun followOvershoot(session: TrackingSession, snapshot: TrackingSnapshot) {
        val now = System.currentTimeMillis()
        when {
            isBackAtDestination(snapshot) ->
                pauseTracking(PAUSE_REASON_ARRIVED, preserveAlertNotification = true)
            snapshot.alighted || now - overshootConfirmedAtMs >= OVERSHOOT_MAX_FOLLOW_MS ->
                pauseTracking(PAUSE_REASON_OVERSHOT, preserveAlertNotification = true)
            else -> maybeRemindOfOvershoot(session, snapshot, now)
        }
    }

    /**
     * Back within the distance the overshoot was told from, short of the
     * next stop: walked back, or come back on a bus the other way.
     */
    private fun isBackAtDestination(snapshot: TrackingSnapshot): Boolean {
        val distanceMeters = snapshot.destinationDistanceMeters ?: return false
        return snapshot.passedDestinationByStops == null &&
            distanceMeters <= DESTINATION_OVERSHOOT_DISTANCE_METERS
    }

    private fun maybeRemindOfOvershoot(session: TrackingSession, snapshot: TrackingSnapshot, nowMs: Long) {
        if (overshootSeenInApp ||
            overshootAlertsPosted >= OVERSHOOT_MAX_ALERTS ||
            nowMs - lastOvershootAlertAtMs < OVERSHOOT_REMINDER_INTERVAL_MS
        ) {
            return
        }
        postOvershootAlert(session, snapshot, nowMs)
    }

    /**
     * Alerts the rider, again each time, that they rode past their
     * destination — by as many stops as are now known. Saying they know, or
     * dismissing it, ends the trip.
     */
    private fun postOvershootAlert(session: TrackingSession, snapshot: TrackingSnapshot, nowMs: Long) {
        val destinationName = snapshot.destinationName ?: return
        val token = overshootAlertToken ?: return
        overshootAlertsPosted++
        lastOvershootAlertAtMs = nowMs
        val acknowledge = createAcknowledgeOvershootPendingIntent(token)
        notificationManager.notify(
            ALERT_NOTIFICATION_ID,
            NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_status_bus)
                .addExtras(Bundle().apply {
                    putBoolean(EXTRA_OVERSHOOT_ALERT, true)
                    putString(EXTRA_OVERSHOOT_TOKEN, token)
                })
                .setContentTitle("可能坐過站了")
                .setContentText("你" + overshootText(destinationName, snapshot.stopsPastDestination))
                .setSubText(session.pathName)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                // Each reminder is to be heard, not just to update the text.
                .setOnlyAlertOnce(false)
                .setAutoCancel(true)
                .setContentIntent(createOpenRoutePendingIntent(session))
                .setDeleteIntent(acknowledge)
                .addAction(NotificationCompat.Action.Builder(0, "我知道了", acknowledge).build())
                .build(),
        )
    }

    private fun hasPostedOvershootAlert(): Boolean = notificationManager.activeNotifications.any {
        it.id == ALERT_NOTIFICATION_ID && it.notification.extras.getBoolean(EXTRA_OVERSHOOT_ALERT)
    }

    /**
     * Ends the overshoot, if there is one, and with [withdrawAlert] takes its
     * alert away: once the ride it was about is no longer one past its
     * destination.
     */
    private fun forgetOvershoot(withdrawAlert: Boolean) {
        if (withdrawAlert && overshootConfirmedAtMs != 0L) {
            notificationManager.cancel(ALERT_NOTIFICATION_ID)
        }
        overshootConfirmedAtMs = 0L
        overshootAlertToken = null
        overshootAlertsPosted = 0
        lastOvershootAlertAtMs = 0L
        overshootSeenInApp = false
    }

    private fun maybePauseAfterArrivalGrace(session: TrackingSession, snapshot: TrackingSnapshot) {
        if (arrivalDetectedAtMs == 0L) {
            return
        }
        val sinceArrivalMs = System.currentTimeMillis() - arrivalDetectedAtMs
        if (sinceArrivalMs < ARRIVAL_AUTO_PAUSE_DELAY_MS) {
            return
        }
        if (awaitsSignOfGettingOff(session, snapshot) && sinceArrivalMs < ARRIVAL_MAX_HOLD_MS) {
            // Ended now as "arrived", the trip could no longer tell a rider
            // still on the bus that they had missed their stop, once it moved
            // on from the stop, the lights or the queue it stood in.
            return
        }
        pauseTracking(
            PAUSE_REASON_ARRIVED,
            preserveAlertNotification = true,
        )
    }

    /**
     * Whether the trip stays open past the minute after arrival, for want of
     * anything to show the rider got off.
     *
     * Only the rider's own fixes can show it (see
     * [RideSnapshot.alightingEvidence]), so without them it ends as before. A
     * destination at the end of the line cannot be ridden past.
     */
    private fun awaitsSignOfGettingOff(session: TrackingSession, snapshot: TrackingSnapshot): Boolean {
        if (!snapshot.canTellAlighting || snapshot.alighted) {
            return false
        }
        val destinationIndex = session.stops.indexOfFirst { it.stopId == session.destinationStopId }
        return destinationIndex in 0 until session.stops.lastIndex
    }

    private fun createTrackingNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }

        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                TRACKING_CHANNEL_ID,
                "背景乘車提醒",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "在背景持續追蹤目前路線與下車提醒。"
            },
        )
    }

    private fun createAlertNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.deleteNotificationChannel(LEGACY_TRACKING_CHANNEL_ID)
        manager.createNotificationChannel(
            NotificationChannel(
                ALERT_CHANNEL_ID,
                "下車提醒",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "接近目的地時提醒你準備下車。"
                enableLights(true)
                lightColor = Color.CYAN
                enableVibration(true)
            },
        )
    }

    private fun createOpenRoutePendingIntent(session: TrackingSession): PendingIntent {
        val intent = AppLaunchConstants.createRouteDetailIntent(
            context = this,
            provider = session.provider,
            routeKey = session.routeKey,
            pathId = session.pathId,
            // The full-width id, because Dart compares it against the ids its
            // own stop models carry: a folded 高雄 id matches nothing there, so
            // tapping the notification would not select the stop.
            //
            // The route screen takes `stopId` as where the rider boards, so it
            // is the boarding stop, and nothing when that is not chosen. Sent
            // the destination there, a tap while waiting made the destination
            // the boarding stop and dropped the destination; sent the route's
            // first stop, the trip came back from the first stop, which is
            // not the ride that was paused, and the ride was dropped.
            stopId = session.boardingLaunchStopId,
            destinationPathId = session.destinationLaunchStopId?.let { session.pathId },
            destinationStopId = session.destinationLaunchStopId,
        )
        return PendingIntent.getActivity(
            this,
            session.routeKey * 101 + session.pathId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    // A new setup on the same line can keep the detector. Include both
    // identities in the token itself: FLAG_UPDATE_CURRENT rewrites extras.
    private fun pauseUri(forTrip: Long): Uri =
        Uri.parse("yabus-trip-monitor://pause/$forTrip").buildUpon()
            .appendPath(session?.tripSessionId.orEmpty()).build()

    private fun createStopPendingIntent(): PendingIntent {
        val forTrip = tripId
        val intent = Intent(this, RouteTripMonitorService::class.java).apply {
            action = ACTION_PAUSE
            data = pauseUri(forTrip)
            putExtra(EXTRA_TRIP_ID, forTrip)
        }
        return PendingIntent.getService(
            this,
            404,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * "I have boarded". [answeredCheckId] is set only on the buttons of the
     * boarding question, which answer that question; the same words on the
     * tracking notification are the rider speaking unprompted, and must not be
     * read as an answer to a question they may not have been shown.
     */
    private fun createMarkBoardedPendingIntent(answeredCheckId: Long = 0L): PendingIntent =
        createBoardingAnswerPendingIntent(ACTION_MARK_BOARDED, 405, 407, answeredCheckId)

    private fun createNotBoardedPendingIntent(answeredCheckId: Long = 0L): PendingIntent =
        createBoardingAnswerPendingIntent(ACTION_NOT_BOARDED, 406, 408, answeredCheckId)

    // Reselecting the same stops can reuse both the detector and its question.
    // Scope a tap to the rider's setup, just like the pause button.
    private fun boardingUri(forTrip: Long, checkId: Long): Uri =
        Uri.parse("yabus-trip-monitor://boarding/$forTrip/$checkId").buildUpon()
            .appendPath(session?.tripSessionId.orEmpty()).build()

    private fun isCurrentBoardingAnswer(intent: Intent): Boolean =
        isForTheCurrentTrip(intent) && intent.data == boardingUri(tripId, answeredBoardingCheckId(intent) ?: 0L)

    private fun createBoardingAnswerPendingIntent(
        action: String,
        unpromptedRequestCode: Int,
        answerRequestCode: Int,
        answeredCheckId: Long,
    ): PendingIntent {
        val forTrip = tripId
        val intent = Intent(this, RouteTripMonitorService::class.java).apply {
            this.action = action
            // Extras do not tell two PendingIntents apart: one made for the
            // next trip, or the next question, with the same action and
            // request code would rewrite the extras of every button made
            // before it, and an old button would then speak for the new trip.
            // The data does tell them apart, so each trip and each question
            // gets buttons of its own.
            data = boardingUri(forTrip, answeredCheckId)
            putExtra(EXTRA_TRIP_ID, forTrip)
            if (answeredCheckId != 0L) {
                putExtra(EXTRA_BOARDING_CHECK_ID, answeredCheckId)
            }
        }
        return PendingIntent.getService(
            this,
            if (answeredCheckId != 0L) answerRequestCode else unpromptedRequestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** "我知道了" on the overshoot alert, and dismissing it; see [ACTION_ACKNOWLEDGE_OVERSHOOT]. */
    private fun createAcknowledgeOvershootPendingIntent(token: String): PendingIntent {
        val forTrip = tripId
        val intent = Intent(this, RouteTripMonitorService::class.java).apply {
            action = ACTION_ACKNOWLEDGE_OVERSHOOT
            // Each trip's alert answers for that trip alone, as the boarding
            // buttons do.
            data = Uri.Builder().scheme("yabus-trip-monitor").authority("overshoot").appendPath(token).build()
            putExtra(EXTRA_TRIP_ID, forTrip)
            putExtra(EXTRA_OVERSHOOT_TOKEN, token)
        }
        return PendingIntent.getService(
            this,
            409,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun answeredBoardingCheckId(intent: Intent): Long? =
        intent.getLongExtra(EXTRA_BOARDING_CHECK_ID, 0L).takeIf { it != 0L }

    /** Whether a notification button's [intent] was made for the trip now being tracked. */
    private fun isForTheCurrentTrip(intent: Intent): Boolean =
        intent.getLongExtra(EXTRA_TRIP_ID, 0L).let { it != 0L && it == tripId }

    override fun onTaskRemoved(rootIntent: Intent?) {
        AppRuntimeStateStore.setAppInForeground(this, false)
        stopTracking()
        super.onTaskRemoved(rootIntent)
    }

    private fun pauseTracking(
        reason: String,
        explicitSession: TrackingSession? = null,
        preserveAlertNotification: Boolean = false,
    ) {
        val sessionToPause = explicitSession ?: session
        if (sessionToPause != null) {
            // The ride in progress, and the bus it is on, belong to the trip
            // being tracked — not to a session the app names from outside.
            val ride = currentRideSnapshot().takeIf { explicitSession == null && it.hasBoarded }
            AppRuntimeStateStore.savePausedTripMonitor(
                this, sessionToPause, reason, rideVehicleId = ride?.trackedVehicleId,
            )
        }
        stopTracking(cancelAlertNotification = !preserveAlertNotification)
    }

    private fun stopTracking(cancelAlertNotification: Boolean = true) {
        // Release any pending start obligation before doing cleanup that may
        // involve other processes (location and notification services). Only
        // up to the latest start delivered: a later one is still on its way,
        // and the command it carries decides whether the service stays.
        stopSelf(latestStartId)
        foregroundStarted = false
        latestLocation = null
        activeLocationPace = null
        pace = Pace.FULL
        lastPostedSession = null
        lastPostedSnapshot = null
        latestBoardingEtaSeconds = null
        tripStartedAtMs = 0L
        boardingAlertSent = false
        openBoardingCheckId = 0L
        boardingAlertPostedAtMs = 0L
        destinationSetupPromptSent = false
        arrivalDetectedAtMs = 0L
        destinationAlertStage = 0
        forgetOvershoot(withdrawAlert = false)
        synchronized(detectorLock) {
            session = null
            publishTripPresence(TripPresence.IDLE)
            detector = null
            latestRide = RideSnapshot()
            boardingStopObservations.clear()
            boardingStopObservationsToldAtMs.clear()
            stopObservationsTaken.clear()
        }
        synchronized(refreshLock) {
            refreshInFlight = false
            refreshPending = false
            lastRefreshStartedAtMs = 0L
        }
        forgetLiveFeeds()
        cancelBoardingCheckPrompt()
        releaseWakeLock()
        releasePollWakeLock()
        cancelPollAlarm()
        mainHandler.removeCallbacksAndMessages(null)
        stopLocationUpdates()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        notificationManager.cancel(TRACKING_NOTIFICATION_ID)
        if (cancelAlertNotification) {
            notificationManager.cancel(ALERT_NOTIFICATION_ID)
        }
    }

    /** Forgets what was fetched and when, which makes both feeds due at once. */
    private fun forgetLiveFeeds() = synchronized(refreshLock) {
        cachedLiveRouteIds = emptyList()
        cachedLivePathId = null
        cachedLiveFetchedAtMs = 0L
        cachedLiveStops = emptyMap()
        busFeedRefreshByRoute.clear()
        liveStopBackoffUntilMs = 0L
        // A request still out is for the trip that was; its answer is dropped.
        liveStopFetchInFlight = false
    }

    /**
     * The cached stop feed. Fetching happens in [requestLiveData] so that the
     * snapshot builder never blocks on the network and both feeds are
     * throttled together.
     */
    private fun fetchLiveStopMap(session: TrackingSession): Map<Int, LiveStopState> {
        if (session.realtimeRouteIds.isEmpty()) {
            return emptyMap()
        }
        return synchronized(refreshLock) {
            if (cachedLiveRouteIds == session.realtimeRouteIds && cachedLivePathId == session.pathId) {
                cachedLiveStops
            } else {
                emptyMap()
            }
        }
    }

    /** The live feed for the route and its variants; empty when fetching failed. */
    private fun fetchLiveStopMapFromBackend(
        session: TrackingSession,
    ): Map<Int, LiveStopState> {
        if (session.realtimeRouteIds.isEmpty()) {
            return emptyMap()
        }
        // The family fetch covers the route and its variants; a single-route
        // session is just the one-id case of it.
        return familyRealtime.fetch(session)
    }

    /**
     * Live positions of every vehicle on [routeId]; null when they could not
     * be fetched.
     *
     * A vehicle of another route of the family is on this trip's route only
     * where the two share stops, so its reports say which stops those are. If
     * that cannot be found out the vehicles are not used: one placed on this
     * route where its own route has left it would be read as arriving at stops
     * it never calls at.
     */
    private fun fetchBusReportsFromBackend(session: TrackingSession, routeId: String): List<RideBusReport>? {
        val encodedRouteId = URLEncoder.encode(routeId, Charsets.UTF_8.name())
        val array = fetchBackendJsonArray("/api/v1/routes/$encodedRouteId/realtime/buses")
            ?: return null
        val receivedAtMs = System.currentTimeMillis()
        val reports = runCatching { parseBusReports(array, receivedAtMs) }.getOrNull() ?: return null
        if (routeId == session.routeId || reports.isEmpty()) {
            return reports
        }
        val servedStopIds = familyRealtime.stopsServedBy(session, routeId) ?: return null
        return reports.map { it.copy(servedStopIds = servedStopIds) }
    }

    private fun parseBusReports(
        array: JSONArray,
        receivedAtMs: Long,
    ): List<RideBusReport> {
        val reports = ArrayList<RideBusReport>(array.length())
        for (index in 0 until array.length()) {
            val bus = array.optJSONObject(index) ?: continue
            val vehicleId = normalizeVehicleId(bus.opt("id")?.toString())
                ?: normalizeVehicleId(bus.opt("plate")?.toString())
                ?: continue
            val latitude = bus.optDouble("lat", Double.NaN)
            val longitude = bus.optDouble("lon", Double.NaN)
            if (latitude.isNaN() || longitude.isNaN()) {
                continue
            }
            // GPSTime is unix seconds; a missing one makes the report unusable
            // because there is nothing to line the user's track up against.
            val gpsTimeMs = (toIntOrNull(bus.opt("time"))?.toLong() ?: continue) * 1000L
            reports += RideBusReport(
                vehicleId = vehicleId,
                pathId = toIntOrNull(bus.opt("direction")),
                latitude = latitude,
                longitude = longitude,
                gpsTimeMs = gpsTimeMs,
                receivedAtMs = receivedAtMs,
            )
        }
        return reports
    }

    /** Raw body of a backend GET; null when the request failed. Replaced in tests. */
    internal var fetchBackendJsonText: (String) -> String? = ::httpGetBackend

    private fun httpGetBackend(path: String): String? {
        var connection: HttpURLConnection? = null
        return try {
            connection = URL("$BACKEND_BASE_URL$path").openConnection() as HttpURLConnection
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.requestMethod = "GET"
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("User-Agent", NativeApiUserAgent.value())
            connection.doInput = true
            connection.useCaches = false
            if (connection.responseCode !in 200..299) {
                return null
            }
            connection.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
                reader.readText()
            }
        } catch (_: Exception) {
            null
        } finally {
            connection?.disconnect()
        }
    }

    /** A JSON object response, addressed relative to `/api/v1/`. */
    private fun fetchBackendJson(path: String): JSONObject? {
        return fetchBackendJsonText("/api/v1/$path")?.let { text ->
            runCatching { JSONObject(text) }.getOrNull()
        }
    }

    /** A JSON array response; `/realtime/buses` returns one. */
    private fun fetchBackendJsonArray(path: String): JSONArray? {
        return fetchBackendJsonText(path)?.let { text ->
            runCatching { JSONArray(text) }.getOrNull()
        }
    }

    private fun toIntOrNull(raw: Any?): Int? {
        return when (raw) {
            is Number -> raw.toInt()
            else -> raw?.toString()?.trim()?.toIntOrNull()
        }
    }

    private fun buildShortCriticalText(stopsAway: Int?, etaText: String): String? {
        val cleanEtaText = cleanStandaloneShortEtaText(etaText)
        if (stopsAway == null) {
            return cleanEtaText
        }
        if (stopsAway == 0 && cleanEtaText != null) {
            return cleanEtaText
        }

        val left = when (stopsAway) {
            0 -> "到站"
            else -> "${stopsAway}站"
        }
        val compact = when {
            cleanEtaText == null -> left
            else -> "$left|$cleanEtaText"
        }
        return compact.take(7)
    }

    private fun cleanStandaloneShortEtaText(etaText: String): String? {
        val trimmed = etaText.trim()
        if (trimmed.isEmpty() || trimmed == "--") {
            return null
        }
        return trimmed.take(7)
    }

    /**
     * Index of the stop the feed places [vehicleId] at — flagged as arriving
     * there, or with its own estimate for it run out; the furthest such stop,
     * should a stale entry linger at an earlier one.
     *
     * Being named at a stop is not being at it. The feed names a vehicle at
     * every stop it has yet to reach, with an estimate for each, so the first
     * stop naming it is one it is still on its way to, minutes off or more.
     */
    private fun findStopTheFeedHasVehicleAt(
        stops: List<TrackingStop>,
        liveStops: Map<Int, LiveStopState>,
        vehicleId: String?,
    ): Int? {
        val normalizedVehicleId = normalizeVehicleId(vehicleId) ?: return null
        return stops.indexOfLast { stop ->
            liveStops[stop.stopId]?.etaEntries.orEmpty().any { entry ->
                !entry.listedOnly && normalizeVehicleId(entry.vehicleId) == normalizedVehicleId &&
                    (entry.isArriving || (entry.observedSeconds != null && entry.observedSeconds <= 0))
            }
        }.takeIf { it >= 0 }
    }

    private fun distanceMeters(
        lat1: Double,
        lon1: Double,
        lat2: Double,
        lon2: Double,
    ): Double {
        val results = FloatArray(1)
        Location.distanceBetween(lat1, lon1, lat2, lon2, results)
        return results[0].toDouble()
    }

    private fun requestPromotedOngoing(builder: Notification.Builder) {
        runCatching {
            builder.javaClass.getMethod(
                "setRequestPromotedOngoing",
                Boolean::class.javaPrimitiveType,
            ).invoke(builder, true)
        }
    }

    private fun requestPromotedOngoing(builder: NotificationCompat.Builder) {
        builder.setRequestPromotedOngoing(true)
    }

    private fun supportsFrameworkLiveUpdate(): Boolean {
        return Build.VERSION.SDK_INT >= LIVE_UPDATE_SDK_INT
    }

    companion object {
        /**
         * Where the tracked trip stands, for the app's Discord presence.
         * Active from the moment a session is set until it is cleared, which
         * every stop and pause (the rider's, or the monitor's own on arrival,
         * at the end of an overshoot and the background auto-pause) goes
         * through; in between, each ride published moves it on, and an
         * overshoot being told makes it [TripPresencePhase.OVERSHOT].
         */
        @Volatile
        var tripPresence: TripPresence = TripPresence.IDLE
            private set

        /** Called on whatever thread changed the state. */
        @Volatile
        var tripPresenceListener: ((TripPresence) -> Unit)? = null

        private fun publishTripPresence(value: TripPresence) {
            if (tripPresence == value) {
                return
            }
            tripPresence = value
            tripPresenceListener?.invoke(value)
        }

        /** The service while it exists, for asking what it is tracking. */
        @Volatile
        private var runningInstance: WeakReference<RouteTripMonitorService>? = null

        /**
         * Starts the app is waiting to hear the outcome of, by token. Each is
         * told once, from [onStartCommand] (the main thread), or at once when
         * Android would not deliver the start at all.
         */
        private val startOutcomeListeners = ConcurrentHashMap<String, (TripStartOutcome) -> Unit>()

        private fun deliverStartOutcome(token: String?, outcome: TripStartOutcome) {
            token ?: return
            startOutcomeListeners.remove(token)?.invoke(outcome)
        }

        /**
         * The trip a new one would have to replace — the one tracked, or a
         * ride paused on board for want of a destination — or null.
         */
        fun activeTrip(context: Context, nowMs: Long = System.currentTimeMillis()): ActiveTrip? {
            runningInstance?.get()?.let { return it.currentActiveTrip(nowMs) }
            return activeTripOf(
                session = null,
                tripId = 0L,
                hasBoarded = false,
                paused = AppRuntimeStateStore.loadPausedTripMonitor(context),
                nowMs = nowMs,
            )
        }

        /**
         * Starts [session] as [startOrUpdate] does, and says what became of
         * it through [onOutcome]: tracked (naming the setting-up now tracked),
         * held off by a pause, refused because another trip is active, or
         * failed. With [guardActiveTrip], an active trip other than this one
         * is left alone unless it is the one [replaceTripKey] names.
         */
        fun startChecked(
            context: Context,
            session: Map<String, Any?>,
            token: String,
            guardActiveTrip: Boolean,
            replaceTripKey: String?,
            onOutcome: (TripStartOutcome) -> Unit,
        ) {
            startOutcomeListeners[token] = onOutcome
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_SESSION_JSON, JSONObject(session).toString())
                putExtra(EXTRA_START_TOKEN, token)
                putExtra(EXTRA_GUARD_ACTIVE_TRIP, guardActiveTrip)
                replaceTripKey?.let { putExtra(EXTRA_REPLACE_TRIP_KEY, it) }
            }
            runCatching {
                ContextCompat.startForegroundService(context, intent)
            }.onFailure { error ->
                deliverStartOutcome(token, TripStartOutcome.failed(TripStartOutcome.reasonFor(error)))
            }
        }

        /** Stops waiting for [token]'s outcome; one delivered later goes nowhere. */
        fun abandonStartOutcome(token: String) {
            startOutcomeListeners.remove(token)
        }

        private const val ACTION_START_OR_UPDATE =
            "tw.avianjay.taiwanbus.flutter.action.START_OR_UPDATE_TRIP_MONITOR"
        private const val ACTION_SET_APP_FOREGROUND =
            "tw.avianjay.taiwanbus.flutter.action.SET_TRIP_MONITOR_APP_FOREGROUND"
        private const val ACTION_PAUSE =
            "tw.avianjay.taiwanbus.flutter.action.PAUSE_TRIP_MONITOR"
        private const val ACTION_MARK_BOARDED =
            "tw.avianjay.taiwanbus.flutter.action.MARK_BOARDED"
        private const val ACTION_NOT_BOARDED =
            "tw.avianjay.taiwanbus.flutter.action.NOT_BOARDED"
        private const val ACTION_RESUME =
            "tw.avianjay.taiwanbus.flutter.action.RESUME_TRIP_MONITOR"
        private const val ACTION_STOP =
            "tw.avianjay.taiwanbus.flutter.action.STOP_TRIP_MONITOR"
        private const val ACTION_RELEASE =
            "tw.avianjay.taiwanbus.flutter.action.RELEASE_TRIP_MONITOR"
        private const val ACTION_POLL =
            "tw.avianjay.taiwanbus.flutter.action.POLL_TRIP_MONITOR"
        private const val ACTION_ACKNOWLEDGE_OVERSHOOT =
            "tw.avianjay.taiwanbus.flutter.action.ACKNOWLEDGE_OVERSHOOT"

        private const val EXTRA_SESSION_JSON = "session_json"
        private const val EXTRA_APP_IN_FOREGROUND = "app_in_foreground"
        private const val EXTRA_PAUSE_REASON = "pause_reason"
        private const val EXTRA_BOARDING_CHECK_ID = "boarding_check_id"
        private const val EXTRA_TRIP_ID = "trip_id"
        private const val EXTRA_START_TOKEN = "start_token"
        private const val EXTRA_GUARD_ACTIVE_TRIP = "guard_active_trip"
        private const val EXTRA_REPLACE_TRIP_KEY = "replace_trip_key"
        private const val EXTRA_TRIP_SESSION_IDS = "trip_session_ids"
        private const val EXTRA_OVERSHOOT_ALERT = "overshoot_alert"
        private const val EXTRA_OVERSHOOT_TOKEN = "overshoot_token"

        private const val LEGACY_TRACKING_CHANNEL_ID = "trip_monitor_tracking"
        private const val TRACKING_CHANNEL_ID = "trip_monitor_tracking_v2"
        private const val ALERT_CHANNEL_ID = "trip_monitor_alerts"
        private const val TRACKING_NOTIFICATION_ID = 6021
        private const val ALERT_NOTIFICATION_ID = 6022
        private const val BOARDING_CHECK_NOTIFICATION_ID = 6023

        private const val BACKEND_BASE_URL = "https://bus.avianjay.sbs"
        private const val POLL_INTERVAL_MS = 15_000L
        private const val LIVE_STOP_REFRESH_INTERVAL_MS = 20_000L
        private const val LIVE_BUS_REFRESH_INTERVAL_MS = 15_000L
        private const val LIVE_FETCH_BACKOFF_MS = 60_000L
        private const val MIN_REFRESH_INTERVAL_MS = 2_000L
        private const val LOCATION_UPDATE_INTERVAL_MS = 12_000L
        private const val LOCATION_MIN_UPDATE_INTERVAL_MS = 6_000L

        /**
         * While the rider is only waiting with the screen away, GPS is not
         * needed to tell "at the stop" from "on the bus" often enough to be
         * worth its drain: network/fused fixes at a slower pace do. The full
         * rate comes back the moment the app is open or the rider boards.
         */
        private const val WAITING_LOCATION_UPDATE_INTERVAL_MS = 20_000L
        private const val WAITING_LOCATION_MIN_UPDATE_INTERVAL_MS = 10_000L
        private const val WAITING_LOCATION_MIN_DISTANCE_METERS = 10f
        private const val WAITING_LOCATION_MAX_DELAY_MS = 40_000L

        /** Bus far off (see [Pace.FAR]): the slowest location request. */
        private const val FAR_LOCATION_UPDATE_INTERVAL_MS = 60_000L
        private const val FAR_LOCATION_MIN_UPDATE_INTERVAL_MS = 30_000L
        private const val FAR_LOCATION_MIN_DISTANCE_METERS = 15f
        private const val FAR_LOCATION_MAX_DELAY_MS = 120_000L

        /** Refresh cadence by pace; FULL is [POLL_INTERVAL_MS]. */
        private const val MID_POLL_INTERVAL_MS = 30_000L
        private const val FAR_POLL_INTERVAL_MS = 60_000L

        /** Background waiting: FULL pace from this ETA down (3 min)... */
        private const val APPROACHING_ETA_ENTER_SECONDS = 180

        /** ...and back out only once the ETA is past this (5 min). */
        private const val APPROACHING_ETA_LEAVE_SECONDS = 300

        /** FAR pace from this ETA up (10 min)... */
        private const val FAR_ETA_ENTER_SECONDS = 600

        /** ...and back out to MID only once the ETA is at or under this (8 min). */
        private const val FAR_ETA_LEAVE_SECONDS = 480

        private const val POLL_ALARM_REQUEST_CODE = 409
        private const val POLL_WAKE_LOCK_TIMEOUT_MS = 30_000L

        /**
         * A trip still waiting to be boarded this long after it was set up is
         * a forgotten one; it is paused so the GPS, the wake lock and the
         * polling stop. Setting the trip up again starts it afresh.
         */
        private const val WAITING_IDLE_TIMEOUT_MS = 90 * 60 * 1000L
        private const val BACKGROUND_AUTO_PAUSE_GRACE_MS = 90_000L

        private const val WAKE_LOCK_TAG = "YABus::TripMonitor"
        // The lock is renewed on every start, so this only bounds a session that
        // was never cleaned up; it is not the expected trip length.
        private const val WAKE_LOCK_TIMEOUT_MS = 3 * 60 * 60 * 1000L
        private const val PROGRESS_POINT_UNIT = 100
        private const val PROGRESS_POINT_COLOR = 0x80000000.toInt()
        private const val OVERSHOOT_CONFIRM_DELAY_MS = 45_000L

        /**
         * How often a rider who rode past their stop is alerted again: about
         * a stop's ride in town, so each one goes on to say a stop more.
         */
        private const val OVERSHOOT_REMINDER_INTERVAL_MS = 60_000L

        /** Alerts of an overshoot in all, the first included: four minutes of them. */
        private const val OVERSHOOT_MAX_ALERTS = 5

        /**
         * How long a trip is kept up after the overshoot is told, for want of
         * anything else to end it: past the last alert, and long enough for
         * friends to see presence ask them to tell the rider.
         */
        private const val OVERSHOOT_MAX_FOLLOW_MS = 10 * 60 * 1000L
        private const val ARRIVAL_AUTO_PAUSE_DELAY_MS = 60_000L

        /**
         * The longest a trip stays open after arrival for want of a sign the
         * rider got off. A bus can stand at the stop and at the lights after
         * it for a few minutes; one that has stood longer than this is not
         * waited on, and nothing tells a rider who stays on it.
         */
        private const val ARRIVAL_MAX_HOLD_MS = 300_000L
        private const val DESTINATION_OVERSHOOT_DISTANCE_METERS = 100.0
        private const val DESTINATION_ARRIVED_DISTANCE_METERS = 120.0
        private const val LIVE_UPDATE_SDK_INT = 36
        private const val PAUSE_REASON_USER = "user"
        private const val PAUSE_REASON_ARRIVED = "arrived"
        private const val PAUSE_REASON_OVERSHOT = "overshot"
        private const val PAUSE_REASON_WAITING_TIMEOUT = "waiting_timeout"
        // Bare values like 13:45 are often scheduled clock times from ETA messages,
        // so only explicitly wrapped strings should render as a countdown chronometer.
        private val SHORT_CRITICAL_COUNTDOWN_REGEX = Regex("^\\(([0-9]{2}):([0-9]{2})\\)$")

        private fun parseSessionJson(sessionJson: String): TrackingSession? {
            return try {
                val root = JSONObject(sessionJson)
                val stopsJson = root.optJSONArray("stops") ?: JSONArray()
                val stops = mutableListOf<TrackingStop>()
                for (index in 0 until stopsJson.length()) {
                    val stop = stopsJson.optJSONObject(index) ?: continue
                    // The id as Dart holds it, which is 64-bit for 高雄. It is
                    // needed twice, as two different numbers: folded, to key
                    // the live feeds; and at full width, for anything a
                    // notification tap carries back into Flutter.
                    val dartStopId = stop.opt("stopId")
                    stops += TrackingStop(
                        // Must match how the live feed folds the same id, or the
                        // two maps never line up for 64-bit ids (高雄).
                        stopId = foldStopId(dartStopId),
                        launchStopId = launchStopId(dartStopId),
                        rawStopId = stop.optString("rawStopId", "")
                            .trim().takeIf { it.isNotEmpty() && it != "null" },
                        stopName = stop.optString("stopName", ""),
                        sequence = stop.optInt("sequence", index),
                        lat = stop.optDouble("lat", 0.0),
                        lon = stop.optDouble("lon", 0.0),
                        liveData = stop.optJSONObject("liveData")?.let {
                            parseTripMonitorLiveStop(it, source = root.optString("routeId", "").trim())
                        },
                    )
                }
                if (stops.isEmpty()) {
                    return null
                }
                TrackingSession(
                    provider = root.optString("provider", "twn"),
                    routeKey = root.optInt("routeKey", 0),
                    routeId = root.optString("routeId", "")
                        .trim()
                        .takeIf { it.isNotEmpty() },
                    routeName = root.optString("routeName", "YABus"),
                    familyRouteIds = root.optJSONArray("familyRouteIds")?.let { ids ->
                        (0 until ids.length()).mapNotNull { index ->
                            ids.optString(index).trim().takeIf { it.isNotEmpty() && it != "null" }
                        }.distinct()
                    }.orEmpty(),
                    pathId = root.optInt("pathId", 0),
                    pathName = root.optString("pathName", ""),
                    appInForeground = root.optBoolean("appInForeground", true),
                    backgroundLocationAlwaysGranted =
                        root.optBoolean("backgroundLocationAlwaysGranted", true),
                    initialLatitude = root.optDouble("initialLatitude", Double.NaN)
                        .takeUnless { it.isNaN() },
                    initialLongitude = root.optDouble("initialLongitude", Double.NaN)
                        .takeUnless { it.isNaN() },
                    initialLocationTimestampMs = root.optLong("initialLocationTimestampMs", 0L)
                        .takeIf { it > 0L },
                    boardingStopId = foldStopId(root.opt("boardingStopId"))
                        .takeIf { it > 0 },
                    boardingStopName = root.optString("boardingStopName", "")
                        .takeIf { it.isNotBlank() },
                    destinationStopId = foldStopId(root.opt("destinationStopId"))
                        .takeIf { it > 0 },
                    destinationStopName = root.optString("destinationStopName", "")
                        .takeIf { it.isNotBlank() },
                    boardingLaunchStopId = launchStopId(root.opt("boardingStopId"))
                        .takeIf { it > 0L },
                    destinationLaunchStopId = launchStopId(root.opt("destinationStopId"))
                        .takeIf { it > 0L },
                    tripSessionId = root.optString("tripSessionId", "")
                        .trim()
                        .takeIf { it.isNotEmpty() && it != "null" },
                    stops = stops.sortedBy { stop -> stop.sequence },
                )
            } catch (_: Exception) {
                null
            }
        }

        fun parseSessionPayload(session: Map<String, Any?>): TrackingSession? {
            return try {
                parseSessionJson(JSONObject(session).toString())
            } catch (_: Exception) {
                null
            }
        }

        fun startOrUpdate(context: Context, session: Map<String, Any?>) {
            val sessionJson = JSONObject(session).toString()
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_SESSION_JSON, sessionJson)
            }
            // App-state transitions race with these calls; when the app is no
            // longer eligible (background on Android 12+), fail quietly instead
            // of crashing the process.
            runCatching {
                ContextCompat.startForegroundService(context, intent)
            }
        }

        fun setAppInForeground(context: Context, appInForeground: Boolean) {
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_SET_APP_FOREGROUND
                putExtra(EXTRA_APP_IN_FOREGROUND, appInForeground)
            }
            runCatching {
                context.startService(intent)
            }
        }

        fun pause(context: Context, session: Map<String, Any?>?, reason: String) {
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_PAUSE
                putExtra(EXTRA_PAUSE_REASON, reason)
                session?.let { putExtra(EXTRA_SESSION_JSON, JSONObject(it).toString()) }
            }
            runCatching {
                context.startService(intent)
            }
        }

        fun resume(context: Context) {
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_RESUME
            }
            if (runCatching { context.startService(intent) }.isFailure) {
                // The paused flag must be lifted even when the service cannot
                // be reached (e.g. app momentarily backgrounded).
                AppRuntimeStateStore.clearPausedTripMonitor(context)
            }
        }

        // MainActivity dispatches this on the same main thread as onStartCommand.
        // Compare and stop together: a late reply must not end a newer setup
        // or clear a ride paused while the screen was leaving.
        fun stopIfCurrent(tripKey: String) {
            val service = runningInstance?.get() ?: return
            if (service.session != null && service.currentActiveTrip()?.key == tripKey) {
                service.stopTracking()
            }
        }

        /**
         * Stops the trip being tracked if it was set up as one of
         * [tripSessionIds], or forgets that it was paused, for a screen that
         * has no more use for them.
         *
         * A command like the starts, so it is taken in turn with them: a start
         * the screen sent just before is stopped too, not missed for being
         * still on its way.
         */
        fun release(context: Context, tripSessionIds: Collection<String>) {
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_RELEASE
                putExtra(EXTRA_TRIP_SESSION_IDS, tripSessionIds.toTypedArray())
            }
            runCatching {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, RouteTripMonitorService::class.java).apply {
                action = ACTION_STOP
            }
            runCatching {
                context.startService(intent)
            }
        }
    }
}

data class TrackingSession(
    val provider: String,
    val routeKey: Int,
    val routeId: String?,
    val routeName: String,
    val pathId: Int,
    val pathName: String,
    val appInForeground: Boolean,
    val backgroundLocationAlwaysGranted: Boolean,
    val initialLatitude: Double?,
    val initialLongitude: Double?,
    val boardingStopId: Int?,
    val boardingStopName: String?,
    val destinationStopId: Int?,
    val destinationStopName: String?,
    val stops: List<TrackingStop>,
    val familyRouteIds: List<String> = emptyList(),
    /** Full-width ids as Flutter holds them; only for launch payloads. */
    val boardingLaunchStopId: Long? = null,
    val destinationLaunchStopId: Long? = null,
    /** Epoch milliseconds of the fix behind the initial position, when known. */
    val initialLocationTimestampMs: Long? = null,
    /**
     * Names the rider's setting-up of this trip on the route screen — choosing
     * where to board or get off — and is new each time they do; null when
     * the screen sends a trip it did not set up. A pause holds off only the
     * setting-up it was made on: see [TripMonitorPauseState.holdsOff].
     */
    val tripSessionId: String? = null,
) {
    val realtimeRouteIds: List<String>
        get() = (listOfNotNull(routeId) + familyRouteIds).map { it.trim() }
            .filter { it.isNotEmpty() }.distinct()
}

data class TrackingStop(
    val stopId: Int,
    val stopName: String,
    val sequence: Int,
    val lat: Double,
    val lon: Double,
    val rawStopId: String? = null,
    val liveData: LiveStopState? = null,
    /** Full-width id as Flutter holds it; only for launch payloads. */
    val launchStopId: Long = 0L,
)

data class LiveStopState(
    /** The stop's estimate as it is to be shown. */
    val seconds: Int?,
    val message: String?,
    /**
     * Every vehicle the stop's feed names. Any of them may still be on its
     * way: the feed lists a bus under the stop it will reach next.
     */
    val vehicleIds: List<String>,
    val etaEntries: List<LiveEtaEntry> = emptyList(),
    /**
     * What the backend observed of the stop: one observation, or where the
     * routes of a family share the stop, one from each. The route screen
     * counts [seconds] down between refreshes; that is not the feed saying
     * anything.
     */
    val observations: List<StopObservation> = listOf(
        StopObservation(
            source = "",
            seconds = seconds,
            atMs = null,
            arriving = etaEntries.any { it.isArriving } || saysABusIsArriving(message),
        ),
    ),
) {
    /** When the backend last observed anything of this stop; null when unknown. */
    val observedAtMs: Long?
        get() = observations.mapNotNull { it.atMs }.maxOrNull()

}

/** Whether a stop's [message] is the feed saying a bus is pulling in. */
internal fun saysABusIsArriving(message: String?): Boolean =
    message != null && (message.contains("進站") || message.contains("到站"))

/** What one route said of a stop as the backend gave it, and when it made the observation. */
data class StopObservation(
    val source: String,
    val seconds: Int?,
    /** Epoch milliseconds; null when unknown. */
    val atMs: Long?,
    /** That route's feed says outright that a bus is arriving: by a vehicle's flag, or its message. */
    val arriving: Boolean = false,
) {
    /** Whether the backend made this observation within the last minute and a half. */
    fun wasMadeRecently(nowMs: Long): Boolean =
        atMs != null && nowMs - atMs in -STOP_OBSERVATION_CLOCK_SLACK_MS..STOP_OBSERVATION_MAX_AGE_MS
}

/** As long as the route screen itself treats realtime data as current. */
private const val STOP_OBSERVATION_MAX_AGE_MS = 90_000L

/** How far the backend's clock may run ahead of the phone's. */
private const val STOP_OBSERVATION_CLOCK_SLACK_MS = 60_000L

data class LiveEtaEntry(
    val seconds: Int?,
    val message: String?,
    val vehicleId: String?,
    /** The feed flags this vehicle as arriving at the stop. */
    val isArriving: Boolean = false,
    /** The estimate as the backend gave it; see [LiveStopState.observations]. */
    val observedSeconds: Int? = seconds,
    /**
     * The feed lists this vehicle for the stop with no estimate of its own;
     * [seconds] and [message] are the stop's, for display.
     */
    val listedOnly: Boolean = false,
    /**
     * The routes whose feeds say this of the vehicle; see
     * [StopObservation.source]. More than one where routes of a family list
     * the same bus alike.
     */
    val sources: Set<String> = setOf(""),
)

data class TrackingSnapshot(
    val title: String,
    val content: String,
    val subText: String,
    val progressMax: Int?,
    val progressValue: Int?,
    val shortCriticalText: String? = null,
    val hasBoarded: Boolean = false,
    val boardingName: String? = null,
    val boardingEtaText: String? = null,
    val boardingEtaSeconds: Int? = null,
    val boardingStopsAway: Int? = null,
    val boardingDistanceMeters: Double? = null,
    val boardingVehicleId: String? = null,
    val boardingVehiclePassedStop: Boolean = false,
    /** The specific departure being asked about, never an unseen, pending question. */
    val boardingQuestionId: Long? = null,
    val destinationName: String? = null,
    /**
     * Stops left to the destination on board. Where the ride's position is
     * not known, the notification falls back to the whole journey from the
     * boarding stop; [measuredRemainingStops] does not.
     */
    val remainingStops: Int? = null,
    /**
     * [remainingStops] as measured from the rider's or their bus's position;
     * null when neither is known, rather than the fallback.
     */
    val measuredRemainingStops: Int? = null,
    val destinationDistanceMeters: Double? = null,
    val passedDestinationByStops: Int? = null,
    val nearestStopDistanceMeters: Double? = null,
    val hasRouteValidProgress: Boolean = false,
    /** See [RideSnapshot.ridingOnPastDestination]. */
    val ridingOnPastDestination: Boolean = false,
    /** See [RideSnapshot.carriedPastDestination]. */
    val carriedPastDestination: Boolean = false,
    /** Something shows the rider got off; see [RideSnapshot.alightingEvidence]. */
    val alighted: Boolean = false,
    /** See [RideSnapshot.canTellAlighting]. */
    val canTellAlighting: Boolean = false,
) {
    /**
     * How many stops the rider has ridden past the destination, where the
     * ride's progress is good enough to say; null otherwise, and short of the
     * next stop.
     */
    val stopsPastDestination: Int?
        get() = passedDestinationByStops?.takeIf { it > 0 && hasRouteValidProgress }
}

/** What a rider past [destinationName] is told of it: by [stopsPast] stops, when known. */
internal fun overshootText(destinationName: String, stopsPast: Int?): String =
    if (stopsPast != null) "已超過 $destinationName $stopsPast 站" else "已經過 $destinationName"

data class VehicleCandidate(
    val vehicleId: String,
    val stopIndex: Int,
    val distanceMeters: Double,
    val etaSeconds: Int?,
)

data class UserMovementState(
    val routeIndexDelta: Int = 0,
    val isTransitLike: Boolean = false,
    val sampleAdvanced: Boolean = false,
)

data class RideStateUpdate(
    val hasBoarded: Boolean = false,
    val boardingVehiclePassedStop: Boolean = false,
    val boardingPromptEligible: Boolean = false,
)
