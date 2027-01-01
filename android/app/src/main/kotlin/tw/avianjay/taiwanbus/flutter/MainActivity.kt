package tw.avianjay.taiwanbus.flutter

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private var appLaunchChannel: MethodChannel? = null
    private var pendingLaunchPayload: Map<String, Any?>? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var pendingBackgroundLocationPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingLaunchPayload = AppLaunchConstants.extractLaunchPayload(intent)
        val wearSyncBridge = WearSyncBridge(this)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_INSTALLER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canRequestPackageInstalls" -> {
                    result.success(canRequestPackageInstalls())
                }

                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(null)
                }

                "installApk" -> {
                    handleInstallApk(call, result)
                }

                else -> result.notImplemented()
            }
        }

        appLaunchChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_LAUNCH_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeInitialLaunchAction" -> {
                        result.success(pendingLaunchPayload)
                        pendingLaunchPayload = null
                    }

                    "pushInstallation" -> result.success(
                        ForegroundTripInstallation.marker(this, create = true, push = true),
                    )
                    "foregroundTripInstallation" -> result.success(
                        ForegroundTripInstallation.marker(this, call.argument<Boolean>("create") == true),
                    )

                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HOME_INTEGRATION_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pinFavoriteShortcut", "pinStopShortcut" -> {
                    result.success(requestPinnedFavoriteShortcut(call))
                }

                "refreshFavoriteWidgets" -> {
                    FavoriteGroupWidgetSupport.requestRefreshAll(this)
                    result.success(null)
                }

                "setFavoriteWidgetAutoRefreshMinutes" -> {
                    val minutes = call.argument<Int>("minutes") ?: 0
                    FavoriteWidgetRefreshScheduler.sync(this, minutes)
                    result.success(null)
                }

                "setSmartRouteNotificationsEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    SmartRouteNotificationScheduler.sync(this, enabled)
                    result.success(null)
                }

                "getSmartRouteReminderLog" -> {
                    result.success(SmartRouteNotificationSupport.loadReminderLog(this))
                }

                "forgetSmartRouteReminders" -> {
                    SmartRouteNotificationSupport.forgetReminders(this)
                    result.success(null)
                }

                "isGooglePlayServicesAvailable" -> {
                    result.success(GooglePlayServices.isAvailable(this))
                }

                "setApplicationInForeground" -> {
                    val appInForeground = call.argument<Boolean>("appInForeground") ?: false
                    AppRuntimeStateStore.setAppInForeground(this, appInForeground)
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WEAR_OS_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (!wearSyncBridge.handle(call, result)) {
                result.notImplemented()
            }
        }

        // Tells Dart where the tracked trip stands (see TripPresence); Discord
        // presence on Android shows only while one is.
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TRIP_MONITOR_STATE_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                RouteTripMonitorService.tripPresenceListener = { presence ->
                    mainHandler.post { events?.success(presence.toEvent()) }
                }
                events?.success(RouteTripMonitorService.tripPresence.toEvent())
            }

            override fun onCancel(arguments: Any?) {
                RouteTripMonitorService.tripPresenceListener = null
            }
        })

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WEAR_OS_EVENTS_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                WearEventBridge.attach(events)
            }

            override fun onCancel(arguments: Any?) {
                WearEventBridge.detach()
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DISCORD_SOCIAL_SDK_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "init" -> result.success(initDiscordSocialSdk())
                "isDiscordInstalled" -> result.success(isDiscordInstalled())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TRIP_MONITOR_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestNotificationPermission" -> {
                    requestNotificationPermission(result)
                }

                "requestBackgroundLocationPermission" -> {
                    requestBackgroundLocationPermission(result)
                }

                "startOrUpdateTripMonitor" -> {
                    val session = call.argument<Map<String, Any?>>("session")
                    if (session == null) {
                        result.error("missing_session", "Trip monitor session is required.", null)
                        return@setMethodCallHandler
                    }
                    RouteTripMonitorService.startOrUpdate(this, session)
                    result.success(null)
                }

                "startTripMonitorChecked" -> {
                    val session = call.argument<Map<String, Any?>>("session")
                    if (session == null) {
                        result.error("missing_session", "Trip monitor session is required.", null)
                        return@setMethodCallHandler
                    }
                    startTripMonitorChecked(
                        session = session,
                        guardActiveTrip = call.argument<Boolean>("guardActiveTrip") ?: false,
                        replaceTripKey = call.argument<String>("replaceTripKey"),
                        result = result,
                    )
                }

                "getActiveTrip" -> {
                    result.success(RouteTripMonitorService.activeTrip(this)?.toMap())
                }

                "setTripMonitorAppInForeground" -> {
                    val appInForeground = call.argument<Boolean>("appInForeground") ?: true
                    RouteTripMonitorService.setAppInForeground(this, appInForeground)
                    result.success(null)
                }

                "pauseTripMonitor" -> {
                    val session = call.argument<Map<String, Any?>>("session")
                    val reason = call.argument<String>("reason") ?: "user"
                    RouteTripMonitorService.pause(this, session, reason)
                    result.success(null)
                }

                "resumeTripMonitor" -> {
                    RouteTripMonitorService.resume(this)
                    result.success(null)
                }

                "isTripMonitorPaused" -> {
                    val session = call.argument<Map<String, Any?>>("session")
                    val parsedSession = session?.let { RouteTripMonitorService.parseSessionPayload(it) }
                    result.success(
                        parsedSession?.let { AppRuntimeStateStore.isTripMonitorPausedFor(this, it) }
                            ?: false,
                    )
                }

                "getTripMonitorPauseState" -> {
                    result.success(AppRuntimeStateStore.loadPausedTripMonitor(this)?.toMap())
                }

                "stopTripMonitor" -> {
                    RouteTripMonitorService.stop(this)
                    result.success(null)
                }

                "releaseTripMonitor" -> {
                    call.argument<List<String>>("tripSessionIds")
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { RouteTripMonitorService.release(this, it) }
                    result.success(null)
                }

                "stopTripMonitorIfCurrent" -> {
                    call.argument<String>("tripKey")?.let { RouteTripMonitorService.stopIfCurrent(it) }
                    result.success(null)
                }

                "getAndroidDeviceInfo" -> {
                    result.success(getAndroidDeviceInfo())
                }

                "openNotificationChannelSettings" -> {
                    openNotificationChannelSettings()
                    result.success(null)
                }

                "openSamsungLiveNotificationSettings" -> {
                    result.success(openSamsungLiveNotificationSettings())
                }

                else -> result.notImplemented()
            }
        }
    }

    /**
     * Starts the trip monitor and answers with what became of the start —
     * not merely that it was sent. When the service does not say in time,
     * the answer is "unknown" and the app asks what is being tracked.
     */
    private fun startTripMonitorChecked(
        session: Map<String, Any?>,
        guardActiveTrip: Boolean,
        replaceTripKey: String?,
        result: MethodChannel.Result,
    ) {
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        val answered = AtomicBoolean(false)
        val token = UUID.randomUUID().toString()
        val timeout = Runnable {
            RouteTripMonitorService.abandonStartOutcome(token)
            if (answered.compareAndSet(false, true)) {
                result.success(mapOf("status" to "unknown"))
            }
        }
        RouteTripMonitorService.startChecked(
            context = this,
            session = session,
            token = token,
            guardActiveTrip = guardActiveTrip,
            replaceTripKey = replaceTripKey,
        ) { outcome ->
            handler.post {
                handler.removeCallbacks(timeout)
                if (answered.compareAndSet(false, true)) {
                    result.success(outcome.toMap())
                }
            }
        }
        handler.postDelayed(timeout, TRIP_START_OUTCOME_TIMEOUT_MS)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        val payload = AppLaunchConstants.extractLaunchPayload(intent) ?: return
        pendingLaunchPayload = payload
        appLaunchChannel?.invokeMethod("onLaunchAction", payload)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_BACKGROUND_LOCATION) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_BACKGROUND_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            pendingBackgroundLocationPermissionResult?.success(
                if (granted) "granted" else "denied",
            )
            pendingBackgroundLocationPermissionResult = null
            return
        }
        if (requestCode != REQUEST_CODE_POST_NOTIFICATIONS) {
            return
        }

        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingNotificationPermissionResult?.success(granted)
        pendingNotificationPermissionResult = null
    }

    // Loads the Discord Social SDK's native library and gives it this
    // activity, which the SDK binds Discord's RPC service through. Dart then
    // calls the C API over FFI. Reflection keeps builds without the AAR
    // compiling.
    private fun initDiscordSocialSdk(): Boolean {
        if (!BuildConfig.HAS_DISCORD_SDK) {
            return false
        }
        return runCatching {
            Class.forName("com.discord.socialsdk.DiscordSocialSdkInit")
                .getMethod("setEngineActivity", android.app.Activity::class.java)
                .invoke(null, this)
            true
        }.getOrElse { error ->
            android.util.Log.w("YABusDiscord", "Discord Social SDK init failed", error)
            false
        }
    }

    // Presence on Android only works through the Discord app. The SDK's
    // manifest already declares the com.discord package query.
    private fun isDiscordInstalled(): Boolean {
        if (!BuildConfig.HAS_DISCORD_SDK) {
            return false
        }
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(
                    DISCORD_PACKAGE,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(DISCORD_PACKAGE, 0)
            }
            true
        }.getOrDefault(false)
    }

    private fun canRequestPackageInstalls(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }

        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:$packageName"),
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    private fun openAppDetailsSettings() {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null),
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    private fun handleInstallApk(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        if (path.isNullOrBlank()) {
            result.error("missing_path", "APK path is required.", null)
            return
        }

        val apkFile = File(path)
        if (!apkFile.exists()) {
            result.error("missing_file", "APK file does not exist.", path)
            return
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            apkFile,
        )
        val installIntent = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
            data = apkUri
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        startActivity(installIntent)
        result.success(null)
    }

    private fun requestPinnedFavoriteShortcut(call: MethodCall): Boolean {
        val type = call.argument<String>("type")?.trim().orEmpty().ifBlank { "boarding" }
        val provider = call.argument<String>("provider")?.trim().orEmpty()
        if (provider.isEmpty()) {
            return false
        }

        val routeKey = call.argument<Int>("routeKey")
        val routeId = call.argument<String>("routeId")?.trim().orEmpty()
        val pathId = call.argument<Int>("pathId")
        // Stop ids can exceed Int (高雄's are 64-bit), and the channel decodes a
        // Dart int to Integer or Long depending on its magnitude, so both are
        // accepted rather than letting the larger ones read back as null.
        val stopId = call.argument<Number>("stopId")?.toLong()
        val routeName = call.argument<String>("routeName")?.trim().orEmpty()
        val stopName = call.argument<String>("stopName")?.trim().orEmpty()
        val stationId = call.argument<String>("stationId")?.trim().orEmpty()
        val stationName = call.argument<String>("stationName")?.trim().orEmpty()
        val shortcutId: String
        val shortLabel: String
        val longLabel: String
        val intent: Intent
        when (type) {
            "route" -> {
                if (routeKey == null || routeId.isEmpty()) return false
                shortcutId = "route_${provider}_${routeId}"
                shortLabel = routeName.ifBlank { routeId }
                longLabel = "${shortLabel} 路線"
                intent = AppLaunchConstants.createRouteDetailIntent(
                    context = this,
                    provider = provider,
                    routeKey = routeKey,
                    routeId = routeId,
                )
            }
            "station" -> {
                if (stationId.isEmpty()) return false
                shortcutId = "station_${provider}_${stationId}"
                shortLabel = stationName.ifBlank { stationId }
                longLabel = "${shortLabel} 站牌"
                intent = AppLaunchConstants.createStationDetailIntent(
                    context = this,
                    provider = provider,
                    stationId = stationId,
                )
            }
            else -> {
                if (routeKey == null || pathId == null || stopId == null) return false
                shortcutId = "boarding_${provider}_${routeKey}_${pathId}_${stopId}"
                shortLabel = when {
                    stopName.isNotBlank() -> stopName
                    routeName.isNotBlank() -> routeName
                    else -> "YABus"
                }
                longLabel = buildString {
                    append(if (routeName.isNotBlank()) routeName else "Route $routeKey")
                    if (stopName.isNotBlank()) {
                        append(" - ")
                        append(stopName)
                    }
                }
                intent = AppLaunchConstants.createRouteDetailIntent(
                    context = this,
                    provider = provider,
                    routeKey = routeKey,
                    routeId = routeId.takeIf { it.isNotEmpty() },
                    pathId = pathId,
                    stopId = stopId,
                )
            }
        }
        intent.apply {
            action = Intent.ACTION_VIEW
        }
        val shortcut = ShortcutInfoCompat.Builder(this, shortcutId)
            .setShortLabel(shortLabel.take(45))
            .setLongLabel(longLabel.take(100))
            .setIcon(IconCompat.createWithResource(this, R.mipmap.ic_launcher))
            .setIntent(intent)
            .build()

        return ShortcutManagerCompat.requestPinShortcut(this, shortcut, null)
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }

        pendingNotificationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_CODE_POST_NOTIFICATIONS,
        )
    }

    private fun requestBackgroundLocationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success("granted")
            return
        }
        if (
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_BACKGROUND_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success("granted")
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            openAppDetailsSettings()
            result.success("opened_settings")
            return
        }

        pendingBackgroundLocationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
            REQUEST_CODE_BACKGROUND_LOCATION,
        )
    }

    private fun getAndroidDeviceInfo(): Map<String, Any?> {
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "brand" to Build.BRAND,
            "sdkVersion" to Build.VERSION.SDK_INT,
            "samsungPlatformVersion" to samsungPlatformVersion(),
        )
    }

    private fun samsungPlatformVersion(): Int? {
        return runCatching {
            Build.VERSION::class.java
                .getField("SEM_PLATFORM_INT")
                .getInt(null)
        }.getOrNull()
    }

    private fun openNotificationChannelSettings() {
        val intent = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            putExtra(Settings.EXTRA_CHANNEL_ID, "trip_monitor")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    private fun openSamsungLiveNotificationSettings(): Boolean {
        val developerOptionsEnabled = runCatching {
            Settings.Global.getInt(
                contentResolver,
                Settings.Global.DEVELOPMENT_SETTINGS_ENABLED,
                0,
            ) == 1
        }.getOrDefault(false)
        val primaryAction = if (developerOptionsEnabled) {
            Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
        } else {
            Settings.ACTION_DEVICE_INFO_SETTINGS
        }

        return tryOpenSettingsAction(primaryAction) ||
            tryOpenSettingsAction(Settings.ACTION_SETTINGS)
    }

    private fun tryOpenSettingsAction(action: String): Boolean {
        return runCatching {
            startActivity(
                Intent(action).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
            true
        }.getOrDefault(false)
    }

    companion object {
        /** onStartCommand answers at once; this only covers a start never delivered. */
        private const val TRIP_START_OUTCOME_TIMEOUT_MS = 8_000L
        private const val UPDATE_INSTALLER_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/update_installer"
        private const val APP_LAUNCH_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/app_launch"
        private const val HOME_INTEGRATION_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/home_integration"
        private const val WEAR_OS_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/wear_os"
        private const val WEAR_OS_EVENTS_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/wear_os_events"
        private const val TRIP_MONITOR_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/trip_monitor"
        private const val DISCORD_SOCIAL_SDK_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/discord_social_sdk"
        private const val DISCORD_PACKAGE = "com.discord"
        private const val TRIP_MONITOR_STATE_CHANNEL =
            "tw.avianjay.taiwanbus.flutter/trip_monitor_state"
        private const val REQUEST_CODE_BACKGROUND_LOCATION = 900
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 901
    }
}
