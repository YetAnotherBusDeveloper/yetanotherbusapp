import SwiftUI

/// Every route at a station, soonest first within each side.
struct StationView: View {
  enum Source: Hashable {
    case station(WatchFavorite)
    case stop(WatchStopResult)
  }

  var source: Source
  @State private var station: WatchStation?
  @State private var failed = false

  var body: some View {
    Group {
      if let station {
        StationRouteList(station: station)
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              FavoriteButton(
                favorite: .station(
                  provider: station.provider, id: station.id, name: station.name
                )
              )
            }
          }
      } else if failed {
        StatusView(icon: "wifi.exclamationmark", title: "載入失敗", detail: "自動重試中")
      } else {
        ProgressView()
      }
    }
    .liveRefresh(id: source) {
      switch source {
      case .station(let favorite):
        station = try await WatchBusAPI.station(
          id: favorite.stationId ?? "", provider: favorite.provider
        )
      case .stop(let stop):
        // Resolve once, then follow the station itself.
        if let station {
          self.station = try await WatchBusAPI.station(
            id: station.id, provider: station.provider
          )
        } else {
          station = try await WatchBusAPI.station(
            stopId: stop.rawStopId, provider: stop.provider
          )
        }
      }
    } onResult: { error in
      failed = error != nil
    }
  }
}

struct StationRouteList: View {
  var station: WatchStation

  var body: some View {
    let now = Date()
    let sides = station.sides.filter { !$0.routes.isEmpty }
    List {
      if sides.isEmpty { StatusView(icon: "bus", title: station.name, detail: "目前沒有路線") }
      ForEach(sides) { side in
        Section {
          ForEach(
            side.routes.sorted { $0.eta.sortValue(at: now) < $1.eta.sortValue(at: now) }
          ) { route in
            NavigationLink(value: destination(route)) {
              HStack {
                VStack(alignment: .leading, spacing: 0) {
                  Text(route.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                  if !route.pathName.isEmpty {
                    Text("往 \(route.pathName)")
                      .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                  }
                }
                Spacer(minLength: 0)
                ETABadge(eta: route.eta)
              }
            }
          }
        } header: {
          Text(sides.count > 1 ? "\(station.name) · \(side.label) 側" : station.name)
            .font(.headline)
            .foregroundStyle(WatchTheme.accent)
        }
      }
    }
  }

  private func destination(_ route: WatchStation.Route) -> WatchDestination {
    .favorite(
      .boarding(
        provider: route.routeId.count > 3 ? provider(for: route) : station.provider,
        routeId: route.routeId, routeName: route.name, pathId: route.pathId,
        pathName: route.pathName, stopId: route.stopId, stopName: station.name
      )
    )
  }

  /// A station can host routes of a neighbouring city, whose ids carry that
  /// city's code.
  private func provider(for route: WatchStation.Route) -> String {
    let code = route.routeId.prefix(3).lowercased()
    if code == "int" { return "inter" }
    return WatchCity.all.contains { $0.code == code } ? code : station.provider
  }
}
