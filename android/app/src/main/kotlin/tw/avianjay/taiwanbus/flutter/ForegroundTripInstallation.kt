package tw.avianjay.taiwanbus.flutter

import android.content.Context
import java.io.File
import java.util.UUID

/** A restored preferences file is not proof that this app installation opted in. */
internal object ForegroundTripInstallation {
    fun marker(context: Context, create: Boolean, push: Boolean = false): String? = runCatching {
        val directory = context.noBackupFilesDir ?: return null
        val file = File(directory, if (push) "push-installation-v1" else "foreground-trip-installation-v1")
        if (file.isFile && file.length() == 36L) {
            val existing = file.readText()
            if (runCatching { UUID.fromString(existing).toString() }.getOrNull() == existing) {
                return existing
            }
        }
        if (!create) return null
        UUID.randomUUID().toString().also { file.writeText(it) }
    }.getOrNull()
}
