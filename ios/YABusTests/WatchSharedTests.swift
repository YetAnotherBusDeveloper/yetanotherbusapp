import Foundation
import XCTest

/// Covers the logic the watch app and its widgets share. The sources are built
/// into this test target because the watch app itself is a separate platform.
final class WatchSharedTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_797_948_500)

  private func json(_ text: String) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(text.utf8))
  }

  func testStopIdsMatchThePhone() {
    XCTAssertEqual(TransitID.stopId("33210"), 33210)
    // `_parseStopId` in Dart: hash = 17, then hash * 31 + unit.
    XCTAssertEqual(TransitID.stopId("A1"), (17 * 31 + 65) * 31 + 49)
    XCTAssertNotEqual(TransitID.stopId("101-11009"), TransitID.stopId("101-11010"))
    XCTAssertEqual(TransitID.routeKey(for: "TPE101320"), WatchFavorite.boarding(
      provider: "TPE", routeId: "TPE101320", routeName: "234", pathId: 0, pathName: nil,
      stopId: 1, stopName: "x"
    ).routeKey)
  }

  /// Expected values come from the Dart functions run with 64-bit integers, so
  /// a 32-bit watch must reach them too.
  func testHashesMatchThePhoneOn32BitWatches() {
    let routeKeys = [
      "TPE157463": 120_188_422, "TPE101320": 328_425_151, "NWT157462": 51_320_067,
      "INT1816": 1_124_849_204, "TXG277": 1_044_663_942,
    ]
    for (routeId, key) in routeKeys {
      XCTAssertEqual(TransitID.routeKey(for: routeId), key, routeId)
    }
    let stopIds: [String: Int64] = [
      "101-11009": 64_427_917, "TPE-213021": 82_962_416, "臺北車站-A": 614_874_225,
      "A\u{1F68C}": 2_341_951, "9223372036854775808": 2_014_255_218, "": 17,
    ]
    for (raw, id) in stopIds {
      XCTAssertEqual(TransitID.stopId(raw), id, raw)
    }
  }

  func testLargeStopIdsKeepTheirValue() throws {
    let id: Int64 = 3_000_000_000
    XCTAssertEqual(TransitID.stopId(" 3000000000 "), id)
    let stored = #"{"type":"boarding","provider":"tpe","stopId":3000000000,"routeId":"TPE1"}"#
    let favorite = try JSONDecoder().decode(WatchFavorite.self, from: Data(stored.utf8))
    XCTAssertEqual(favorite.stopId, id)
    let encoded = try JSONEncoder().encode(favorite)
    XCTAssertEqual(try JSONDecoder().decode(WatchFavorite.self, from: encoded), favorite)
    XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains(#""stopId":3000000000"#))

    let root = try json(
      #"{"routes":{"R":{"paths":[{"pathid":0,"stops":[{"stopid":3000000000,"eta":60}]}]}}}"#)
    let path = try XCTUnwrap(WatchBusAPI.parseBatchRealtime(root, receivedAt: now)["R"]?.first)
    XCTAssertEqual(path.arrival(stopId: favorite.stopId)?.eta.seconds, 60)
  }

  func testPhoneGroupsKeepOrderAndSkipUnusableItems() throws {
    let payload = """
      {"回家":[{"type":"station","provider":"tpe","stationId":"TPE1895","stationName":"臺北車站"}],
       "通勤":[{"provider":"tpe","routeKey":7,"pathId":1,"stopId":5,"routeId":"TPE1","routeName":"307"},
               {"type":"boarding","provider":"tpe","routeKey":7,"pathId":1,"stopId":6}]}
      """
    let groups = try XCTUnwrap(
      WatchFavoriteStore.decodePhoneGroups(json: payload, order: ["通勤", "回家", "gone"])
    )
    XCTAssertEqual(groups.map(\.name), ["通勤", "回家"])
    XCTAssertEqual(groups[0].items.map(\.id), ["tpe:7:1:5"])
    XCTAssertEqual(groups[1].items.first?.kind, .station)
    XCTAssertNil(WatchFavoriteStore.decodePhoneGroups(json: "nope", order: []))
  }

  func testWatchFavoritesSurvivePhoneSync() throws {
    let suite = "WatchSharedTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = WatchFavoriteStore(defaults: defaults)
    XCTAssertNil(store.currentGroup)

    let mine = WatchFavorite.station(provider: "tpe", id: "A", name: "甲")
    let shared = WatchFavorite.station(provider: "tpe", id: "B", name: "乙")
    store.localItems = [mine, shared]
    XCTAssertEqual(store.groups.map(\.name), [WatchFavoriteStore.watchGroupName])

    store.phoneGroups = [WatchFavoriteGroup(name: "通勤", items: [shared])]
    XCTAssertEqual(store.groups.map(\.name), ["通勤", WatchFavoriteStore.watchGroupName])
    XCTAssertEqual(store.groups[1].items, [mine], "A stop saved on both shows once")

    store.selectedGroup = "deleted on the phone"
    XCTAssertEqual(store.currentGroup?.name, "通勤")
  }

  func testETACountsDownThenFreezesWhenStale() {
    let eta = WatchETA(seconds: 200, referenceAt: now)
    XCTAssertEqual(eta.text(at: now), "3分")
    XCTAssertEqual(eta.level(at: now), .normal)
    XCTAssertEqual(eta.remaining(at: now + 30), 170)
    XCTAssertEqual(eta.level(at: now + 30), .soon)
    XCTAssertEqual(eta.remaining(at: now + 600), 110, "Stale data must not reach zero")
    XCTAssertFalse(eta.isStale(at: now + 60))
    XCTAssertTrue(eta.isStale(at: now + 121))
    XCTAssertNotNil(eta.usable(at: now + 599))
    XCTAssertNil(eta.usable(at: now + 601), "An hour-old time must not look current")
    XCTAssertEqual(WatchETA(seconds: 40, referenceAt: now).text(at: now), "40秒")
    XCTAssertEqual(WatchETA(seconds: 5, referenceAt: now).text(at: now + 9), "進站中")
    XCTAssertEqual(WatchETA(message: "末班駛離", referenceAt: now).text(at: now), "末班駛離")
    XCTAssertEqual(WatchETA(referenceAt: now).text(at: now), "--")
  }

  func testRealtimeFindsBusAndNextArrival() throws {
    let root = try json(
      """
      {"routes":{"R":{"paths":[{"pathid":1,"name":"板橋","stops":[
        {"stopid":"1","eta":0,"message":"","buses":[{"id":"AAA"}],"etas":[]},
        {"stopid":"2","eta":60,"message":"","buses":[],"etas":[]},
        {"stopid":"3","eta":150,"message":"","eta_reference_at":1797948490,"buses":[],
         "etas":[{"eta":900},{"eta":150}]},
        {"stopid":"4","eta":null,"message":"尚未發車","buses":[{"id":"BBB"}],"etas":[]}]}]}}}
      """)
    let path = try XCTUnwrap(WatchBusAPI.parseBatchRealtime(root, receivedAt: now)["R"]?.first)
    let arrival = try XCTUnwrap(path.arrival(stopId: 3))
    XCTAssertEqual(arrival.stopsAway, 2, "A bus past the stop does not count")
    XCTAssertEqual(arrival.direction, "板橋")
    XCTAssertEqual(arrival.eta.remaining(at: now), 140)
    XCTAssertEqual(arrival.eta.following, [900])
    XCTAssertEqual(path.arrival(stopId: 4)?.eta.message, "尚未發車")
    XCTAssertNil(path.arrival(stopId: 99))
  }

  private func eta(_ text: String, receivedAt: Date) throws -> WatchETA {
    let stop = try XCTUnwrap(try json(text) as? [String: Any])
    return WatchBusAPI.parseETA(stop, receivedAt: receivedAt)
  }

  func testRepeatedOldEstimateStaysOld() throws {
    // `now` is 1797948500; this estimate was worked out three minutes earlier.
    let old = #"{"eta":180,"updated_at":1797948320,"eta_reference_at":1797948320}"#
    for time in [now, now + 5] {
      let estimate = try eta(old, receivedAt: time)
      XCTAssertTrue(estimate.isStale(at: time))
      XCTAssertEqual(estimate.remaining(at: time), 90, "Must not start over at 180")
    }
    XCTAssertNil(try eta(old, receivedAt: now + 500).usable(at: now + 500))
  }

  func testSourceTimeDecidesAgeAndReferenceDecidesCountdown() throws {
    let estimate = try eta(
      #"{"eta":300,"updated_at":1797948300,"eta_reference_at":1797948490}"#, receivedAt: now)
    XCTAssertEqual(estimate.remaining(at: now), 290)
    XCTAssertTrue(estimate.isStale(at: now))

    for stamp in ["1797948490", "1797948490000", #""1797948490""#, #""2026-12-22T22:08:10+08:00""#,
      #""2026-12-22T14:08:10.000Z""#]
    {
      let parsed = try eta(#"{"eta":300,"eta_reference_at":\#(stamp)}"#, receivedAt: now)
      XCTAssertEqual(parsed.remaining(at: now), 290, stamp)
    }
    // Without a calculation time `eta` is already adjusted for the source's age.
    let adjusted = try eta(#"{"eta":45,"updated_at":1797948440}"#, receivedAt: now)
    XCTAssertEqual(adjusted.remaining(at: now), 45)
    XCTAssertEqual(adjusted.updatedAt, now - 60)
    let future = try eta(#"{"eta":300,"eta_reference_at":1797952100}"#, receivedAt: now)
    XCTAssertEqual(future.remaining(at: now), 300)
    XCTAssertFalse(future.isStale(at: now))

    let message = try eta(#"{"eta":null,"message":"末班駛離","updated_at":1797940000}"#, receivedAt: now)
    XCTAssertEqual(message.usable(at: now)?.text(at: now), "末班駛離")
  }

  func testPlaceholderDatesAreIgnored() throws {
    for stamp in ["0001-01-01T00:00:00Z", "2001-09-08T00:00:00Z"] {
      let estimate = try eta(
        #"{"eta":300,"updated_at":1797948480,"eta_reference_at":"\#(stamp)"}"#, receivedAt: now)
      XCTAssertEqual(estimate.referenceAt, now, stamp)
      // The source is fresh, so the count runs from `referenceAt`: from a year
      // 1 date that would trap on a 32-bit watch.
      XCTAssertEqual(WatchArrival(eta: estimate).next(at: now, loadedAt: now)?.left, 300, stamp)
      XCTAssertNil(try eta(#"{"eta":300,"updated_at":"\#(stamp)"}"#, receivedAt: now).sourceAt, stamp)
    }
  }

  func testExpiredEstimatesDoNotHideLiveOnes() throws {
    func route(_ name: String, _ seconds: Int, sourceAge: TimeInterval) -> WatchStation.Route {
      .init(
        routeId: name, name: name, pathId: 0, pathName: "", stopId: 1,
        eta: WatchETA(seconds: seconds, referenceAt: now, sourceAt: now - sourceAge))
    }
    let expired = route("307", 20, sourceAge: 660)
    let live = route("2", 180, sourceAge: 20)
    XCTAssertLessThan(live.eta.sortValue(at: now), expired.eta.sortValue(at: now))
    let station = WatchStation(
      id: "S", name: "S", provider: "tpe",
      sides: [.init(id: "a", label: "A", routes: [expired, live])])
    XCTAssertEqual(station.soonest(at: now)?.routeName, "2")

    let old = WatchArrival(
      eta: WatchETA(seconds: 30, referenceAt: now - 660, sourceAt: now - 660, following: [720]))
    XCTAssertNil(old.next(at: now, loadedAt: now), "The later bus is just as old")
    let fresh = WatchArrival(eta: WatchETA(seconds: 800, referenceAt: now, sourceAt: now))
    XCTAssertEqual(
      fresh.next(at: now + 720, loadedAt: now)?.left, 80, "Planned entries must not expire")
  }

  func testNextBusTakesOverWhenTheFirstHasGone() throws {
    let boarding = WatchArrival(
      eta: WatchETA(seconds: 60, referenceAt: now, following: [300]), stopsAway: 1)
    XCTAssertEqual(boarding.next(at: now, loadedAt: now)?.arrival.stopsAway, 1)
    XCTAssertEqual(boarding.next(at: now + 90, loadedAt: now)?.left, -30, "Shown as arriving for a minute")
    let second = try XCTUnwrap(boarding.next(at: now + 120, loadedAt: now))
    XCTAssertEqual(second.left, 180)
    XCTAssertEqual(second.arrival.eta.text(at: now + 120, cap: 900), "3分")
    XCTAssertNil(second.arrival.stopsAway)
    XCTAssertNil(boarding.next(at: now + 400, loadedAt: now))

    func route(_ name: String, _ seconds: Int, _ following: [Int] = []) -> WatchStation.Route {
      .init(
        routeId: name, name: name, pathId: 0, pathName: "", stopId: 1,
        eta: WatchETA(seconds: seconds, referenceAt: now, following: following))
    }
    let station = WatchStation(
      id: "S", name: "S", provider: "tpe",
      sides: [.init(id: "a", label: "A", routes: [route("2", 400), route("307", 60, [300])])])
    let soonest = try XCTUnwrap(station.soonest(at: now))
    XCTAssertEqual(
      [0, 120, 400].map { soonest.next(at: now + $0, loadedAt: now)?.arrival.routeName }, ["307", "307", "2"])
  }

  func testStationPicksSoonestRealArrival() throws {
    let root = try json(
      """
      {"station_id":"S","station_name":"臺北車站","sides":[{"side_id":"a","label":"A","direction":null,
        "routes":[{"routeid":"TPE1","route_name":"274","pathid":0,"path_name":"x","stopid":"1",
                   "eta":null,"message":"末班駛離"},
                  {"routeid":"TPE2","route_name":"310","pathid":0,"path_name":"台北","stopid":"2",
                   "eta":793,"message":""}]},
       {"side_id":"b","label":"B","routes":[{"routeid":"TPE3","route_name":"2","pathid":0,
         "path_name":"臺大醫院","stopid":"3","eta":300,"message":""}]}]}
      """)
    let station = try WatchBusAPI.parseStation(root, provider: "tpe", receivedAt: now)
    XCTAssertEqual(station.soonest(at: now)?.routeName, "2")
    XCTAssertEqual(station.sides.count, 2)
    XCTAssertThrowsError(try WatchBusAPI.parseStation([:], provider: "tpe", receivedAt: now))
  }

  func testSearchRowsMergeByRouteAndStop() throws {
    let routes = WatchBusAPI.parseRouteResults(
      try json(
        """
        [{"routeid":"TPE9","route_name":"TPE9","path_name":"Unknown","city_code":"TPE"},
         {"routeid":"TPE1","route_name":"307","path_name":"板橋","city_code":"TPE"},
         {"routeid":"TPE1","route_name":"307","path_name":"撫遠街","city_code":"TPE"},
         {"routeid":"INT1","route_name":"1816","path_name":"桃園","city_code":"INT"}]
        """))
    XCTAssertEqual(routes.map(\.id), ["TPE1", "INT1"])
    XCTAssertEqual(routes[0].description, "板橋 / 撫遠街")
    XCTAssertEqual(routes[1].provider, "inter", "The phone calls intercity buses `inter`")

    let stops = WatchBusAPI.parseStopResults(
      try json(
        """
        [{"routeid":"TPE1","stopid":"1","stop_name":"臺北車站","distance":80.1,"route_name":"2","city_code":"TPE"},
         {"routeid":"TPE2","stopid":"9","stop_name":"臺北車站","distance":80.1,"route_name":"641","city_code":"TPE"}]
        """))
    XCTAssertEqual(stops.count, 2, "Unknown positions cannot be assumed to be one place")
  }

  func testOnlyStopsAtOnePoleMerge() throws {
    // Real stops: the first two are 6 m apart but are different stations, and
    // the third is 7 km away. The fourth shares the third's pole.
    let stops = WatchBusAPI.parseStopResults(
      try json(
        """
        [{"routeid":"TXG277","stopid":"13604","stop_name":"活動中心","route_name":"277","path_name":"豐原","city_code":"TXG","lat":24.222962,"lon":120.809999},
         {"routeid":"TXG278","stopid":"13603","stop_name":"活動中心","route_name":"278","city_code":"TXG","lat":24.222994,"lon":120.810048},
         {"routeid":"TXG227","stopid":"6035","stop_name":"活動中心","route_name":"227","city_code":"TXG","lat":24.234505,"lon":120.74394},
         {"routeid":"TXG228","stopid":"6036","stop_name":"活動中心","route_name":"228","city_code":"TXG","lat":24.234505,"lon":120.74394},
         {"routeid":"TXG1","stopid":"7","stop_name":"豐原","route_name":"1","path_name":"臺中","city_code":"TXG","lat":24.25,"lon":120.72}]
        """))
    XCTAssertEqual(stops.map(\.rawStopId), ["13604", "13603", "6035", "7"])
    XCTAssertEqual(stops.map(\.routeNames), [["277"], ["278"], ["227", "228"], ["1"]])
    XCTAssertEqual(Set(stops.map(\.id)).count, 4)
    XCTAssertEqual(stops.map(\.direction), ["豐原", nil, nil, nil], "Only shown when needed")
  }

  func testNearbyChecksNeighbouringCities() {
    let codes = WatchCity.nearest(latitude: 25.0478, longitude: 121.5170).map(\.code)
    XCTAssertEqual(Set(codes.prefix(2)), ["tpe", "nwt"])
    XCTAssertEqual(WatchCity.nearest(latitude: 22.63, longitude: 120.30).first?.code, "khh")
  }

  func testNearbyAsksTheCityYouAreInEvenWhenItsCentreIsFar() {
    let fulong = WatchCity.around(latitude: 25.0203, longitude: 121.9447).map(\.code)
    XCTAssertTrue(fulong.contains("nwt"))
    XCTAssertEqual(Set(fulong).count, fulong.count)
    for city in WatchCity.all {
      XCTAssertTrue((city.south...city.north).contains(city.latitude), city.code)
      XCTAssertTrue((city.west...city.east).contains(city.longitude), city.code)
    }
  }

  func testRefreshRunsEveryFiveSecondsAndBacksOff() {
    var pace = RefreshPace()
    XCTAssertEqual(pace.delay(after: nil, took: 0.5), 4.5)
    XCTAssertEqual(pace.delay(after: nil, took: 9), 1, "Never hammers a slow server")
    let failure = WatchAPIError.server(500)
    XCTAssertEqual([1, 2, 3, 4, 5, 6].map { _ in pace.delay(after: failure, took: 1) },
      [5, 10, 20, 40, 60, 60])
    XCTAssertEqual(pace.delay(after: nil, took: 0), 5)
    XCTAssertEqual(
      pace.delay(after: WatchAPIError.rateLimited(retryAfter: 90), took: 0), 90)
  }

  func testApproachStripStaysShort() {
    let stops = ["甲", "乙", "丙", "丁", "戊", "己", "庚"]
    func nodes(_ mine: Int, _ away: Int) -> [WatchApproach.Node] {
      WatchApproach.nodes(stops: stops, mine: mine, away: away)
    }
    XCTAssertEqual(nodes(3, 2), [.stop, .bus("乙"), .stop, .mine("丁"), .stop])
    XCTAssertEqual(nodes(6, 5), [.stop, .bus("乙"), .stop, .skipped, .mine("庚")])
    XCTAssertEqual(nodes(0, 0), [.bus("甲"), .stop])
    XCTAssertEqual(nodes(1, 3), [], "A bus before the first stop cannot be drawn")
  }

  func testBusIsEstimatedWhenTheFeedHasNoPositions() {
    func away(_ times: [Int?], to index: Int, bus: Int? = nil) -> WatchArrival? {
      WatchRealtimePath(
        id: 0, name: "撫遠街",
        stops: times.enumerated().map { offset, time in
          .init(id: Int64(offset), eta: WatchETA(seconds: time, referenceAt: now), hasBus: offset == bus)
        }
      ).arrival(stopId: Int64(index))
    }
    // Times fall from 840 to 60 at stop 2: that is where the bus is heading.
    let estimate = away([600, 840, 60, nil, 180, 240], to: 4)
    XCTAssertEqual(estimate?.stopsAway, 2)
    XCTAssertEqual(estimate?.isEstimated, true)
    XCTAssertNil(away([600, 700, 800], to: 2)?.stopsAway, "May not have departed yet")
    XCTAssertEqual(away([60, 120, 180], to: 2, bus: 1)?.stopsAway, 1)
    XCTAssertEqual(away([60, 120, 180], to: 2, bus: 1)?.isEstimated, false)
    XCTAssertNil(away([60, 120, 180], to: 1, bus: 2)?.stopsAway, "The bus has passed")
  }
}
