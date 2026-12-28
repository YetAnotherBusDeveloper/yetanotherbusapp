import SwiftUI

/// One bus: how many stops away it is, then the stops from yours onwards.
struct ArrivalView: View {
  @EnvironmentObject private var model: WatchAppModel
  var favorite: WatchFavorite

  @State private var route: WatchRoute?
  @State private var paths: [WatchRealtimePath] = []
  @State private var updatedAt: Date?
  @State private var failed = false
  /// Opened from a search or Nearby, so saving it is the likely next step.
  @State private var offersSaving = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        if failed { StaleNote(updatedAt: updatedAt ?? model.updatedAt) }
        TimelineView(.periodic(from: .now, by: 1)) { context in
          ArrivalHeadline(arrival: arrival, date: context.date)
        }
        .padding(.horizontal, 6)
        if let path {
          let mine = path.stops.firstIndex { $0.id == favorite.stopId }
          if let mine, let away = arrival?.stopsAway, arrival?.eta.message == nil {
            ApproachStrip(nodes: WatchApproach.nodes(stops: path.stops.map(\.name), mine: mine, away: away))
          }
          if offersSaving {
            FavoriteButton(favorite: favorite, showsTitle: true).frame(maxWidth: .infinity)
          }
          StopRows(
            // Your stop and a few more; the full list is one tap away.
            stops: Array(path.stops[(mine ?? 0)...].prefix(5)),
            realtime: paths.first { $0.id == path.id }, highlighted: favorite.stopId
          ) { _ in nil }
          NavigationLink(value: WatchDestination.route(favorite)) {
            Label("所有站牌", systemImage: "list.bullet")
          }
          .frame(maxWidth: .infinity)
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
        if !offersSaving {
          FavoriteButton(favorite: favorite, showsTitle: true).frame(maxWidth: .infinity)
        }
      }
    }
    .onAppear { if !model.isFavorite(favorite) { offersSaving = true } }
    .navigationTitle { Text(favorite.title).foregroundStyle(WatchTheme.accent) }
    .liveRefresh(id: favorite) {
      try await refresh()
    } onResult: { error in
      failed = error != nil
    }
  }

  /// The saved direction, or the one that still has this stop if the route's
  /// directions were renumbered since it was saved.
  private var path: WatchRoutePath? {
    let paths = route?.paths ?? []
    return paths.first { $0.id == favorite.pathId }
      ?? paths.first { $0.stops.contains { $0.id == favorite.stopId } } ?? paths.first
  }

  private var arrival: WatchArrival? {
    let live = paths.first { $0.id == favorite.pathId }?.arrival(stopId: favorite.stopId)
      ?? paths.lazy.compactMap { $0.arrival(stopId: favorite.stopId) }.first
    return live ?? model.arrivals[favorite.id]
  }

  private func refresh() async throws {
    guard let id = favorite.routeId else { return }
    // Stops do not change during a visit, so they load once.
    async let stops = route == nil ? WatchBusAPI.route(id: id) : nil
    paths = try await WatchBusAPI.realtime(routeIds: [id])[id] ?? []
    if let loaded = try await stops { route = loaded }
    updatedAt = Date()
    // The card on the first screen must not show an older time than this one.
    if let arrival { model.record(arrival, for: favorite) }
  }
}

/// "還有 2 站", or the time when the bus has not been located yet.
private struct ArrivalHeadline: View {
  var arrival: WatchArrival?
  var date: Date

  var body: some View {
    let eta = arrival?.eta.usable(at: date)
    let level = eta?.level(at: date) ?? .none
    Group {
      if level == .message || level == .none {
        Text(eta?.text(at: date) ?? "--").font(.title3.bold()).foregroundStyle(.secondary)
      } else if level == .arriving {
        Text("進站中").font(.title2.bold()).foregroundStyle(WatchTheme.badge(.now))
      } else if arrival?.stopsAway == 0 {
        Text("下一站就到").font(.title2.bold()).foregroundStyle(.orange)
      } else if let away = arrival?.stopsAway {
        phrase(arrival?.isEstimated == true ? "約還有" : "還有", "\(away)", "站")
      } else if let seconds = eta?.remaining(at: date) {
        phrase("約", level == .now ? "\(seconds)" : "\(seconds / 60)", level == .now ? "秒" : "分")
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .opacity(eta?.isStale(at: date) == true ? 0.5 : 1)
    .accessibilityElement(children: .combine)
  }

  private func phrase(_ before: String, _ number: String, _ after: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(before)
      Text(number)
        .font(.system(size: 36, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.orange)
        .contentTransition(.numericText())
      Text(after)
    }
    .font(.title3)
  }
}

/// The stretch of road between the bus and your stop.
private struct ApproachStrip: View {
  var nodes: [WatchApproach.Node]

  var body: some View {
    VStack(spacing: 3) {
      HStack(spacing: 0) {
        ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
          dot(node).frame(maxWidth: .infinity, minHeight: 24)
        }
      }
      .background {
        Rectangle().fill(.white.opacity(0.25)).frame(height: 2).padding(.horizontal, 16)
      }
      HStack(spacing: 6) {
        ForEach(labels, id: \.self) { name in
          Text(name).frame(maxWidth: .infinity)
        }
      }
      .font(.caption2)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
    }
    .accessibilityHidden(true)
  }

  private var labels: [String] {
    nodes.compactMap { node in
      switch node {
      case .bus(let name), .mine(let name): return name
      case .stop, .skipped: return nil
      }
    }
  }

  @ViewBuilder
  private func dot(_ node: WatchApproach.Node) -> some View {
    switch node {
    case .bus:
      Image(systemName: "arrowtriangle.right.fill")
        .font(.system(size: 10))
        .frame(width: 24, height: 24)
        .background(.orange, in: .rect(cornerRadius: 7))
    case .mine: Circle().fill(WatchTheme.accent).frame(width: 15, height: 15)
    case .stop: Circle().fill(.gray).frame(width: 9, height: 9)
    case .skipped:
      Image(systemName: "ellipsis")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(.gray)
        .padding(.horizontal, 3)
        .background(.black)
    }
  }
}

/// Stops of one direction with live times. `destination` makes rows tappable.
struct StopList: View {
  var path: WatchRoutePath
  var realtime: WatchRealtimePath?
  var highlighted: Int64?
  var destination: (WatchRoutePath.Stop) -> WatchDestination?

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        StopRows(
          stops: path.stops, realtime: realtime, highlighted: highlighted, destination: destination
        )
      }
      .onAppear {
        if let highlighted { proxy.scrollTo(highlighted, anchor: .center) }
      }
    }
  }
}

struct StopRows: View {
  var stops: [WatchRoutePath.Stop]
  var realtime: WatchRealtimePath?
  var highlighted: Int64?
  var destination: (WatchRoutePath.Stop) -> WatchDestination?

  var body: some View {
    let live = Dictionary(
      (realtime?.stops ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
    )
    LazyVStack(spacing: 0) {
      ForEach(stops) { stop in
        if let target = destination(stop) {
          NavigationLink(value: target) { row(stop, live[stop.id]) }.buttonStyle(.plain)
        } else {
          row(stop, live[stop.id])
        }
      }
    }
  }

  private func row(_ stop: WatchRoutePath.Stop, _ live: WatchRealtimePath.Stop?) -> some View {
    let isMine = stop.id == highlighted
    let hasBus = live?.hasBus == true
    return HStack(spacing: 8) {
      Image(systemName: hasBus ? "bus.fill" : "circle.fill")
        .font(.system(size: hasBus ? 13 : 7))
        .foregroundStyle(hasBus ? Color.orange : isMine ? WatchTheme.accent : .secondary)
        .frame(width: 16)
      Text(stop.name)
        .font(isMine ? .body.bold() : .body)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
      Spacer(minLength: 0)
      ETABadge(eta: live?.eta)
    }
    .padding(.horizontal, 6)
    .frame(minHeight: 46)
    .background(alignment: .leading) {
      // Behind the dots, joining one row to the next.
      Rectangle().fill(.white.opacity(0.15)).frame(width: 2).padding(.leading, 13)
    }
    .background(isMine ? WatchTheme.brand.opacity(0.45) : .clear, in: .rect(cornerRadius: 14))
    .contentShape(Rectangle())
    .id(stop.id)
    .accessibilityElement(children: .combine)
  }
}
