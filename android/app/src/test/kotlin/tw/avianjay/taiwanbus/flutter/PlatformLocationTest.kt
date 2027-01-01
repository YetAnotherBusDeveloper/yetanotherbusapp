package tw.avianjay.taiwanbus.flutter

import android.Manifest
import android.app.Application
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import android.os.SystemClock
import androidx.core.location.LocationRequestCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 34], application = Application::class)
class PlatformLocationTest {
    private val application get() = RuntimeEnvironment.getApplication()
    private val manager get() = application.getSystemService(LocationManager::class.java)
    private val request = LocationRequestCompat.Builder(0L).build()
    private val received = mutableListOf<Location>()

    @Before
    fun setUp() {
        shadowOf(application).grantPermissions(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        enable(gps = true, network = true)
    }

    @Test
    fun aDeviceWithoutPlayServicesIsRecognised() {
        assertFalse(GooglePlayServices.isAvailable(application))
    }

    @Test
    fun preciseUpdatesComeFromGpsUntilStopped() {
        val updates = PlatformLocationUpdates(application) { received += it }
        updates.start(request, precise = true)
        deliver(fix(LocationManager.GPS_PROVIDER, accuracy = 8f))
        assertEquals(1, received.size)

        updates.stop()
        deliver(fix(LocationManager.GPS_PROVIDER, accuracy = 8f))
        assertEquals(1, received.size)
    }

    @Test
    fun relaxedUpdatesLeaveGpsOffWhileTheNetworkCanAnswer() {
        PlatformLocationUpdates(application) { received += it }.start(request, precise = false)
        deliver(fix(LocationManager.GPS_PROVIDER, accuracy = 8f))
        assertTrue(received.isEmpty())
        deliver(fix(LocationManager.NETWORK_PROVIDER, accuracy = 40f))
        assertEquals(1, received.size)
    }

    @Test
    fun relaxedUpdatesFallBackToGpsWithoutANetworkProvider() {
        enable(gps = true, network = false)
        PlatformLocationUpdates(application) { received += it }.start(request, precise = false)
        deliver(fix(LocationManager.GPS_PROVIDER, accuracy = 8f))
        assertEquals(1, received.size)
    }

    @Test
    fun aCoarseFixReplacesAGpsOneOnlyOnceGpsGoesQuiet() {
        val gps = fix(LocationManager.GPS_PROVIDER, accuracy = 8f, elapsedMs = 100_000)
        fun network(elapsedMs: Long, accuracy: Float = 60f) =
            fix(LocationManager.NETWORK_PROVIDER, accuracy, elapsedMs)

        assertTrue(isBetterFix(gps, null))
        assertFalse(isBetterFix(network(105_000), gps))
        assertTrue(isBetterFix(network(105_000, accuracy = 5f), gps))
        assertTrue(isBetterFix(network(130_000), gps))
        assertFalse(isBetterFix(network(90_000, accuracy = 5f), gps))
        assertTrue(isBetterFix(fix(LocationManager.GPS_PROVIDER, 30f, 101_000), gps))
    }

    @Test
    fun aRecentLastKnownLocationIsReturnedWithoutWaiting() {
        val known = fix(LocationManager.NETWORK_PROVIDER, accuracy = 30f)
        shadowOf(manager).setLastKnownLocation(LocationManager.NETWORK_PROVIDER, known)
        val result = awaitPlatformLocation(application, timeoutMs = 0) { true }
        assertEquals(known.latitude, result!!.latitude, 0.0)
    }

    @Test
    fun noLocationIsReturnedWhenEveryProviderIsOff() {
        enable(gps = false, network = false)
        assertNull(awaitPlatformLocation(application, timeoutMs = 60_000) { true })
    }

    private fun enable(gps: Boolean, network: Boolean) {
        shadowOf(manager).setProviderEnabled(LocationManager.GPS_PROVIDER, gps)
        shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, network)
    }

    private fun deliver(location: Location) {
        shadowOf(manager).simulateLocation(location)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun fix(
        provider: String,
        accuracy: Float,
        elapsedMs: Long = SystemClock.elapsedRealtime(),
    ) = Location(provider).apply {
        latitude = 24.1
        longitude = 120.6
        this.accuracy = accuracy
        time = System.currentTimeMillis()
        elapsedRealtimeNanos = elapsedMs * 1_000_000
    }
}
