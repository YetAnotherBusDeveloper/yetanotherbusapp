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

  func testWrongWatchClockDoesNotSkewArrivals() throws {
    let stop = try XCTUnwrap(
      try json(#"{"eta":300,"eta_reference_at":1797940000}"#) as? [String: Any]
    )
    XCTAssertEqual(WatchBusAPI.parseETA(stop, receivedAt: now).remaining(at: now), 300)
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
    XCTAssertEqual(stops.count, 1)
    XCTAssertEqual(stops[0].routeNames, ["2", "641"])
  }

  func testNearbyChecksNeighbouringCities() {
    let codes = WatchCity.nearest(latitude: 25.0478, longitude: 121.5170).map(\.code)
    XCTAssertEqual(Set(codes.prefix(2)), ["tpe", "nwt"])
    XCTAssertEqual(WatchCity.nearest(latitude: 22.63, longitude: 120.30).first?.code, "khh")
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
          .init(id: offset, eta: WatchETA(seconds: time, referenceAt: now), hasBus: offset == bus)
        }
      ).arrival(stopId: index)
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
