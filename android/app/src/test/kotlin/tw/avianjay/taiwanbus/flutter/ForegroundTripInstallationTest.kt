package tw.avianjay.taiwanbus.flutter

import android.app.Application
import java.io.File
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class ForegroundTripInstallationTest {
    @Test
    fun onlyOptInCreatesANonBackedUpMarker() {
        val app = RuntimeEnvironment.getApplication()
        val file = File(app.noBackupFilesDir, "foreground-trip-installation-v1")
        fun marker(create: Boolean = false) = ForegroundTripInstallation.marker(app, create)

        assertNull(marker())
        assertFalse(file.exists())
        val original = requireNotNull(marker(create = true))
        assertEquals(UUID.fromString(original).toString(), original)
        assertEquals(original, file.readText())
        assertEquals(original, marker())
        assertEquals(original, marker(create = true))
        file.writeText("invalid")
        assertNull(marker())
        assertNotEquals(original, requireNotNull(marker(create = true)))
    }
}
