package tw.avianjay.taiwanbus.flutter

private val etaMinutes = Regex("""\d+ 分""")

internal fun buildWaitingTripContent(
    stopName: String,
    etaText: String,
    hasDestination: Boolean,
): String {
    if (!etaMinutes.matches(etaText)) {
        return "$stopName · $etaText"
    }
    val stopLabel = if (hasDestination) "公車到 $stopName" else stopName
    return "$stopLabel 約 $etaText"
}

internal fun buildOnboardTripSubText(nearestStopName: String): String =
    "已上車 · 最近站牌 $nearestStopName"
