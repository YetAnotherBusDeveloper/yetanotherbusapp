package tw.avianjay.taiwanbus.flutter

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import androidx.core.location.LocationListenerCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.location.LocationRequestCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

internal object GooglePlayServices {
    /** Whether the fused location provider and Google Maps can work on this device. */
    fun isAvailable(context: Context): Boolean = runCatching {
        GoogleApiAvailability.getInstance()
            .isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS
    }.getOrDefault(false)
}

/**
 * Location straight from Android, for devices without Google Play services.
 *
 * Callers check for the location permission. A provider the grant does not
 * cover is skipped, so a coarse-only grant still gets network fixes.
 */
internal class PlatformLocationUpdates(
    context: Context,
    private val onLocation: (Location) -> Unit,
) {
    private val manager = context.getSystemService(LocationManager::class.java)
    private var lastFix: Location? = null
    private val listener = object : LocationListenerCompat {
        override fun onLocationChanged(location: Location) = offer(location)
    }

    /**
     * Starts updates, replacing any already running. Without [precise], GPS is
     * used only when there is no network provider to ask: many devices without
     * Play services have none.
     */
    @SuppressLint("MissingPermission")
    fun start(request: LocationRequestCompat, precise: Boolean) {
        val manager = manager ?: return
        stop()
        val hasNetwork = runCatching {
            manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }.getOrDefault(false)
        val providers = when {
            precise -> PROVIDERS
            hasNetwork -> listOf(LocationManager.NETWORK_PROVIDER)
            else -> listOf(LocationManager.GPS_PROVIDER)
        }
        for (provider in providers) {
            // Throws for a provider this device does not have.
            runCatching {
                LocationManagerCompat.requestLocationUpdates(
                    manager,
                    provider,
                    request,
                    listener,
                    Looper.getMainLooper(),
                )
            }
        }
        lastKnownPlatformLocation(manager)?.let(::offer)
    }

    fun stop() {
        runCatching { manager?.removeUpdates(listener) }
    }

    private fun offer(location: Location) {
        if (isBetterFix(location, lastFix)) {
            lastFix = location
            onLocation(location)
        }
    }
}

/**
 * Whether [candidate] should replace [current]. GPS and network fixes arrive
 * interleaved, and a coarse network one must not pull the rider off a good GPS
 * track; it takes over only once GPS has gone quiet.
 */
internal fun isBetterFix(candidate: Location, current: Location?): Boolean {
    if (current == null) {
        return true
    }
    val newerByNanos = candidate.elapsedRealtimeNanos - current.elapsedRealtimeNanos
    return when {
        newerByNanos < 0L -> false
        candidate.provider == current.provider -> true
        newerByNanos >= FIX_SUPERSEDED_AFTER_NANOS -> true
        !candidate.hasAccuracy() -> false
        else -> !current.hasAccuracy() || candidate.accuracy <= current.accuracy
    }
}

/**
 * The last known location if [isRecent], else the first new fix within
 * [timeoutMs]. Blocks, so never call it on the main thread, which delivers the
 * fixes.
 */
@SuppressLint("MissingPermission")
internal fun awaitPlatformLocation(
    context: Context,
    timeoutMs: Long,
    isRecent: (Location) -> Boolean,
): Location? {
    val manager = context.getSystemService(LocationManager::class.java) ?: return null
    lastKnownPlatformLocation(manager)?.takeIf(isRecent)?.let { return it }

    val arrived = CountDownLatch(1)
    val fix = AtomicReference<Location?>()
    val listener = object : LocationListenerCompat {
        override fun onLocationChanged(location: Location) {
            if (fix.compareAndSet(null, location)) {
                arrived.countDown()
            }
        }
    }
    val request = LocationRequestCompat.Builder(ONE_SHOT_INTERVAL_MS)
        .setQuality(LocationRequestCompat.QUALITY_BALANCED_POWER_ACCURACY)
        .build()
    try {
        val requested = PROVIDERS.count { provider ->
            runCatching {
                check(manager.isProviderEnabled(provider))
                LocationManagerCompat.requestLocationUpdates(
                    manager,
                    provider,
                    request,
                    listener,
                    Looper.getMainLooper(),
                )
            }.isSuccess
        }
        if (requested > 0) {
            arrived.await(timeoutMs, TimeUnit.MILLISECONDS)
        }
    } finally {
        runCatching { manager.removeUpdates(listener) }
    }
    return fix.get()
}

@SuppressLint("MissingPermission")
private fun lastKnownPlatformLocation(manager: LocationManager): Location? = PROVIDERS
    .mapNotNull { runCatching { manager.getLastKnownLocation(it) }.getOrNull() }
    .maxByOrNull { it.elapsedRealtimeNanos }

private val PROVIDERS = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
private const val FIX_SUPERSEDED_AFTER_NANOS = 30_000_000_000L
private const val ONE_SHOT_INTERVAL_MS = 1_000L
