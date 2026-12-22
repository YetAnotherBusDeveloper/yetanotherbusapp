import SwiftUI

/// A route's stops by direction. Tapping a stop opens its arrival screen,
/// where it can be saved as a favorite.
struct RouteView: View {
  var favorite: WatchFavorite

  @State private var route: WatchRoute?
  @State private var realtime: [WatchRealtimePath] = []
  @State private var pathId: Int?
  @State private var updatedAt: Date?
  @State private var failed = false

  private var path: WatchRoutePath? {
    route?.paths.first { $0.id == pathId ?? favorite.pathId } ?? route?.paths.first
  }

  var body: some View {
    Group {
      if let route, let path {
        VStack(spacing: 4) {
          if route.paths.count > 1 {
            Button {
              let index = route.paths.firstIndex(of: path) ?? 0
              pathId = route.paths[(index + 1) % route.paths.count].id
            } label: {
              Label("往 \(path.name)", systemImage: "arrow.left.arrow.right")
                .font(.footnote.bold())
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(WatchTheme.brand, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("切換方向")
          }
          if failed { StaleNote(updatedAt: updatedAt) }
          StopList(
            path: path, realtime: realtime.first { $0.id == path.id },
            highlighted: favorite.kind == .boarding ? favorite.stopId : nil
          ) { stop in
            .favorite(
              .boarding(
                provider: favorite.provider, routeId: route.id, routeName: favorite.title,
                pathId: path.id, pathName: path.name, stopId: stop.id, stopName: stop.name
              )
            )
          }
          .id(path.id)
        }
      } else if failed {
        StatusView(icon: "wifi.exclamationmark", title: "載入失敗", detail: "自動重試中")
      } else {
        ProgressView()
      }
    }
    .navigationTitle { Text(favorite.title).foregroundStyle(WatchTheme.accent) }
    .liveRefresh(id: favorite) {
      guard let id = favorite.routeId else { return }
      if route == nil { route = try await WatchBusAPI.route(id: id) }
      realtime = try await WatchBusAPI.realtime(routeIds: [id])[id] ?? []
      updatedAt = Date()
    } onResult: { error in
      failed = error != nil
    }
  }
}
