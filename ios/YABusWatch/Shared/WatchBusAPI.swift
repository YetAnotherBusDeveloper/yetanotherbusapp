import Foundation

enum WatchAPIError: Error, Equatable {
  case rateLimited(retryAfter: TimeInterval?)
  case server(Int)
  case invalidResponse
}

/// Talks to the YABus API straight from the watch. `URLSession` on watchOS
/// uses the iPhone when it is close and Wi-Fi or cellular when it is not.
enum WatchBusAPI {
  static let baseURL = "https://bus.avianjay.sbs/api/v1"

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 10
    configuration.timeoutIntervalForResource = 15
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpAdditionalHeaders = [
      "Accept": "application/json",
      "User-Agent": userAgent,
    ]
    return URLSession(configuration: configuration)
  }()

  private static let userAgent: String = {
    func info(_ key: String) -> String {
      let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmedOrNil
      return (value ?? "unknown").replacingOccurrences(of: " ", with: "_")
    }
    return "YABus/\(info("CFBundleShortVersionString"))-\(info("YABusGitSha")) (watchos)"
  }()

  // MARK: Requests

  static func realtime(routeIds: [String]) async throws -> [String: [WatchRealtimePath]] {
    var result = [String: [WatchRealtimePath]]()
    let ids = Array(Set(routeIds)).sorted()
    for start in stride(from: 0, to: ids.count, by: 25) {
      let chunk = ids[start..<min(start + 25, ids.count)].map(encodePath).joined(separator: ",")
      let root = try await get("batchroutes/\(chunk)/realtime")
      result.merge(parseBatchRealtime(root, receivedAt: Date())) { _, new in new }
    }
    return result
  }

  static func route(id: String) async throws -> WatchRoute {
    try parseRoute(try await get("routes/\(encodePath(id))/stops"), id: id)
  }

  static func station(id: String, provider: String) async throws -> WatchStation {
    let root = try await get("stations/\(encodePath(id))/passby", ["city": cityCode(provider)])
    return try parseStation(root, provider: provider, receivedAt: Date())
  }

  static func station(stopId: String, provider: String) async throws -> WatchStation {
    let root = try await get(
      "stations/resolve", ["city": cityCode(provider), "stopid": stopId]
    )
    return try parseStation(root, provider: provider, receivedAt: Date())
  }

  static func searchRoutes(_ query: String) async throws -> [WatchRouteResult] {
    parseRouteResults(try await get("routes", ["query": query, "limit": "60"]))
  }

  static func searchStops(_ query: String) async throws -> [WatchStopResult] {
    parseStopResults(try await get("stops/search", ["query": query, "limit": "60"]))
  }

  static func nearbyStops(latitude: Double, longitude: Double) async throws -> [WatchStopResult] {
    let cities = WatchCity.around(latitude: latitude, longitude: longitude).map(\.code)
    var merged = [WatchStopResult]()
    var failure: Error?
    var succeeded = false
    await withTaskGroup(of: Result<[WatchStopResult], Error>.self) { group in
      for city in cities {
        group.addTask {
          do {
            let root = try await get(
              "cities/\(cityCode(city))/stops/nearby",
              ["lat": "\(latitude)", "lon": "\(longitude)", "radius": "500", "limit": "50"]
            )
            return .success(parseStopResults(root))
          } catch {
            return .failure(error)
          }
        }
      }
      for await result in group {
        switch result {
        case .success(let stops):
          succeeded = true
          merged += stops
        case .failure(let error): failure = error
        }
      }
    }
    if !succeeded, let failure { throw failure }
    // Cities list a shared pole separately; put the one with more routes first.
    return merged.sorted {
      ($0.distance ?? .infinity, -$0.routeNames.count)
        < ($1.distance ?? .infinity, -$1.routeNames.count)
    }
  }

  // MARK: Arrivals

  /// Loads every favorite in one pass. Favorites whose request failed are left
  /// out; the call throws only when nothing could be loaded.
  static func arrivals(for favorites: [WatchFavorite]) async throws -> [String: WatchArrival] {
    let boardings = favorites.filter { $0.kind == .boarding && $0.routeId != nil }
    let stations = favorites.filter { $0.kind == .station && $0.stationId != nil }
    guard !boardings.isEmpty || !stations.isEmpty else { return [:] }

    var result = [String: WatchArrival]()
    var failure: Error?
    var succeeded = false

    await withTaskGroup(of: Result<[String: WatchArrival], Error>.self) { group in
      if !boardings.isEmpty {
        group.addTask {
          do {
            let routes = try await realtime(routeIds: boardings.compactMap(\.routeId))
            var found = [String: WatchArrival]()
            for favorite in boardings {
              guard let paths = favorite.routeId.flatMap({ routes[$0] }) else { continue }
              let path = paths.first { $0.id == favorite.pathId }
              found[favorite.id] = path?.arrival(stopId: favorite.stopId)
                ?? paths.lazy.compactMap { $0.arrival(stopId: favorite.stopId) }.first
            }
            return .success(found)
          } catch {
            return .failure(error)
          }
        }
      }
      for favorite in stations {
        group.addTask {
          do {
            let station = try await station(
              id: favorite.stationId ?? "", provider: favorite.provider
            )
            let none = WatchArrival(eta: WatchETA(referenceAt: Date()))
            return .success([favorite.id: station.soonest(at: Date()) ?? none])
          } catch {
            return .failure(error)
          }
        }
      }
      for await partial in group {
        switch partial {
        case .success(let arrivals):
          succeeded = true
          result.merge(arrivals) { _, new in new }
        case .failure(let error): failure = error
        }
      }
    }
    if !succeeded, let failure { throw failure }
    return result
  }

  // MARK: Parsing

  static func parseBatchRealtime(_ root: Any, receivedAt: Date) -> [String: [WatchRealtimePath]] {
    let routes = (root as? [String: Any])?["routes"] as? [String: Any] ?? [:]
    return routes.compactMapValues { value in
      (value as? [String: Any]).map { parsePaths($0, receivedAt: receivedAt) }
    }
  }

  private static func parsePaths(
    _ route: [String: Any], receivedAt: Date
  ) -> [WatchRealtimePath] {
    objects(route["paths"]).map { path in
      WatchRealtimePath(
        id: int(path["pathid"]) ?? 0,
        name: string(path["name"]) ?? "",
        stops: objects(path["stops"]).map { stop in
          WatchRealtimePath.Stop(
            id: TransitID.stopId(string(stop["stopid"]) ?? ""),
            eta: parseETA(stop, receivedAt: receivedAt),
            hasBus: !objects(stop["buses"]).isEmpty
          )
        }
      )
    }
  }

  static func parseETA(_ stop: [String: Any], receivedAt: Date) -> WatchETA {
    let seconds = int(stop["eta"])
    let served = date(stop["eta_reference_at"], receivedAt: receivedAt)
    let source = date(stop["updated_at"], receivedAt: receivedAt) ?? served
    // Older servers adjust `eta` without saying when. As on the phone, count
    // from receipt then: subtracting the source's age would do it twice. A
    // message has nothing to count down and is as current as its response.
    let reference = seconds == nil ? receivedAt : served ?? receivedAt
    let all = objects(stop["etas"]).compactMap { int($0["eta"]) }.sorted()
    let following = all.filter { $0 > (seconds ?? .max) }
    return WatchETA(
      seconds: seconds, message: string(stop["message"]), referenceAt: reference,
      sourceAt: source, following: following
    )
  }

  static func parseRoute(_ root: Any, id: String) throws -> WatchRoute {
    guard let route = root as? [String: Any] else { throw WatchAPIError.invalidResponse }
    let paths = objects(route["paths"]).map { path in
      WatchRoutePath(
        id: int(path["pathid"]) ?? 0,
        name: string(path["name"]) ?? "",
        stops: objects(path["stops"]).map { stop in
          WatchRoutePath.Stop(
            id: TransitID.stopId(string(stop["stopid"]) ?? ""),
            sequence: int(stop["seq"]) ?? 0,
            name: string(stop["name"]) ?? "站牌"
          )
        }.sorted { $0.sequence < $1.sequence }
      )
    }
    return WatchRoute(id: id, name: string(route["name"]) ?? id, paths: paths)
  }

  static func parseStation(
    _ root: Any, provider: String, receivedAt: Date
  ) throws -> WatchStation {
    guard let station = root as? [String: Any], let id = string(station["station_id"]) else {
      throw WatchAPIError.invalidResponse
    }
    let sides = objects(station["sides"]).enumerated().map { index, side in
      WatchStation.Side(
        id: string(side["side_id"]) ?? "\(index)",
        label: string(side["label"]) ?? "?",
        routes: objects(side["routes"]).compactMap { route in
          guard let routeId = string(route["routeid"]) else { return nil }
          return WatchStation.Route(
            routeId: routeId,
            name: string(route["route_name"]) ?? routeId,
            pathId: int(route["pathid"]) ?? 0,
            pathName: string(route["path_name"]) ?? "",
            stopId: TransitID.stopId(string(route["stopid"]) ?? ""),
            eta: parseETA(route, receivedAt: receivedAt)
          )
        }
      )
    }
    return WatchStation(
      id: id, name: string(station["station_name"]) ?? id, provider: provider, sides: sides
    )
  }

  static func parseRouteResults(_ root: Any) -> [WatchRouteResult] {
    var order = [String]()
    var found = [String: WatchRouteResult]()
    for row in objects(root) {
      guard let id = string(row["routeid"]) else { continue }
      let path = string(row["path_name"])
      if var existing = found[id] {
        if let path, !existing.description.contains(path) {
          existing.description += existing.description.isEmpty ? path : " / \(path)"
          found[id] = existing
        }
        continue
      }
      let name = string(row["route_name"]) ?? id
      // Placeholder rows have their own id as the name and no usable path.
      if name == id { continue }
      order.append(id)
      found[id] = WatchRouteResult(
        id: id, name: name, provider: providerCode(row, routeId: id), description: path ?? ""
      )
    }
    return order.compactMap { found[$0] }
  }

  static func parseStopResults(_ root: Any) -> [WatchStopResult] {
    var found = [WatchStopResult]()
    for row in objects(root) {
      guard
        let stopId = string(row["stopid"]), let name = string(row["stop_name"]),
        let routeId = string(row["routeid"])
      else { continue }
      let result = WatchStopResult(
        provider: providerCode(row, routeId: routeId), rawStopId: stopId, name: name,
        latitude: double(row["lat"]), longitude: double(row["lon"]),
        distance: double(row["distance"]), routeNames: [string(row["route_name"]) ?? routeId],
        direction: string(row["path_name"])
      )
      if let index = found.firstIndex(where: { $0.isSamePlace(as: result) }) {
        for route in result.routeNames where !found[index].routeNames.contains(route) {
          found[index].routeNames.append(route)
        }
      } else {
        found.append(result)
      }
    }
    let sameName = Dictionary(grouping: found) { "\($0.provider):\($0.name)" }
    return found.map { stop in
      var stop = stop
      if sameName["\(stop.provider):\(stop.name)"]?.count == 1 { stop.direction = nil }
      return stop
    }
  }

  // MARK: Helpers

  private static func get(_ path: String, _ query: [String: String] = [:]) async throws -> Any {
    var components = URLComponents(string: "\(baseURL)/\(path)")
    if !query.isEmpty {
      components?.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
    }
    guard let url = components?.url else { throw WatchAPIError.invalidResponse }
    let (data, response) = try await session.data(from: url)
    guard let http = response as? HTTPURLResponse else { throw WatchAPIError.invalidResponse }
    if http.statusCode == 429 {
      let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
      throw WatchAPIError.rateLimited(retryAfter: wait)
    }
    guard (200...299).contains(http.statusCode) else {
      throw WatchAPIError.server(http.statusCode)
    }
    return try JSONSerialization.jsonObject(with: data)
  }

  private static func encodePath(_ value: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/,")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }

  /// The Dart enum calls intercity buses `inter`; the API calls them `INT`.
  private static func cityCode(_ provider: String) -> String {
    provider.lowercased() == "inter" ? "INT" : provider.uppercased()
  }

  private static func providerCode(_ row: [String: Any], routeId: String) -> String {
    let code = (string(row["city_code"]) ?? String(routeId.prefix(3))).lowercased()
    return code == "int" ? "inter" : code
  }

  private static func objects(_ value: Any?) -> [[String: Any]] {
    (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
  }

  private static func string(_ value: Any?) -> String? {
    if let text = value as? String { return text.trimmedOrNil }
    if let number = value as? NSNumber { return number.stringValue }
    return nil
  }

  private static func int(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    return (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
  }

  /// Same formats as `_parseStopRealtimeUpdatedAt` in Dart: seconds,
  /// milliseconds or ISO 8601. A time in the future is not usable, nor is one
  /// before 2001-09-09: that is a placeholder, and its age in seconds would
  /// overflow a watch's 32-bit `Int`.
  private static func date(_ value: Any?, receivedAt: Date) -> Date? {
    guard let text = string(value) else { return nil }
    var parsed: Date?
    if let number = Double(text) {
      if number > 1_000_000_000 {
        parsed = Date(timeIntervalSince1970: number > 1_000_000_000_000 ? number / 1000 : number)
      }
    } else {
      let formatter = ISO8601DateFormatter()
      parsed = formatter.date(from: text)
      if parsed == nil {
        formatter.formatOptions.insert(.withFractionalSeconds)
        parsed = formatter.date(from: text)
      }
    }
    let latest = receivedAt.addingTimeInterval(15)
    return parsed.flatMap { $0.timeIntervalSince1970 < 1_000_000_000 || $0 > latest ? nil : $0 }
  }

  private static func double(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    return (value as? String).flatMap(Double.init)
  }
}
