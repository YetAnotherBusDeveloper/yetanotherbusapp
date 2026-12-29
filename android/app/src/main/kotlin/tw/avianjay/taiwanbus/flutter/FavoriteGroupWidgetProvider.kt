package tw.avianjay.taiwanbus.flutter

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import java.io.File
import java.net.HttpURLConnection
import java.net.URLEncoder
import java.net.URL
import java.util.Date
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

class FavoriteGroupWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        runCatching {
            FavoriteWidgetRefreshScheduler.syncFromPreferences(context)
        }
        FavoriteGroupWidgetSupport.updateWidgetsAsync(context, appWidgetIds)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action != FavoriteGroupWidgetSupport.ACTION_REFRESH_WIDGET) {
            return
        }

        val appWidgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            return
        }

        val pendingResult = goAsync()
        FavoriteGroupWidgetSupport.updateWidgetsAsync(
            context = context,
            appWidgetIds = intArrayOf(appWidgetId),
            showLoading = true,
            pendingResult = pendingResult,
        )
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        appWidgetIds.forEach { appWidgetId ->
            runCatching {
                FavoriteGroupWidgetSupport.deleteConfiguredGroup(context, appWidgetId)
            }
        }
        runCatching {
            FavoriteWidgetRefreshScheduler.syncFromPreferences(context)
        }
    }
}

object FavoriteGroupWidgetSupport {
    const val ACTION_REFRESH_WIDGET =
        "tw.avianjay.taiwanbus.flutter.action.REFRESH_FAVORITE_WIDGET"

    private const val WIDGET_PREFERENCES_NAME = "favorite_group_widget"
    private const val WIDGET_GROUP_KEY_PREFIX = "group_"
    private const val WIDGET_LAST_UPDATED_KEY_PREFIX = "last_updated_"
    private const val FLUTTER_PREFERENCES_NAME = "FlutterSharedPreferences"
    private const val FAVORITE_GROUPS_KEY = "flutter.favorite_groups"
    private const val FAVORITE_GROUPS_FALLBACK_KEY = "favorite_groups"
    private const val MAX_WIDGET_ITEMS = 6
    private const val API_BASE_URL = "https://bus.avianjay.sbs"

    private val executor = Executors.newSingleThreadExecutor()

    // WorkManager calls updateWidgetsNow outside the receiver's executor.
    // Claim each widget before fetching, then publish only if still current.
    // Never hold the lock across the network requests.
    private val activeRefreshes = mutableMapOf<Int, Any>()

    fun saveConfiguredGroup(context: Context, appWidgetId: Int, groupName: String) {
        synchronized(activeRefreshes) {
            val editor = widgetPreferences(context).edit()
            if (loadConfiguredGroup(context, appWidgetId) != groupName) {
                activeRefreshes.remove(appWidgetId)
                editor.remove(widgetLastUpdatedKey(appWidgetId))
            }
            editor.putString(widgetGroupKey(appWidgetId), groupName).apply()
        }
    }

    fun loadConfiguredGroup(context: Context, appWidgetId: Int): String? {
        return widgetPreferences(context).getString(widgetGroupKey(appWidgetId), null)
    }

    fun deleteConfiguredGroup(context: Context, appWidgetId: Int) {
        synchronized(activeRefreshes) {
            activeRefreshes.remove(appWidgetId)
            widgetPreferences(context)
                .edit()
                .remove(widgetGroupKey(appWidgetId))
                .remove(widgetLastUpdatedKey(appWidgetId))
                .apply()
        }
    }

    fun loadFavoriteGroupNames(context: Context): List<String> {
        return loadFavoriteGroups(context).keys.sorted()
    }

    fun requestRefreshAll(context: Context) {
        val appWidgetManager = AppWidgetManager.getInstance(context)
        val appWidgetIds = appWidgetManager.getAppWidgetIds(
            ComponentName(context, FavoriteGroupWidgetProvider::class.java),
        )
        if (appWidgetIds.isNotEmpty()) {
            updateWidgetsAsync(context, appWidgetIds, showLoading = true)
        }
    }

    fun updateWidgetsAsync(
        context: Context,
        appWidgetIds: IntArray,
        showLoading: Boolean = false,
        pendingResult: BroadcastReceiver.PendingResult? = null,
    ) {
        val appContext = context.applicationContext
        val appWidgetManager = AppWidgetManager.getInstance(appContext)
        if (showLoading) {
            appWidgetIds.forEach { appWidgetId ->
                runCatching {
                    // Update only the status, keeping the previous arrivals visible.
                    appWidgetManager.partiallyUpdateAppWidget(
                        appWidgetId,
                        buildLoadingRemoteViews(appContext, appWidgetId),
                    )
                }
            }
        }

        val submitted = runCatching {
            executor.execute {
                try {
                    updateWidgetsNow(appContext, appWidgetIds)
                } catch (_: Exception) {
                    // Errors are rendered per widget. Repainting the whole
                    // batch here could undo a newer, successful refresh.
                } finally {
                    pendingResult?.finish()
                }
            }
        }
        if (submitted.isFailure) {
            pendingResult?.finish()
        }
    }

    fun updateWidgetsNow(
        context: Context,
        appWidgetIds: IntArray,
    ) = updateWidgetsNow(context, appWidgetIds) { it.openConnection() as HttpURLConnection }

    internal fun updateWidgetsNow(
        context: Context,
        appWidgetIds: IntArray,
        openConnection: (URL) -> HttpURLConnection,
    ) {
        val appWidgetManager = AppWidgetManager.getInstance(context)
        appWidgetIds.forEach { appWidgetId ->
            val request = Any()
            synchronized(activeRefreshes) { activeRefreshes[appWidgetId] = request }
            val renderResult = runCatching {
                buildWidgetRenderResult(context, appWidgetId, openConnection)
            }.recoverCatching {
                WidgetRenderResult(
                    views = buildErrorRemoteViews(context, appWidgetId),
                    updateTimestamp = false,
                )
            }.getOrNull()

            synchronized(activeRefreshes) {
                if (activeRefreshes[appWidgetId] !== request) return@forEach
                activeRefreshes.remove(appWidgetId)
                if (renderResult == null) return@forEach
                runCatching {
                    val timestamp = if (renderResult.updateTimestamp) System.currentTimeMillis() else null
                    if (timestamp != null) {
                        renderResult.views.setTextViewText(
                            R.id.favorite_widget_updated_at,
                            formatLastUpdated(context, timestamp),
                        )
                    }
                    appWidgetManager.updateAppWidget(appWidgetId, renderResult.views)
                    if (timestamp != null) saveLastUpdated(context, appWidgetId, timestamp)
                }
            }
        }
    }

    private fun buildErrorRemoteViews(context: Context, appWidgetId: Int): RemoteViews {
        val title = runCatching {
            loadConfiguredGroup(context, appWidgetId)
        }.getOrNull() ?: "YABus"
        return buildBaseRemoteViews(context, appWidgetId, title).apply {
            setViewVisibility(R.id.favorite_widget_empty, View.VISIBLE)
            setTextViewText(R.id.favorite_widget_empty, "更新失敗，請點右上角重試。")
        }
    }

    private fun buildWidgetRenderResult(
        context: Context,
        appWidgetId: Int,
        openConnection: (URL) -> HttpURLConnection,
    ): WidgetRenderResult {
        val groupName = loadConfiguredGroup(context, appWidgetId)
        return when {
            groupName.isNullOrBlank() -> {
                WidgetRenderResult(
                    views = buildBaseRemoteViews(context, appWidgetId, "YABus").apply {
                        setViewVisibility(R.id.favorite_widget_empty, View.VISIBLE)
                        setTextViewText(R.id.favorite_widget_empty, "點一下設定這個小工具。")
                    },
                    updateTimestamp = false,
                )
            }

            else -> {
                val items = loadFavoriteGroups(context)[groupName]
                if (items == null) {
                    WidgetRenderResult(
                        views = buildBaseRemoteViews(context, appWidgetId, groupName).apply {
                            setViewVisibility(R.id.favorite_widget_empty, View.VISIBLE)
                            setTextViewText(
                                R.id.favorite_widget_empty,
                                "這個最愛群組已不存在。",
                            )
                        },
                        updateTimestamp = false,
                    )
                } else {
                    buildContentRemoteViews(context, appWidgetId, groupName, items, openConnection)
                }
            }
        }
    }

    private fun buildLoadingRemoteViews(context: Context, appWidgetId: Int): RemoteViews {
        return RemoteViews(context.packageName, R.layout.favorite_group_widget).apply {
            setTextViewText(
                R.id.favorite_widget_updated_at,
                "${formatLastUpdated(context, loadLastUpdated(context, appWidgetId))} · 更新中...",
            )
        }
    }

    internal fun buildContentRemoteViews(
        context: Context,
        appWidgetId: Int,
        groupName: String,
        items: List<FavoriteWidgetItem>,
        openConnection: (URL) -> HttpURLConnection,
    ): WidgetRenderResult {
        val views = buildBaseRemoteViews(context, appWidgetId, groupName)
        if (items.isEmpty()) {
            views.setViewVisibility(R.id.favorite_widget_empty, View.VISIBLE)
            views.setTextViewText(R.id.favorite_widget_empty, "這個群組目前還沒有收藏。")
            return WidgetRenderResult(views, updateTimestamp = true)
        }

        val visibleItems = items.take(MAX_WIDGET_ITEMS)
        val boardingItems = visibleItems.filter { it.type == "boarding" }
        val liveStopsByRoute = linkedMapOf<String, Map<String, WidgetLiveStop>>()
        val failedRoutes = mutableSetOf<String>()
        val failedStations = mutableSetOf<String>()
        var successfulFetches = 0
        boardingItems.associateBy(::routeRequestKey).forEach { (requestKey, item) ->
            val fetchResult = fetchLiveStopMap(context, item, openConnection)
            if (fetchResult.success) {
                successfulFetches += 1
            } else {
                failedRoutes += requestKey
            }
            liveStopsByRoute[requestKey] = fetchResult.liveStops
        }
        val stationArrivals = linkedMapOf<String, WidgetStationArrival?>()
        visibleItems.filter { it.type == "station" }.associateBy(::stationRequestKey).forEach { (requestKey, item) ->
            val fetchResult = fetchStationArrival(item, openConnection)
            if (fetchResult.success) successfulFetches += 1
            else failedStations += requestKey
            stationArrivals[requestKey] = fetchResult.arrival
        }

        views.removeAllViews(R.id.favorite_widget_items_container)
        visibleItems.forEach { item ->
            val incomplete = when (item.type) {
                "boarding" -> routeRequestKey(item) in failedRoutes
                "station" -> stationRequestKey(item) in failedStations
                else -> false
            }
            val liveStop = if (item.type == "boarding") {
                liveStopsByRoute[routeRequestKey(item)]?.get("${item.pathId}:${item.stopId}")
            } else {
                stationArrivals[stationRequestKey(item)]?.stop
            }
            // One request can serve multiple saved stops. Keep any usable row,
            // but report an incomplete refresh and retain the last good time.
            val fetchFailed = incomplete && liveStop == null
            val stationArrival = stationArrivals[stationRequestKey(item)]
            val itemViews = RemoteViews(context.packageName, R.layout.favorite_group_widget_item)
            itemViews.setTextViewText(
                R.id.favorite_widget_item_eta,
                if (fetchFailed) "更新失敗" else widgetEtaText(liveStop?.sec, liveStop?.msg),
            )
            itemViews.setTextViewText(
                R.id.favorite_widget_item_route,
                when (item.type) {
                    "route" -> item.routeName.ifBlank { item.routeId ?: "路線" }
                    "station" -> item.stationName.ifBlank { item.stationId }
                    else -> item.routeName.ifBlank { "路線 ${item.routeKey}" }
                },
            )
            itemViews.setTextViewText(
                R.id.favorite_widget_item_stop,
                when (item.type) {
                    "route" -> item.routeDescription.orEmpty().ifBlank { item.provider.uppercase() }
                    "station" -> stationArrival?.let { "${it.routeName} · ${it.sideLabel} 側" }
                        ?: if (fetchFailed) "無法取得班次，請重試" else "目前沒有即將抵達班次"
                    else -> item.stopName.ifBlank { "站牌 ${item.stopId}" }
                },
            )
            itemViews.setTextViewText(
                R.id.favorite_widget_item_note,
                when (item.type) {
                    "route" -> "路線收藏"
                    "station" -> liveStop?.vehicleId ?: "整站"
                    else -> liveStop?.vehicleId ?: ""
                },
            )
            itemViews.setOnClickPendingIntent(
                R.id.favorite_widget_item_root,
                createItemPendingIntent(context, item),
            )
            views.addView(R.id.favorite_widget_items_container, itemViews)
        }

        val hasFailures = failedRoutes.isNotEmpty() || failedStations.isNotEmpty()
        if (hasFailures) {
            views.setViewVisibility(R.id.favorite_widget_empty, View.VISIBLE)
            views.setTextViewText(R.id.favorite_widget_empty, "部分資料更新失敗，請點右上角重試。")
        }
        return WidgetRenderResult(
            views = views,
            // The timestamp describes the last complete refresh, not partial success.
            updateTimestamp = successfulFetches > 0 && !hasFailures,
        )
    }

    private fun buildBaseRemoteViews(
        context: Context,
        appWidgetId: Int,
        title: String,
    ): RemoteViews {
        return RemoteViews(context.packageName, R.layout.favorite_group_widget).apply {
            setTextViewText(R.id.favorite_widget_title, title)
            setTextViewText(
                R.id.favorite_widget_updated_at,
                formatLastUpdated(context, loadLastUpdated(context, appWidgetId)),
            )
            setOnClickPendingIntent(
                R.id.favorite_widget_header,
                createOpenFavoritesPendingIntent(context, appWidgetId, title),
            )
            setOnClickPendingIntent(
                R.id.favorite_widget_refresh,
                createRefreshPendingIntent(context, appWidgetId),
            )
            removeAllViews(R.id.favorite_widget_items_container)
            setViewVisibility(R.id.favorite_widget_empty, View.GONE)
        }
    }

    private fun createRefreshPendingIntent(
        context: Context,
        appWidgetId: Int,
    ): PendingIntent {
        val intent = Intent(context, FavoriteGroupWidgetProvider::class.java).apply {
            action = ACTION_REFRESH_WIDGET
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            data = Uri.parse("yabus://widget/$appWidgetId/refresh")
        }
        return PendingIntent.getBroadcast(
            context,
            appWidgetId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun createOpenFavoritesPendingIntent(
        context: Context,
        appWidgetId: Int,
        groupName: String,
    ): PendingIntent {
        val intent = AppLaunchConstants.createFavoritesGroupIntent(context, groupName).apply {
            data = Uri.parse("yabus://widget/$appWidgetId/group/${Uri.encode(groupName)}")
        }
        return PendingIntent.getActivity(
            context,
            appWidgetId * 17,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** The tap intent for one widget row. Internal so a test can read it back. */
    internal fun createItemPendingIntent(
        context: Context,
        item: FavoriteWidgetItem,
    ): PendingIntent {
        val requestCode = item.identity.hashCode()
        val intent = when (item.type) {
            "station" -> AppLaunchConstants.createStationDetailIntent(
                context = context,
                provider = item.provider,
                stationId = item.stationId,
            ).apply {
                data = Uri.parse("yabus://station/${item.provider}/${Uri.encode(item.stationId)}")
            }
            else -> AppLaunchConstants.createRouteDetailIntent(
                context = context,
                provider = item.provider,
                routeKey = item.routeKey,
                routeId = item.routeId,
                pathId = item.pathId.takeIf { item.type == "boarding" },
                // The full-width id, not the folded one: Flutter compares this
                // against the ids its own stop models carry, and a folded
                // 高雄 id matches nothing there.
                stopId = item.launchStopId.takeIf { item.type == "boarding" },
                destinationPathId = item.destinationPathId,
                destinationStopId = item.launchDestinationStopId,
            ).apply {
                data = Uri.parse(
                    "yabus://route/${item.provider}/${item.routeKey}/${Uri.encode(item.routeId.orEmpty())}",
                )
            }
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    internal fun loadFavoriteGroups(context: Context): Map<String, List<FavoriteWidgetItem>> {
        val preferences = context.getSharedPreferences(
            FLUTTER_PREFERENCES_NAME,
            Context.MODE_PRIVATE,
        )
        val raw = runCatching {
            preferences.getString(FAVORITE_GROUPS_KEY, null)
                ?: preferences.getString(FAVORITE_GROUPS_FALLBACK_KEY, null)
        }.getOrNull()
        return parseFavoriteGroups(raw)
    }

    /** Reads the favourites Dart saved. Internal so a test can feed it a config. */
    internal fun parseFavoriteGroups(raw: String?): Map<String, List<FavoriteWidgetItem>> {
        val root = try {
            JSONObject(raw ?: return emptyMap())
        } catch (_: Exception) {
            return emptyMap()
        }

        val result = linkedMapOf<String, List<FavoriteWidgetItem>>()
        root.keys().forEach { groupName ->
            val groupItems = mutableListOf<FavoriteWidgetItem>()
            val groupArray = root.optJSONArray(groupName) ?: JSONArray()
            for (index in 0 until groupArray.length()) {
                val item = groupArray.optJSONObject(index) ?: continue
                val type = item.optString("type", "boarding").trim().ifEmpty { "boarding" }
                val routeKey = item.optInt("routeKey", 0)
                // The config is written by Dart with the id as Dart holds it,
                // which exceeds Int for 高雄. It is needed twice, as two
                // different numbers: folded the way the live feed is, for the
                // ETA lookup; and at full width, for the tap that launches
                // back into Flutter.
                val dartStopId = item.opt("stopId")
                val stopId = foldStopId(dartStopId)
                val routeId = item.optString("routeId", "").trim().takeIf { it.isNotEmpty() }
                val stationId = item.optString("stationId", "").trim()
                val valid = when (type) {
                    "route" -> routeKey > 0 && routeId != null
                    "station" -> stationId.isNotEmpty()
                    "boarding" -> routeKey > 0 && stopId > 0
                    else -> false
                }
                if (!valid) {
                    continue
                }
                val dartDestinationStopId = item.opt("destinationStopId")
                val hasDestination = foldStopId(dartDestinationStopId) > 0
                groupItems += FavoriteWidgetItem(
                    type = type,
                    provider = item.optString("provider", "twn"),
                    routeKey = routeKey,
                    pathId = item.optInt("pathId", 0),
                    stopId = stopId,
                    launchStopId = launchStopId(dartStopId).takeIf { stopId > 0 },
                    routeId = routeId,
                    routeName = item.optString("routeName", ""),
                    routeDescription = item.optString("routeDescription", "")
                        .trim()
                        .takeIf { it.isNotEmpty() },
                    stopName = item.optString("stopName", ""),
                    stationId = stationId,
                    stationName = item.optString("stationName", ""),
                    destinationPathId = if (hasDestination) {
                        item.optInt("destinationPathId", item.optInt("pathId", 0))
                    } else {
                        null
                    },
                    launchDestinationStopId = launchStopId(dartDestinationStopId)
                        .takeIf { hasDestination },
                    destinationStopName = item.optString("destinationStopName", "")
                        .trim()
                        .takeIf { it.isNotEmpty() },
                )
            }
            result[groupName] = groupItems
        }
        return result
    }

    private fun fetchStationArrival(
        item: FavoriteWidgetItem,
        openConnection: (URL) -> HttpURLConnection,
    ): WidgetStationFetchResult {
        if (item.stationId.isBlank() || item.provider.isBlank()) {
            return WidgetStationFetchResult(success = false, arrival = null)
        }
        var connection: HttpURLConnection? = null
        return try {
            val encodedStationId = URLEncoder.encode(item.stationId, Charsets.UTF_8.name())
            val encodedCity = URLEncoder.encode(item.provider.uppercase(), Charsets.UTF_8.name())
            connection = openConnection(
                URL("$API_BASE_URL/api/v1/stations/$encodedStationId/passby?city=$encodedCity"),
            )
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.requestMethod = "GET"
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("User-Agent", NativeApiUserAgent.value())
            connection.doInput = true
            connection.useCaches = false
            if (connection.responseCode !in 200..299) {
                return WidgetStationFetchResult(success = false, arrival = null)
            }
            val root = JSONObject(
                connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() },
            )
            // Only a real array (including []) means the server answered.
            // A 2xx error envelope must not advance the last good update.
            val sides = root.getJSONArray("sides")
            var complete = true
            var bestEta: Int? = null
            var best: WidgetStationArrival? = null
            for (sideIndex in 0 until sides.length()) {
                val side = sides.optJSONObject(sideIndex)
                val routes = side?.optJSONArray("routes")
                if (routes == null) {
                    complete = false
                    continue
                }
                val sideLabel = side.optString("label", "?").trim().ifEmpty { "?" }
                for (routeIndex in 0 until routes.length()) {
                    val route = routes.optJSONObject(routeIndex)
                    if (route == null || !hasValidEstimate(route)) {
                        complete = false
                        continue
                    }
                    val eta = toIntOrNull(route.opt("eta")) ?: continue
                    if (eta < 0 || (bestEta != null && eta >= bestEta)) continue
                    val message = route.optString("message", "")
                        .trim()
                        .takeIf { it.isNotEmpty() }
                    bestEta = eta
                    best = WidgetStationArrival(
                        routeName = route.optString("route_name", "路線").trim()
                            .ifEmpty { "路線" },
                        sideLabel = sideLabel,
                        stop = WidgetLiveStop(
                            sec = eta,
                            msg = message,
                            vehicleId = firstVehicleId(route.optJSONArray("buses")),
                        ),
                    )
                }
            }
            WidgetStationFetchResult(success = complete, arrival = best)
        } catch (_: Exception) {
            WidgetStationFetchResult(success = false, arrival = null)
        } finally {
            connection?.disconnect()
        }
    }

    private fun fetchLiveStopMap(
        context: Context,
        item: FavoriteWidgetItem,
        openConnection: (URL) -> HttpURLConnection,
    ): WidgetRouteFetchResult {
        val failure = WidgetRouteFetchResult(success = false, liveStops = emptyMap())
        val routeId = runCatching { resolveRouteId(context, item) }.getOrNull()
            ?: return failure
        var connection: HttpURLConnection? = null
        return try {
            val encodedRouteId = URLEncoder.encode(routeId, Charsets.UTF_8.name())
            connection = openConnection(URL("$API_BASE_URL/api/v1/routes/$encodedRouteId/realtime"))
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.requestMethod = "GET"
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("User-Agent", NativeApiUserAgent.value())
            connection.doInput = true
            connection.useCaches = false
            if (connection.responseCode !in 200..299) {
                return failure
            }
            val jsonText = connection.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
                reader.readText()
            }
            parseLiveStopMap(jsonText)
        } catch (_: Exception) {
            failure
        } finally {
            connection?.disconnect()
        }
    }

    private fun resolveRouteId(
        context: Context,
        item: FavoriteWidgetItem,
    ): String? {
        val explicitRouteId = item.routeId?.trim()
        if (!explicitRouteId.isNullOrEmpty()) {
            return explicitRouteId
        }
        return queryRouteIdFromDatabase(context, item.provider, item.routeKey)
    }

    private fun queryRouteIdFromDatabase(
        context: Context,
        provider: String,
        routeKey: Int,
    ): String? {
        val databaseFile = resolveDatabaseFile(context, provider) ?: return null
        if (!databaseFile.exists()) {
            return null
        }

        val database = try {
            SQLiteDatabase.openDatabase(
                databaseFile.path,
                null,
                SQLiteDatabase.OPEN_READONLY,
            )
        } catch (_: Exception) {
            return null
        }

        return try {
            database.rawQuery(
                "SELECT route_id FROM routes WHERE route_key = ? LIMIT 1",
                arrayOf(routeKey.toString()),
            ).use { cursor ->
                if (!cursor.moveToFirst()) {
                    null
                } else {
                    cursor.getString(0)
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() }
                }
            }
        } catch (_: Exception) {
            // Schema mismatch or a database mid-download must degrade to
            // "no live data", not crash the widget host process.
            null
        } finally {
            runCatching { database.close() }
        }
    }

    private fun resolveDatabaseFile(context: Context, provider: String): File? {
        val filesParent = context.filesDir.parentFile ?: return null
        val candidates = listOf(
            File(filesParent, "app_flutter/.yabus_backend/bus_${provider}_v2.sqlite"),
            File(context.filesDir, ".yabus_backend/bus_${provider}_v2.sqlite"),
            File(filesParent, "app_flutter/.taiwanbus/bus_${provider}.sqlite"),
            File(context.filesDir, ".taiwanbus/bus_${provider}.sqlite"),
        )
        return candidates.firstOrNull { it.exists() } ?: candidates.first()
    }

    private fun parseLiveStopMap(jsonText: String): WidgetRouteFetchResult {
        // As for stations, absent or malformed data is not a successful empty feed.
        val paths = JSONObject(jsonText).getJSONArray("paths")
        val result = mutableMapOf<String, WidgetLiveStop>()
        var complete = true

        for (index in 0 until paths.length()) {
            val pathObject = paths.optJSONObject(index)
            val pathId = toIntOrNull(pathObject?.opt("pathid"))
            val stops = pathObject?.optJSONArray("stops")
            if (pathId == null || stops == null) {
                complete = false
                continue
            }
            for (stopIndex in 0 until stops.length()) {
                val stopObject = stops.optJSONObject(stopIndex)
                val stopId = parseStopId(stopObject?.opt("stopid"))
                if (stopId <= 0 || stopObject == null || !hasValidEstimate(stopObject)) {
                    complete = false
                    continue
                }
                val message = stopObject.opt("message")
                    ?.toString()
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
                result["$pathId:$stopId"] = WidgetLiveStop(
                    sec = toIntOrNull(stopObject.opt("eta")),
                    msg = message,
                    vehicleId = firstVehicleId(stopObject.optJSONArray("buses")),
                )
            }
        }

        return WidgetRouteFetchResult(success = complete, liveStops = result)
    }

    // A null ETA means no estimate. Some providers send only a status message.
    private fun hasValidEstimate(row: JSONObject): Boolean {
        if (row.has("eta")) return row.isNull("eta") || toIntOrNull(row.opt("eta")) != null
        return !(row.opt("message") as? String).isNullOrBlank()
    }

    private fun parseStopId(raw: Any?): Int = when (raw) {
        // JSONObject uses a Double for fractions and numbers that overflow Long.
        // Folding first would truncate 1.5 to stop 1 and could overwrite its ETA.
        // Keep full-width Long IDs and providers' alphanumeric strings intact.
        is Double -> raw.takeIf {
            it > 0 && it < Long.MAX_VALUE.toDouble() && it % 1.0 == 0.0
        }?.let(::foldStopId) ?: 0
        is Number, is String -> foldStopId(raw)
        else -> 0
    }

    private fun toIntOrNull(raw: Any?): Int? {
        return when (raw) {
            // JSONObject can return a Long or Double. Narrowing first can
            // turn an overflow or a fractional estimate into an arriving bus.
            is Number -> raw.toDouble().takeIf {
                it >= Int.MIN_VALUE && it <= Int.MAX_VALUE && it % 1.0 == 0.0
            }?.toInt()
            else -> raw?.toString()?.trim()?.toIntOrNull()
        }
    }

    private fun firstVehicleId(buses: JSONArray?): String? {
        if (buses == null) {
            return null
        }
        for (index in 0 until buses.length()) {
            val busObject = buses.optJSONObject(index) ?: continue
            val vehicleId = busObject.opt("id")
                ?.toString()
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?: busObject.opt("vehicle_id")
                    ?.toString()
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() }
                ?: busObject.opt("plate")
                    ?.toString()
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() }
            if (vehicleId != null) {
                return vehicleId
            }
        }
        return null
    }

    private fun formatLastUpdated(
        context: Context,
        timestamp: Long?,
    ): String {
        if (timestamp == null) {
            return "上次更新 --"
        }
        val formatter = DateFormat.getTimeFormat(context)
        return "上次更新 ${formatter.format(Date(timestamp))}"
    }

    private fun routeRequestKey(item: FavoriteWidgetItem): String {
        return item.routeId?.takeIf { it.isNotBlank() }?.let { "${item.provider}:$it" }
            ?: "${item.provider}:${item.routeKey}"
    }

    private fun stationRequestKey(item: FavoriteWidgetItem): String {
        return "${item.provider}:${item.stationId}"
    }

    private fun saveLastUpdated(context: Context, appWidgetId: Int, timestamp: Long) {
        widgetPreferences(context)
            .edit()
            .putLong(widgetLastUpdatedKey(appWidgetId), timestamp)
            .apply()
    }

    private fun loadLastUpdated(context: Context, appWidgetId: Int): Long? {
        val preferences = widgetPreferences(context)
        if (!preferences.contains(widgetLastUpdatedKey(appWidgetId))) {
            return null
        }
        return preferences.getLong(widgetLastUpdatedKey(appWidgetId), 0L)
    }

    private fun widgetPreferences(context: Context): SharedPreferences {
        return context.getSharedPreferences(WIDGET_PREFERENCES_NAME, Context.MODE_PRIVATE)
    }

    private fun widgetGroupKey(appWidgetId: Int): String {
        return "$WIDGET_GROUP_KEY_PREFIX$appWidgetId"
    }

    private fun widgetLastUpdatedKey(appWidgetId: Int): String {
        return "$WIDGET_LAST_UPDATED_KEY_PREFIX$appWidgetId"
    }
}

data class FavoriteWidgetItem(
    val type: String,
    val provider: String,
    val routeKey: Int,
    val pathId: Int,
    /** Folded, as the live feeds are: only usable for looking up ETAs. */
    val stopId: Int,
    /** Full-width, as Flutter holds it: what a tap is launched with. */
    val launchStopId: Long?,
    val routeId: String?,
    val routeName: String,
    val routeDescription: String?,
    val stopName: String,
    val stationId: String,
    val stationName: String,
    val destinationPathId: Int?,
    val launchDestinationStopId: Long?,
    val destinationStopName: String?,
) {
    val identity: String
        get() = when (type) {
            "route" -> "route:$provider:${routeId.orEmpty()}"
            "station" -> "station:$provider:$stationId"
            else -> "boarding:$provider:$routeKey:$pathId:$stopId"
        }
}

data class WidgetStationArrival(
    val routeName: String,
    val sideLabel: String,
    val stop: WidgetLiveStop,
)

data class WidgetStationFetchResult(
    val success: Boolean,
    val arrival: WidgetStationArrival?,
)

data class WidgetLiveStop(
    val sec: Int?,
    val msg: String?,
    val vehicleId: String?,
)

data class WidgetRouteFetchResult(
    val success: Boolean,
    val liveStops: Map<String, WidgetLiveStop>,
)

data class WidgetRenderResult(
    val views: RemoteViews,
    val updateTimestamp: Boolean,
)
