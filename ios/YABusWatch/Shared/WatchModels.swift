import Foundation

/// A favorite as the phone stores it (`FavoriteItem.toJson()` in Dart). Items
/// added on the watch use the same shape and the same derived keys, so a stop
/// saved on both devices is recognised as one favorite.
struct WatchFavorite: Codable, Hashable, Identifiable {
  enum Kind: String, Codable {
    case boarding, route, station
  }

  var kind: Kind
  var provider: String
  var routeKey: Int
  var pathId: Int
  var stopId: Int
  var routeId: String?
  var routeName: String?
  var routeDescription: String?
  var stopName: String?
  var stationId: String?
  var stationName: String?

  private enum CodingKeys: String, CodingKey {
    case kind = "type"
    case provider, routeKey, pathId, stopId, routeId, routeName
    case routeDescription, stopName, stationId, stationName
  }

  init(
    kind: Kind, provider: String, routeKey: Int = 0, pathId: Int = 0, stopId: Int = 0,
    routeId: String? = nil, routeName: String? = nil, routeDescription: String? = nil,
    stopName: String? = nil, stationId: String? = nil, stationName: String? = nil
  ) {
    self.kind = kind
    self.provider = provider.lowercased()
    self.routeKey = routeKey
    self.pathId = pathId
    self.stopId = stopId
    self.routeId = routeId
    self.routeName = routeName
    self.routeDescription = routeDescription
    self.stopName = stopName
    self.stationId = stationId
    self.stationName = stationName
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func text(_ key: CodingKeys) -> String? {
      ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil)?.trimmedOrNil
    }
    func number(_ key: CodingKeys) -> Int {
      ((try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0
    }
    // Favorites saved before types existed have no `type` and are boardings.
    kind = Kind(rawValue: text(.kind) ?? "") ?? .boarding
    provider = (text(.provider) ?? "tpe").lowercased()
    routeKey = number(.routeKey)
    pathId = number(.pathId)
    stopId = number(.stopId)
    routeId = text(.routeId)
    routeName = text(.routeName)
    routeDescription = text(.routeDescription)
    stopName = text(.stopName)
    stationId = text(.stationId)
    stationName = text(.stationName)
  }

  static func boarding(
    provider: String, routeId: String, routeName: String, pathId: Int, pathName: String?,
    stopId: Int, stopName: String
  ) -> WatchFavorite {
    WatchFavorite(
      kind: .boarding, provider: provider, routeKey: TransitID.routeKey(for: routeId),
      pathId: pathId, stopId: stopId, routeId: routeId, routeName: routeName,
      routeDescription: pathName, stopName: stopName
    )
  }

  static func station(provider: String, id: String, name: String) -> WatchFavorite {
    WatchFavorite(kind: .station, provider: provider, stationId: id, stationName: name)
  }

  /// Matches `FavoriteItem.stableKey` in Dart.
  var id: String {
    switch kind {
    case .boarding: return "\(provider):\(routeKey):\(pathId):\(stopId)"
    case .route: return "route:\(provider):\(routeId ?? String(routeKey))"
    case .station: return "station:\(provider):\(stationId ?? "")"
    }
  }

  var isUsable: Bool {
    switch kind {
    case .boarding, .route: return routeId != nil
    case .station: return stationId != nil
    }
  }

  var title: String {
    switch kind {
    case .station: return stationName ?? "站牌"
    case .boarding, .route: return routeName ?? routeId ?? "路線"
    }
  }
}

struct WatchFavoriteGroup: Codable, Hashable, Identifiable {
  var name: String
  var items: [WatchFavorite]
  var id: String { name }
}

/// Key derivation shared with `BusRepository` in Dart.
enum TransitID {
  /// Same hash as `_routeKeyForRouteId`.
  static func routeKey(for routeId: String) -> Int {
    var hash = 0x811c_9dc5
    for unit in routeId.utf16 {
      hash ^= Int(unit)
      hash = (hash &* 0x0100_0193) & 0x7fff_ffff
    }
    return hash
  }

  /// Same rule as `_parseStopId`: numeric ids as-is, anything else hashed.
  static func stopId(_ raw: String) -> Int {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let number = Int(text) { return number }
    return text.utf16.reduce(17) { ($0 * 31 + Int($1)) & 0x7fff_ffff }
  }
}

/// One arrival estimate, counted down locally between refreshes.
struct WatchETA: Codable, Hashable {
  enum Level { case arriving, now, soon, normal, message, none }

  var seconds: Int?
  var message: String?
  var referenceAt: Date
  /// Later buses at the same stop, in seconds, soonest first.
  var following: [Int] = []

  /// Matches `maxRealtimeStopAge` in Dart: stop counting down once the data
  /// is too old to trust instead of running a stale estimate to zero.
  static let maxCountdown: TimeInterval = 90

  /// Old enough to look different from a live time.
  func isStale(at date: Date) -> Bool { date.timeIntervalSince(referenceAt) > 120 }

  /// Nil once the estimate is too old to be worth showing at all.
  func usable(at date: Date) -> WatchETA? {
    date.timeIntervalSince(referenceAt) > 600 ? nil : self
  }

  func remaining(at date: Date, cap: TimeInterval = WatchETA.maxCountdown) -> Int? {
    guard message == nil, let seconds else { return nil }
    let elapsed = min(max(0, date.timeIntervalSince(referenceAt)), cap)
    return max(0, seconds - Int(elapsed))
  }

  func level(at date: Date, cap: TimeInterval = WatchETA.maxCountdown) -> Level {
    if message != nil { return .message }
    guard let left = remaining(at: date, cap: cap) else { return .none }
    if left <= 0 { return .arriving }
    if left < 60 { return .now }
    return left < 180 ? .soon : .normal
  }

  func text(at date: Date, cap: TimeInterval = WatchETA.maxCountdown) -> String {
    if let message { return message }
    guard let left = remaining(at: date, cap: cap) else { return "--" }
    if left <= 0 { return "進站中" }
    return left < 60 ? "\(left)秒" : "\(left / 60)分"
  }

  func followingMinutes(at date: Date) -> Int? {
    guard message == nil, let next = following.first else { return nil }
    let elapsed = min(max(0, date.timeIntervalSince(referenceAt)), Self.maxCountdown)
    return max(0, next - Int(elapsed)) / 60
  }

  /// Sort key: real estimates first, then messages, then no data.
  func sortValue(at date: Date) -> Int {
    remaining(at: date) ?? (message == nil ? Int.max : Int.max - 1)
  }
}

/// What a favorite shows right now.
struct WatchArrival: Codable, Hashable {
  var eta: WatchETA
  /// For a station: the route that arrives first.
  var routeName: String?
  var direction: String?
  var stopsAway: Int?
  /// `stopsAway` was worked out from arrival times, not a reported position.
  var isEstimated: Bool?
}

struct WatchRoutePath: Hashable, Identifiable {
  struct Stop: Hashable, Identifiable {
    var id: Int
    var sequence: Int
    var name: String
  }

  var id: Int
  var name: String
  var stops: [Stop]
}

struct WatchRoute: Hashable {
  var id: String
  var name: String
  var paths: [WatchRoutePath]
}

struct WatchRealtimePath {
  struct Stop {
    var id: Int
    var eta: WatchETA
    var hasBus: Bool
  }

  var id: Int
  var name: String
  var stops: [Stop]

  func arrival(stopId: Int) -> WatchArrival? {
    guard let index = stops.firstIndex(where: { $0.id == stopId }) else { return nil }
    // Stops come in travel order, so the closest bus is the last one at or
    // before this stop. A bus is listed at the stop it reaches next.
    let reported = stops[...index].lastIndex(where: \.hasBus)
    let bus = reported ?? estimatedBus(before: index)
    return WatchArrival(
      eta: stops[index].eta, direction: name.trimmedOrNil, stopsAway: bus.map { index - $0 },
      isEstimated: reported == nil && bus != nil
    )
  }

  /// Taipei reports times but no positions. Behind a bus the times grow stop
  /// by stop, so walking back from `index` the bus is where they stop falling.
  private func estimatedBus(before index: Int) -> Int? {
    // Any reported bus means this route has positions: none here is a fact.
    guard !stops.contains(where: \.hasBus), var last = seconds(at: index) else { return nil }
    var next = index
    for candidate in stride(from: index - 1, through: 0, by: -1) {
      guard let time = seconds(at: candidate) else { continue }
      if time > last { break }
      (next, last) = (candidate, time)
    }
    // Reaching the first stop means the bus may still be waiting to depart.
    return next == 0 && last > 120 ? nil : next
  }

  private func seconds(at index: Int) -> Int? {
    let eta = stops[index].eta
    return eta.message == nil ? eta.seconds : nil
  }
}

/// What the strip above the stops draws: the bus, your stop and what lies
/// between them, always short enough for the watch's width.
enum WatchApproach {
  enum Node: Hashable {
    case stop, skipped
    case bus(String)
    case mine(String)
  }

  static func nodes(stops: [String], mine: Int, away: Int) -> [Node] {
    let bus = mine - away
    guard away >= 0, stops.indices.contains(mine), stops.indices.contains(bus) else { return [] }
    var nodes: [Node] = bus > 0 ? [.stop] : []
    nodes.append(.bus(stops[bus]))
    if away > 0 {
      // Up to two stops in between fit as dots; more become an ellipsis.
      nodes += away <= 3 ? Array(repeating: .stop, count: away - 1) : [.stop, .skipped]
      nodes.append(.mine(stops[mine]))
    }
    if mine < stops.count - 1 { nodes.append(.stop) }
    return nodes
  }
}

struct WatchStation {
  struct Route: Identifiable {
    var routeId: String
    var name: String
    var pathId: Int
    var pathName: String
    var stopId: Int
    var eta: WatchETA
    var id: String { "\(routeId):\(pathId):\(stopId)" }
  }

  struct Side: Identifiable {
    var id: String
    var label: String
    var routes: [Route]
  }

  var id: String
  var name: String
  var provider: String
  var sides: [Side]

  func soonest(at date: Date) -> WatchArrival? {
    let routes = sides.flatMap(\.routes).filter { $0.eta.remaining(at: date) != nil }
    guard let best = routes.min(by: { $0.eta.sortValue(at: date) < $1.eta.sortValue(at: date) })
    else { return nil }
    return WatchArrival(eta: best.eta, routeName: best.name, direction: best.pathName.trimmedOrNil)
  }
}

/// A stop found by location or name. Taipei gives every route its own stop id
/// at one pole, so results are merged by name within a city.
struct WatchStopResult: Identifiable, Hashable {
  var provider: String
  var rawStopId: String
  var name: String
  var distance: Double?
  var routeNames: [String]
  var id: String { "\(provider):\(name)" }
}

struct WatchRouteResult: Identifiable, Hashable {
  var id: String
  var name: String
  var provider: String
  var description: String
}

struct WatchCity {
  let code: String
  let name: String
  let latitude: Double
  let longitude: Double

  /// Mirrors `BusProvider` in Dart.
  static let all: [WatchCity] = [
    .init(code: "kee", name: "基隆市", latitude: 25.1283, longitude: 121.7419),
    .init(code: "tpe", name: "台北市", latitude: 25.0330, longitude: 121.5654),
    .init(code: "nwt", name: "新北市", latitude: 25.0119, longitude: 121.4638),
    .init(code: "tao", name: "桃園市", latitude: 24.9937, longitude: 121.3010),
    .init(code: "hsz", name: "新竹市", latitude: 24.8042, longitude: 120.9717),
    .init(code: "hsq", name: "新竹縣", latitude: 24.8396, longitude: 121.0047),
    .init(code: "mia", name: "苗栗縣", latitude: 24.5602, longitude: 120.8214),
    .init(code: "txg", name: "台中市", latitude: 24.1477, longitude: 120.6736),
    .init(code: "cha", name: "彰化縣", latitude: 24.0817, longitude: 120.5380),
    .init(code: "nan", name: "南投縣", latitude: 23.9157, longitude: 120.6639),
    .init(code: "yun", name: "雲林縣", latitude: 23.7092, longitude: 120.4313),
    .init(code: "cyi", name: "嘉義市", latitude: 23.4801, longitude: 120.4491),
    .init(code: "cyq", name: "嘉義縣", latitude: 23.4586, longitude: 120.3326),
    .init(code: "tnn", name: "台南市", latitude: 22.9999, longitude: 120.2269),
    .init(code: "khh", name: "高雄市", latitude: 22.6273, longitude: 120.3014),
    .init(code: "pif", name: "屏東縣", latitude: 22.5519, longitude: 120.5487),
    .init(code: "ila", name: "宜蘭縣", latitude: 24.7570, longitude: 121.7532),
    .init(code: "hua", name: "花蓮縣", latitude: 23.9872, longitude: 121.6015),
    .init(code: "ttt", name: "台東縣", latitude: 22.7583, longitude: 121.1444),
    .init(code: "pen", name: "澎湖縣", latitude: 23.5655, longitude: 119.5865),
    .init(code: "kin", name: "金門縣", latitude: 24.4326, longitude: 118.3171),
    .init(code: "lie", name: "連江縣", latitude: 26.1600, longitude: 119.9510),
  ]

  static func name(for code: String) -> String {
    if code.lowercased() == "int" || code.lowercased() == "inter" { return "公路客運" }
    return all.first { $0.code == code.lowercased() }?.name ?? code.uppercased()
  }

  /// City lines cross borders, so look up the closest few rather than one.
  static func nearest(latitude: Double, longitude: Double, count: Int = 3) -> [WatchCity] {
    let scale = cos(latitude * .pi / 180)
    func distance(_ city: WatchCity) -> Double {
      let dy = city.latitude - latitude
      let dx = (city.longitude - longitude) * scale
      return dx * dx + dy * dy
    }
    return Array(all.sorted { distance($0) < distance($1) }.prefix(count))
  }
}

extension String {
  var trimmedOrNil: String? {
    let text = trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }
}
