import SwiftUI

struct RootView: View {
  @EnvironmentObject private var model: WatchAppModel

  var body: some View {
    NavigationStack(path: $model.path) {
      TabView(selection: $model.tab) {
        FavoritesView().tag(WatchTab.favorites)
        NearbyView().tag(WatchTab.nearby)
        SearchView().tag(WatchTab.search)
      }
      .tabViewStyle(.verticalPage)
      .navigationDestination(for: WatchDestination.self) { destination in
        switch destination {
        case .favorite(let favorite): ArrivalView(favorite: favorite)
        case .route(let favorite): RouteView(favorite: favorite)
        case .station(let favorite): StationView(source: .station(favorite))
        case .stop(let stop): StationView(source: .stop(stop))
        case .search(let query): SearchResultsView(query: query)
        }
      }
    }
  }
}

/// Centered message used for empty, loading and failed states.
struct StatusView: View {
  var icon: String
  var title: String
  var detail: String?

  var body: some View {
    VStack(spacing: 4) {
      Image(systemName: icon).font(.title2).foregroundStyle(WatchTheme.accent)
      Text(title).font(.headline)
      if let detail {
        Text(detail).font(.footnote).foregroundStyle(.secondary)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
  }
}

/// Colored arrival time, counting down every second between refreshes.
struct ETABadge: View {
  var eta: WatchETA?

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let eta = eta?.usable(at: context.date)
      let level = eta?.level(at: context.date) ?? .none
      Text(eta?.text(at: context.date) ?? "--")
        .font(level == .message ? .caption2.bold() : .body.bold())
        .monospacedDigit()
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.7)
        .foregroundStyle(level == .message || level == .none ? .secondary : .primary)
        .frame(width: 50, height: 38)
        .background(WatchTheme.badge(level), in: RoundedRectangle(cornerRadius: 11))
        .opacity(eta?.isStale(at: context.date) == true ? 0.5 : 1)
    }
  }
}

struct FavoriteButton: View {
  @EnvironmentObject private var model: WatchAppModel
  @State private var showsPhoneNote = false
  var favorite: WatchFavorite
  var showsTitle = false

  var body: some View {
    let saved = model.isFavorite(favorite)
    Button {
      if model.isFromPhone(favorite) {
        showsPhoneNote = true
      } else {
        model.toggle(favorite)
      }
    } label: {
      HStack {
        Image(systemName: saved ? "star.fill" : "star")
          .foregroundStyle(saved ? Color.yellow : .primary)
        if showsTitle { Text(saved ? "移除最愛" : "加入最愛") }
      }
    }
    .accessibilityLabel(saved ? "移除最愛" : "加入最愛")
    .alert("由 iPhone 同步", isPresented: $showsPhoneNote) {
      Button("好") {}
    } message: {
      Text("請在 iPhone 的 YABus 移除這個最愛。")
    }
  }
}
