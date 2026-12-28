import Foundation

/// Favorites on the watch, shared with the watch face widgets through an App
/// Group. Phone groups and favorites added on the watch are kept apart so a
/// phone sync never wipes what was added here.
struct WatchFavoriteStore {
  static let appGroup = "group.tw.avianjay.taiwanbus.flutter.adhoc"
  static let watchGroupName = "手錶"

  private enum Key {
    static let phoneGroups = "watch_phone_groups"
    static let localItems = "watch_local_items"
    static let selectedGroup = "watch_selected_group"
    static let arrivals = "watch_last_arrivals"
  }

  struct Snapshot: Codable {
    var arrivals: [String: WatchArrival]
    var savedAt: Date
  }

  let defaults: UserDefaults

  init(defaults: UserDefaults? = nil) {
    // Unsigned builds have no App Group; the app still works without it.
    self.defaults = defaults ?? UserDefaults(suiteName: Self.appGroup) ?? .standard
  }

  var phoneGroups: [WatchFavoriteGroup] {
    get { load(Key.phoneGroups) ?? [] }
    nonmutating set { save(newValue, Key.phoneGroups) }
  }

  var localItems: [WatchFavorite] {
    get { load(Key.localItems) ?? [] }
    nonmutating set { save(newValue, Key.localItems) }
  }

  var selectedGroup: String? {
    get { defaults.string(forKey: Key.selectedGroup) }
    nonmutating set { defaults.set(newValue, forKey: Key.selectedGroup) }
  }

  var snapshot: Snapshot? {
    get { load(Key.arrivals) }
    nonmutating set { save(newValue, Key.arrivals) }
  }

  var groups: [WatchFavoriteGroup] {
    let phone = phoneGroups.filter { !$0.items.isEmpty }
    let phoneIds = Set(phone.flatMap(\.items).map(\.id))
    let local = localItems.filter { !phoneIds.contains($0.id) }
    guard !local.isEmpty else { return phone }
    // The phone may have a group with the same name; show the two as one.
    if let index = phone.firstIndex(where: { $0.name == Self.watchGroupName }) {
      var merged = phone
      merged[index].items += local
      return merged
    }
    return phone + [WatchFavoriteGroup(name: Self.watchGroupName, items: local)]
  }

  var currentGroup: WatchFavoriteGroup? {
    let groups = groups
    return groups.first { $0.name == selectedGroup } ?? groups.first
  }

  /// Decodes the phone's `{group name: [favorite]}` payload. JSON objects have
  /// no order in Swift, so the phone sends the group order separately.
  static func decodePhoneGroups(json: String, order: [String]) -> [WatchFavoriteGroup]? {
    guard
      let data = json.data(using: .utf8),
      let decoded = try? JSONDecoder().decode([String: [WatchFavorite]].self, from: data)
    else { return nil }
    let known = order.filter { decoded[$0] != nil }
    let rest = decoded.keys.filter { !known.contains($0) }.sorted()
    return (known + rest).map { name in
      WatchFavoriteGroup(name: name, items: (decoded[name] ?? []).filter(\.isUsable))
    }
  }

  private func load<T: Decodable>(_ key: String) -> T? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
  }

  private func save<T: Encodable>(_ value: T, _ key: String) {
    if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
  }
}
