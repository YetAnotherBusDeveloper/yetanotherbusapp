import Foundation
import SwiftUI
import WidgetKit

enum WatchDestination: Hashable {
  case favorite(WatchFavorite)
  case route(WatchFavorite)
  case station(WatchFavorite)
  case stop(WatchStopResult)
  case search(String)
}

enum WatchTab: Hashable {
  case favorites, nearby, search
}

@MainActor
final class WatchAppModel: ObservableObject {
  @Published private(set) var groups: [WatchFavoriteGroup] = []
  @Published private(set) var selectedGroupName: String?
  @Published private(set) var arrivals: [String: WatchArrival] = [:]
  @Published private(set) var updatedAt: Date?
  @Published var tab: WatchTab = .favorites
  @Published var path: [WatchDestination] = []

  private let store: WatchFavoriteStore
  private var phoneSync: PhoneSyncReceiver?

  init(store: WatchFavoriteStore = WatchFavoriteStore()) {
    self.store = store
    #if DEBUG
      WatchDebugSeed.apply(to: store)
    #endif
    if let snapshot = store.snapshot {
      arrivals = snapshot.arrivals
      updatedAt = snapshot.savedAt
    }
    reload()
    phoneSync = PhoneSyncReceiver { [weak self] groups in
      Task { @MainActor in self?.receive(phoneGroups: groups) }
    }
  }

  var currentGroup: WatchFavoriteGroup? {
    groups.first { $0.name == selectedGroupName } ?? groups.first
  }

  func select(group name: String) {
    store.selectedGroup = name
    selectedGroupName = name
    reloadWidgets()
  }

  func receive(phoneGroups: [WatchFavoriteGroup]) {
    guard phoneGroups != store.phoneGroups else { return }
    store.phoneGroups = phoneGroups
    reload()
    reloadWidgets()
  }

  // MARK: Favorites

  func isFavorite(_ favorite: WatchFavorite) -> Bool {
    groups.contains { $0.items.contains { $0.id == favorite.id } }
  }

  /// Favorites that came from the iPhone are managed there: removing one here
  /// would only bring it back on the next sync.
  func isFromPhone(_ favorite: WatchFavorite) -> Bool {
    store.phoneGroups.contains { $0.items.contains { $0.id == favorite.id } }
  }

  func toggle(_ favorite: WatchFavorite) {
    guard !isFromPhone(favorite) else { return }
    var items = store.localItems
    if let index = items.firstIndex(where: { $0.id == favorite.id }) {
      items.remove(at: index)
    } else {
      items.append(favorite)
    }
    store.localItems = items
    reload()
    reloadWidgets()
  }

  /// Asks another process and waits for it, so it stays off the main thread:
  /// a tap must never hang on the watch face.
  func reloadWidgets() {
    Task.detached { WidgetCenter.shared.reloadAllTimelines() }
  }

  private func reload() {
    groups = store.groups
    selectedGroupName = store.currentGroup?.name
  }

  // MARK: Arrivals

  func refresh(_ favorites: [WatchFavorite]) async throws {
    let fresh = try await WatchBusAPI.arrivals(for: favorites)
    try Task.checkCancellation()
    arrivals.merge(fresh) { _, new in new }
    updatedAt = Date()
    let known = Set(groups.flatMap(\.items).map(\.id))
    store.snapshot = .init(
      arrivals: arrivals.filter { known.contains($0.key) }, savedAt: Date()
    )
  }

  /// Keeps the first screen in step with a time loaded on another screen.
  func record(_ arrival: WatchArrival, for favorite: WatchFavorite) {
    guard isFavorite(favorite) else { return }
    arrivals[favorite.id] = arrival
  }

  // MARK: Links

  /// `yabuswatch://favorite?id=…`, used by the watch face widgets.
  func open(_ url: URL) {
    tab = .favorites
    path = []
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    guard
      let id = query?.first(where: { $0.name == "id" })?.value,
      let favorite = groups.flatMap(\.items).first(where: { $0.id == id })
    else { return }
    path = [.init(favorite)]
  }
}

extension WatchDestination {
  init(_ favorite: WatchFavorite) {
    switch favorite.kind {
    case .boarding: self = .favorite(favorite)
    case .route: self = .route(favorite)
    case .station: self = .station(favorite)
    }
  }
}

#if DEBUG
  /// Simulator runs have no iPhone to sync from. Launching with
  /// `YABUS_WATCH_SEED=<phone payload JSON>` stands in for one.
  enum WatchDebugSeed {
    static func apply(to store: WatchFavoriteStore) {
      let environment = ProcessInfo.processInfo.environment
      let order = environment["YABUS_WATCH_SEED_ORDER"]?.components(separatedBy: ",") ?? []
      guard
        let json = environment["YABUS_WATCH_SEED"],
        let groups = WatchFavoriteStore.decodePhoneGroups(json: json, order: order)
      else { return }
      store.phoneGroups = groups
    }
  }
#endif
