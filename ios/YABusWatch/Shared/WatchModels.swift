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
  /// 64-bit like Dart's: a real watch has a 32-bit `Int`.
  var stopId: Int64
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
    kind: Kind, provider: String, routeKey: Int = 0, pathId: Int = 0, stopId: Int64 = 0,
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
    func number<Number: FixedWidthInteger & Decodable>(_ key: CodingKeys) -> Number {
      ((try? c.decodeIfPresent(Number.self, forKey: key)) ?? nil) ?? 0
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
    stopId: Int64, stopName: String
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
  /// Same hash as `_routeKeyForRouteId`. Dart multiplies in 64 bits, but the
  /// mask keeps only low bits, which wrapping 32-bit arithmetic gets right.
  static func routeKey(for routeId: String) -> Int {
    var hash: UInt32 = 0x811c_9dc5
    for unit in routeId.utf16 {
      hash ^= UInt32(unit)
      hash = (hash &* 0x0100_0193) & 0x7fff_ffff
    }
    // Only an empty id is left unmasked; it must not trap on a watch.
    return Int(truncatingIfNeeded: hash)
  }

  /// Same rule as `_parseStopId`: numeric ids as-is, anything else hashed.
  static func stopId(_ raw: String) -> Int64 {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let number = Int64(text) { return number }
    let hash = text.utf16.reduce(17 as UInt32) { ($0 &* 31 &+ UInt32($1)) & 0x7fff_ffff }
    return Int64(hash)
  }
}

/// One arrival estimate, counted down locally between refreshes.
struct WatchETA: Codable, Hashable {
  enum Level { case arriving, now, soon, normal, message, none }

  var seconds: Int?
  var message: String?
  /// When `seconds` was worked out: the countdown starts here.
  var referenceAt: Date
  /// When the source last reported, if known. The server can work out a new
  /// reference for old data, so only this tells how old the data is.
  var sourceAt: Date?
  /// Later buses at the same stop, in seconds, soonest first.
  var following: [Int] = []

  /// Matches `maxRealtimeStopAge` in Dart: stop counting down once the data
  /// is too old to trust instead of running a stale estimate to zero.
  static let maxCountdown: TimeInterval = 90

  var updatedAt: Date { sourceAt ?? referenceAt }

  /// Old enough to look different from a live time.
  func isStale(at date: Date) -> Bool { date.timeIntervalSince(updatedAt) > 120 }

  /// Nil once the estimate is too old to be worth showing at all. A message
  /// such as "末班駛離" stays true for as long as the server repeats it.
  func usable(at date: Date) -> WatchETA? {
    date.timeIntervalSince(seconds == nil ? referenceAt : updatedAt) > 600 ? nil : self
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

  /// Sort key: real estimates first, then messages, then no data. An estimate
  /// too old to be shown counts as no data.
  func sortValue(at date: Date) -> Int {
    usable(at: date)?.remaining(at: date) ?? (message == nil ? Int.max : Int.max - 1)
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
  /// For a station: the routes that arrive after this one.
  var others: [WatchArrival]?

  /// The first bus still to come at `date`, counting on without new data. A
  /// bus stays for a minute after it was due, then the next one takes over.
  /// Data already too old when loaded, at `loadedAt`, is left out; the rest
  /// does not expire at `date`, which can be minutes ahead.
  func next(at date: Date, loadedAt: Date) -> (arrival: WatchArrival, left: Int)? {
    ([self] + (others ?? [])).flatMap { arrival -> [(arrival: WatchArrival, left: Int)] in
      guard
        arrival.eta.message == nil, let first = arrival.eta.usable(at: loadedAt)?.seconds
      else { return [] }
      let elapsed = Int(date.timeIntervalSince(arrival.eta.referenceAt))
      return ([first] + arrival.eta.following).map { seconds in
        var bus = arrival
        bus.eta.seconds = seconds
        bus.eta.following = arrival.eta.following.filter { $0 > seconds }
        // The reported position belongs to the first bus only.
        if seconds != first { (bus.stopsAway, bus.isEstimated) = (nil, nil) }
        return (bus, seconds - elapsed)
      }
    }
    .filter { $0.left > -60 }
    .min { $0.left < $1.left }
  }
}

struct WatchRoutePath: Hashable, Identifiable {
  struct Stop: Hashable, Identifiable {
    var id: Int64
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
    var id: Int64
    var eta: WatchETA
    var hasBus: Bool
  }

  var id: Int
  var name: String
  var stops: [Stop]

  func arrival(stopId: Int64) -> WatchArrival? {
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
    var stopId: Int64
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
    let arrivals = sides.flatMap(\.routes)
      .filter { $0.eta.usable(at: date)?.remaining(at: date) != nil }
      .sorted { $0.eta.sortValue(at: date) < $1.eta.sortValue(at: date) }
      .map {
        WatchArrival(eta: $0.eta, routeName: $0.name, direction: $0.pathName.trimmedOrNil)
      }
    guard var best = arrivals.first else { return nil }
    best.others = Array(arrivals.dropFirst())
    return best
  }
}

/// A stop found by location or name. Taipei gives every route its own stop id
/// at one pole, so results with the same name and position are merged.
struct WatchStopResult: Identifiable, Hashable {
  var provider: String
  var rawStopId: String
  var name: String
  var latitude: Double?
  var longitude: Double?
  var distance: Double?
  var routeNames: [String]
  /// Set when another result has the same name, to tell the two apart.
  var direction: String?
  var id: String { "\(provider):\(rawStopId):\(name)" }

  /// The API resolves stops with one name to different stations even when they
  /// are a few metres apart, on two sides of a road. Only one pole is one place.
  func isSamePlace(as other: WatchStopResult) -> Bool {
    guard provider == other.provider, name == other.name else { return false }
    if rawStopId == other.rawStopId { return true }
    guard let latitude, let longitude, let y = other.latitude, let x = other.longitude
    else { return false }
    let dy = (y - latitude) * 111_000
    let dx = (x - longitude) * 111_000 * cos(latitude * .pi / 180)
    return dx * dx + dy * dy <= 1
  }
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
  /// The box around the city's land.
  let south: Double
  let north: Double
  let west: Double
  let east: Double

  /// Mirrors `BusProvider` in Dart, plus the boxes.
  static let all: [WatchCity] = [
    .init(code: "kee", name: "基隆市", latitude: 25.1283, longitude: 121.7419,
      south: 25.05, north: 25.20, west: 121.62, east: 121.81),
    .init(code: "tpe", name: "台北市", latitude: 25.0330, longitude: 121.5654,
      south: 24.96, north: 25.21, west: 121.45, east: 121.67),
    .init(code: "nwt", name: "新北市", latitude: 25.0119, longitude: 121.4638,
      south: 24.67, north: 25.30, west: 121.28, east: 122.01),
    .init(code: "tao", name: "桃園市", latitude: 24.9937, longitude: 121.3010,
      south: 24.58, north: 25.13, west: 120.98, east: 121.48),
    .init(code: "hsz", name: "新竹市", latitude: 24.8042, longitude: 120.9717,
      south: 24.71, north: 24.86, west: 120.87, east: 121.04),
    .init(code: "hsq", name: "新竹縣", latitude: 24.8396, longitude: 121.0047,
      south: 24.42, north: 24.95, west: 120.93, east: 121.42),
    .init(code: "mia", name: "苗栗縣", latitude: 24.5602, longitude: 120.8214,
      south: 24.28, north: 24.75, west: 120.62, east: 121.27),
    .init(code: "txg", name: "台中市", latitude: 24.1477, longitude: 120.6736,
      south: 23.99, north: 24.45, west: 120.46, east: 121.45),
    .init(code: "cha", name: "彰化縣", latitude: 24.0817, longitude: 120.5380,
      south: 23.78, north: 24.20, west: 120.22, east: 120.69),
    .init(code: "nan", name: "南投縣", latitude: 23.9157, longitude: 120.6639,
      south: 23.43, north: 24.25, west: 120.61, east: 121.36),
    .init(code: "yun", name: "雲林縣", latitude: 23.7092, longitude: 120.4313,
      south: 23.50, north: 23.84, west: 120.04, east: 120.74),
    .init(code: "cyi", name: "嘉義市", latitude: 23.4801, longitude: 120.4491,
      south: 23.44, north: 23.52, west: 120.39, east: 120.51),
    .init(code: "cyq", name: "嘉義縣", latitude: 23.4586, longitude: 120.3326,
      south: 23.21, north: 23.64, west: 120.03, east: 120.95),
    .init(code: "tnn", name: "台南市", latitude: 22.9999, longitude: 120.2269,
      south: 22.88, north: 23.45, west: 120.02, east: 120.66),
    .init(code: "khh", name: "高雄市", latitude: 22.6273, longitude: 120.3014,
      south: 22.47, north: 23.47, west: 120.17, east: 121.05),
    .init(code: "pif", name: "屏東縣", latitude: 22.5519, longitude: 120.5487,
      south: 21.89, north: 22.89, west: 120.33, east: 120.91),
    .init(code: "ila", name: "宜蘭縣", latitude: 24.7570, longitude: 121.7532,
      south: 24.30, north: 25.02, west: 121.31, east: 121.97),
    .init(code: "hua", name: "花蓮縣", latitude: 23.9872, longitude: 121.6015,
      south: 23.09, north: 24.37, west: 120.98, east: 121.78),
    .init(code: "ttt", name: "台東縣", latitude: 22.7583, longitude: 121.1444,
      south: 21.94, north: 23.45, west: 120.73, east: 121.62),
    .init(code: "pen", name: "澎湖縣", latitude: 23.5655, longitude: 119.5865,
      south: 23.18, north: 23.82, west: 119.31, east: 119.73),
    .init(code: "kin", name: "金門縣", latitude: 24.4326, longitude: 118.3171,
      south: 24.15, north: 24.55, west: 118.13, east: 118.51),
    .init(code: "lie", name: "連江縣", latitude: 26.1600, longitude: 119.9510,
      south: 25.93, north: 26.39, west: 119.90, east: 120.52),
  ]

  static func name(for code: String) -> String {
    if code.lowercased() == "int" || code.lowercased() == "inter" { return "公路客運" }
    return all.first { $0.code == code.lowercased() }?.name ?? code.uppercased()
  }

  /// Cities that can have stops near a place: each one whose box holds it,
  /// since a large city's centre can be further away than its neighbours', and
  /// the closest few, since city lines cross borders.
  static func around(latitude: Double, longitude: Double) -> [WatchCity] {
    let margin = 0.02  // About 2 km, so the 500 m search radius always fits.
    let close = nearest(latitude: latitude, longitude: longitude)
    return close
      + all.filter { city in
        latitude >= city.south - margin && latitude <= city.north + margin
          && longitude >= city.west - margin && longitude <= city.east + margin
          && !close.contains { $0.code == city.code }
      }
  }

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
