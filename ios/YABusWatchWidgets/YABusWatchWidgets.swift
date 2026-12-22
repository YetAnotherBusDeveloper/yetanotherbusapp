import SwiftUI
import WidgetKit

@main
struct YABusWatchWidgetsBundle: WidgetBundle {
  var body: some Widget { NextBusWidget() }
}

struct NextBusWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "YABusNextBus", provider: NextBusProvider()) { entry in
      NextBusView(entry: entry)
        .containerBackground(for: .widget) { WatchTheme.brand.opacity(0.4) }
        .widgetURL(entry.url)
    }
    .configurationDisplayName("下一班公車")
    .description("顯示目前群組中最快到站的最愛。")
    .supportedFamilies([
      .accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline,
    ])
  }
}

struct NextBusEntry: TimelineEntry {
  var date: Date
  var favorite: WatchFavorite?
  var arrival: WatchArrival?

  /// Entries are planned minutes ahead, so a widget counts down for longer
  /// than the app does between its refreshes.
  static let countdown: TimeInterval = 15 * 60

  var title: String { arrival?.routeName ?? favorite?.title ?? "YABus" }
  var stop: String {
    favorite.map { $0.kind == .station ? $0.title : $0.stopName ?? "" } ?? "加入最愛站牌"
  }
  var time: String { arrival?.eta.text(at: date, cap: Self.countdown) ?? "--" }
  var url: URL? {
    guard let favorite else { return URL(string: "yabuswatch://favorites") }
    var components = URLComponents(string: "yabuswatch://favorite")
    components?.queryItems = [URLQueryItem(name: "id", value: favorite.id)]
    return components?.url
  }
}

struct NextBusProvider: TimelineProvider {
  static let sample = NextBusEntry(
    date: Date(),
    favorite: .boarding(
      provider: "tpe", routeId: "TPE157463", routeName: "307", pathId: 0, pathName: "撫遠街",
      stopId: 0, stopName: "捷運西門站"
    ),
    arrival: WatchArrival(eta: WatchETA(seconds: 300, referenceAt: Date()))
  )

  func placeholder(in context: Context) -> NextBusEntry { Self.sample }

  func getSnapshot(in context: Context, completion: @escaping (NextBusEntry) -> Void) {
    if context.isPreview { return completion(Self.sample) }
    Task { completion(await load().first ?? NextBusEntry(date: Date())) }
  }

  func getTimeline(
    in context: Context, completion: @escaping (Timeline<NextBusEntry>) -> Void
  ) {
    Task {
      // watchOS budgets widget refreshes; about four an hour is sustainable.
      let next = Date().addingTimeInterval(NextBusEntry.countdown)
      completion(Timeline(entries: await load(), policy: .after(next)))
    }
  }

  private func load() async -> [NextBusEntry] {
    let store = WatchFavoriteStore()
    let favorites = (store.currentGroup?.items ?? []).filter { $0.kind != .route }
    let now = Date()
    guard !favorites.isEmpty else { return [NextBusEntry(date: now)] }

    let arrivals = (try? await WatchBusAPI.arrivals(for: favorites)) ?? [:]
    return Self.entries(favorites: favorites, arrivals: arrivals, now: now)
  }

  /// One entry a minute, each showing whichever favorite is soonest then.
  static func entries(
    favorites: [WatchFavorite], arrivals: [String: WatchArrival], now: Date
  ) -> [NextBusEntry] {
    guard !arrivals.isEmpty else { return [NextBusEntry(date: now, favorite: favorites.first)] }
    return (0..<15).map { minute in
      let date = now.addingTimeInterval(TimeInterval(minute * 60))
      let upcoming = favorites.compactMap { favorite -> (WatchFavorite, WatchArrival, Int)? in
        guard
          let arrival = arrivals[favorite.id], let seconds = arrival.eta.seconds,
          arrival.eta.message == nil
        else { return nil }
        // Drop a bus a minute after it was due instead of showing it forever.
        let left = seconds - Int(date.timeIntervalSince(arrival.eta.referenceAt))
        return left > -60 ? (favorite, arrival, left) : nil
      }
      if let best = upcoming.min(by: { $0.2 < $1.2 }) {
        return NextBusEntry(date: date, favorite: best.0, arrival: best.1)
      }
      let fallback = favorites.first { arrivals[$0.id]?.eta.message != nil }
      return NextBusEntry(
        date: date, favorite: fallback ?? favorites.first,
        arrival: fallback.flatMap { arrivals[$0.id] }
      )
    }
  }
}

struct NextBusView: View {
  @Environment(\.widgetFamily) private var family
  var entry: NextBusEntry

  var body: some View {
    switch family {
    case .accessoryInline:
      Text("\(entry.title) \(entry.time)")
    case .accessoryCircular:
      VStack(spacing: 0) {
        Text(entry.title).font(.caption2.bold())
        Text(entry.time).font(.headline)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .padding(2)
    case .accessoryCorner:
      Image(systemName: "bus.fill")
        .font(.title3)
        .widgetLabel("\(entry.title) \(entry.time)")
    default:
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          Image(systemName: "bus.fill")
          Text(entry.title).bold()
          Text(entry.stop).foregroundStyle(.secondary)
        }
        .font(.footnote)
        .lineLimit(1)
        Text(entry.time).font(.title2.bold()).widgetAccentable().minimumScaleFactor(0.6)
        if let reference = entry.arrival?.eta.referenceAt {
          Text("\(reference, format: .dateTime.hour().minute()) 更新")
            .font(.caption2).foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
