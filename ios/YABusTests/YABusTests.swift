import Flutter
import UIKit
import UserNotifications
import XCTest

@testable import YABus

class YABusTests: XCTestCase {

  func testPushSceneColdStartOnlyForExplicitReviewOrDefaultTap() {
    let trip = ["gcm.message_id": "1", "type": "trip_request", "request_id": "trip_1",
                "link": "/route/tpe/1", "other": "not forwarded"]
    let review = AnnouncementPushBridge.openData(action: "yabus_trip_review", userInfo: trip)
    XCTAssertEqual(review?["request_id"], "trip_1")
    XCTAssertNil(review?["other"])
    XCTAssertNil(AnnouncementPushBridge.openData(action: UNNotificationDismissActionIdentifier, userInfo: trip))
    XCTAssertNil(AnnouncementPushBridge.openData(action: "yabus_boarding_boarded", userInfo: trip))
    XCTAssertNil(AnnouncementPushBridge.openData(action: "yabus_boarding_not_boarded", userInfo: trip))
    XCTAssertEqual(AnnouncementPushBridge.openData(
      action: UNNotificationDefaultActionIdentifier, userInfo: ["announcement_id": "legacy"]
    )?["announcement_id"], "legacy")
  }

  func testRouteShareTapForwardsOnlyItsIdAndLink() {
    let share = ["gcm.message_id": "2", "type": "route_share", "share_id": "rs_1",
                 "link": "/route/tpe/1?routeId=TPE1", "other": "not forwarded"]
    let opened = AnnouncementPushBridge.openData(action: UNNotificationDefaultActionIdentifier, userInfo: share)
    XCTAssertEqual(opened?["type"], "route_share")
    XCTAssertEqual(opened?["share_id"], "rs_1")
    XCTAssertNil(opened?["other"])
    XCTAssertNil(AnnouncementPushBridge.openData(action: UNNotificationDismissActionIdentifier, userInfo: share))
    var unknown = share
    unknown["type"] = "something_else"
    XCTAssertNil(AnnouncementPushBridge.openData(action: UNNotificationDefaultActionIdentifier, userInfo: unknown))
  }

  func testBusArrivalAttributesEncoding() throws {
    let attributes = BusArrivalAttributes(
      routeName: "307",
      pathName: "往板橋",
      routeKey: 307,
      provider: "twn",
      pathId: 0
    )

    XCTAssertEqual(attributes.routeName, "307")
    XCTAssertEqual(attributes.pathName, "往板橋")
    XCTAssertEqual(attributes.routeKey, 307)
    XCTAssertEqual(attributes.provider, "twn")
    XCTAssertEqual(attributes.pathId, 0)
  }

  private func boardingProgress(
    value: Int,
    etaSeconds: Int? = nil,
    etaMessage: String? = nil
  ) -> BusArrivalAttributes.ContentState {
    BusArrivalAttributes.ContentState(
      displayStopId: 12,
      displayStopName: "上車站",
      alertStopName: nil,
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: ["前一站", "上車站"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 1,
      modeLabel: "等待上車",
      statusText: nil,
      etaSeconds: etaSeconds,
      etaMessage: etaMessage,
      vehicleId: nil,
      progressValue: value,
      progressTotal: 2,
      updatedAt: Date(timeIntervalSince1970: 0)
    )
  }

  func testUnknownBoardingProgressDoesNotInferArrivalFromPlaceholderStops() {
    let unavailable = boardingProgress(value: 0)
    let lastBusLeft = boardingProgress(value: 0, etaMessage: "末班車已過")

    XCTAssertNil(unavailable.progressRemainingStops)
    XCTAssertFalse(unavailable.progressIsArriving)
    XCTAssertNil(lastBusLeft.progressRemainingStops)
    XCTAssertFalse(lastBusLeft.progressIsArriving)
  }

  func testArrivalCanComeFromEtaOrKnownProgress() {
    let arrivingEta = boardingProgress(value: 0, etaSeconds: 35)
    let busAtBoardingStop = boardingProgress(value: 2)

    XCTAssertNil(arrivingEta.progressRemainingStops)
    XCTAssertTrue(arrivingEta.progressIsArriving)
    XCTAssertEqual(busAtBoardingStop.progressRemainingStops, 0)
    XCTAssertTrue(busAtBoardingStop.progressIsArriving)
  }

  func testContentStateRoundTrip() throws {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 100,
      displayStopName: "臺北車站",
      alertStopName: "臺北車站",
      previousStopName: "善導寺",
      nextStopName: "西門町",
      lineStopNames: ["善導寺", "臺北車站", "西門町"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: "尚未上車",
      statusText: "往板橋 · 上車站 臺北車站",
      etaSeconds: 125,
      etaMessage: nil,
      vehicleId: "EAL-5957",
      progressValue: 1,
      progressTotal: 5,
      updatedAt: Date(timeIntervalSince1970: 1700000000)
    )

    let encoder = JSONEncoder()
    let data = try encoder.encode(state)

    let decoder = JSONDecoder()
    let decoded = try decoder.decode(BusArrivalAttributes.ContentState.self, from: data)

    XCTAssertEqual(decoded.displayStopId, 100)
    XCTAssertEqual(decoded.displayStopName, "臺北車站")
    XCTAssertEqual(decoded.alertStopName, "臺北車站")
    XCTAssertEqual(decoded.previousStopName, "善導寺")
    XCTAssertEqual(decoded.nextStopName, "西門町")
    XCTAssertEqual(decoded.lineStopNames, ["善導寺", "臺北車站", "西門町"])
    XCTAssertEqual(decoded.lineCurrentStopIndex, 1)
    XCTAssertEqual(decoded.lineHighlightedStopIndex, 2)
    XCTAssertEqual(decoded.modeLabel, "尚未上車")
    XCTAssertEqual(decoded.statusText, "往板橋 · 上車站 臺北車站")
    XCTAssertEqual(decoded.etaSeconds, 125)
    XCTAssertNil(decoded.etaMessage)
    XCTAssertEqual(decoded.vehicleId, "EAL-5957")
    XCTAssertEqual(decoded.progressValue, 1)
    XCTAssertEqual(decoded.progressTotal, 5)
    XCTAssertEqual(decoded.updatedAt, Date(timeIntervalSince1970: 1700000000))
  }

  func testContentStateWithMessage() throws {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 101,
      displayStopName: "西門町",
      alertStopName: nil,
      previousStopName: "臺北車站",
      nextStopName: "龍山寺",
      lineStopNames: ["臺北車站", "西門町", "龍山寺"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 1,
      modeLabel: nil,
      statusText: "最近站牌 西門町",
      etaSeconds: nil,
      etaMessage: "即將進站",
      vehicleId: nil,
      progressValue: nil,
      progressTotal: nil,
      updatedAt: Date()
    )

    let encoder = JSONEncoder()
    let data = try encoder.encode(state)
    let decoded = try JSONDecoder().decode(BusArrivalAttributes.ContentState.self, from: data)

    XCTAssertEqual(decoded.displayStopId, 101)
    XCTAssertEqual(decoded.displayStopName, "西門町")
    XCTAssertNil(decoded.alertStopName)
    XCTAssertEqual(decoded.previousStopName, "臺北車站")
    XCTAssertEqual(decoded.nextStopName, "龍山寺")
    XCTAssertEqual(decoded.lineStopNames, ["臺北車站", "西門町", "龍山寺"])
    XCTAssertEqual(decoded.lineCurrentStopIndex, 1)
    XCTAssertEqual(decoded.lineHighlightedStopIndex, 1)
    XCTAssertEqual(decoded.statusText, "最近站牌 西門町")
    XCTAssertNil(decoded.etaSeconds)
    XCTAssertEqual(decoded.etaMessage, "即將進站")
    XCTAssertNil(decoded.vehicleId)
    XCTAssertNil(decoded.progressValue)
    XCTAssertNil(decoded.progressTotal)
  }

  func testContentStateHashable() {
    let state1 = BusArrivalAttributes.ContentState(
      displayStopId: 102,
      displayStopName: "龍山寺",
      alertStopName: "龍山寺",
      previousStopName: "西門町",
      nextStopName: "江子翠",
      lineStopNames: ["西門町", "龍山寺", "江子翠"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: "已上車",
      statusText: "已上車 · 最近站牌 西門町",
      etaSeconds: 60,
      etaMessage: nil,
      vehicleId: "ABC-1234",
      progressValue: 3,
      progressTotal: 7,
      updatedAt: Date(timeIntervalSince1970: 1700000000)
    )

    let state2 = BusArrivalAttributes.ContentState(
      displayStopId: 102,
      displayStopName: "龍山寺",
      alertStopName: "龍山寺",
      previousStopName: "西門町",
      nextStopName: "江子翠",
      lineStopNames: ["西門町", "龍山寺", "江子翠"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: "已上車",
      statusText: "已上車 · 最近站牌 西門町",
      etaSeconds: 60,
      etaMessage: nil,
      vehicleId: "ABC-1234",
      progressValue: 3,
      progressTotal: 7,
      updatedAt: Date(timeIntervalSince1970: 1700000000)
    )

    XCTAssertEqual(state1, state2)
    XCTAssertEqual(state1.hashValue, state2.hashValue)
  }

  func testEtaTimerIntervalUsesUpdatedAtAndEtaSeconds() {
    let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 102,
      displayStopName: "龍山寺",
      alertStopName: nil,
      previousStopName: "西門町",
      nextStopName: "江子翠",
      lineStopNames: ["西門町", "龍山寺", "江子翠"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: "已上車",
      statusText: "已上車 · 最近站牌 西門町",
      etaSeconds: 125,
      etaMessage: nil,
      vehicleId: "ABC-1234",
      progressValue: 3,
      progressTotal: 7,
      updatedAt: updatedAt
    )

    XCTAssertEqual(state.etaTimerInterval?.lowerBound, updatedAt)
    XCTAssertEqual(
      state.etaTimerInterval?.upperBound,
      updatedAt.addingTimeInterval(125)
    )
    XCTAssertFalse(state.etaShowsHours)
  }

  func testCompactCountdownKeepsItsDeadlineWithoutAnotherUpdate() throws {
    let state = boardingProgress(value: 1, etaSeconds: 20)
    let interval = try XCTUnwrap(state.etaTimerInterval)
    XCTAssertEqual(interval.lowerBound, state.updatedAt)
    XCTAssertEqual(interval.upperBound, state.updatedAt.addingTimeInterval(20))
    XCTAssertFalse(state.etaShowsHours)

    let arriving = boardingProgress(value: 1, etaSeconds: 0)
    XCTAssertNil(arriving.etaTimerInterval)
    XCTAssertEqual(arriving.compactEtaLabel, "進站")
    let message = boardingProgress(value: 1, etaSeconds: 20, etaMessage: "即將進站")
    XCTAssertNil(message.etaTimerInterval)
    XCTAssertEqual(message.compactEtaLabel, "進站")
  }

  func testEtaTimerIntervalIsDisabledWhenMessageIsPresent() {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 101,
      displayStopName: "西門町",
      alertStopName: nil,
      previousStopName: "臺北車站",
      nextStopName: "龍山寺",
      lineStopNames: ["臺北車站", "西門町", "龍山寺"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 1,
      modeLabel: nil,
      statusText: "最近站牌 西門町",
      etaSeconds: 45,
      etaMessage: "即將進站",
      vehicleId: nil,
      progressValue: nil,
      progressTotal: nil,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertTrue(state.hasEtaMessage)
    XCTAssertNil(state.etaTimerInterval)
  }

  func testEtaShowsHoursForLongCountdowns() {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 103,
      displayStopName: "板橋公車站",
      alertStopName: nil,
      previousStopName: "江子翠",
      nextStopName: "新埔",
      lineStopNames: ["江子翠", "板橋公車站", "新埔"],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: "尚未上車",
      statusText: "公車還有 8 站",
      etaSeconds: 3_900,
      etaMessage: nil,
      vehicleId: nil,
      progressValue: 1,
      progressTotal: 10,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertTrue(state.etaShowsHours)
  }

  func testLiveActivityBridgeSingleton() {
    let bridge1 = LiveActivityBridge.shared
    let bridge2 = LiveActivityBridge.shared
    XCTAssertTrue(bridge1 === bridge2)
  }

  func testForegroundTripMarkerDoesNotMigrateWithPreferences() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }
    let first = root.appendingPathComponent("first", isDirectory: true)
    let other = root.appendingPathComponent("other", isDirectory: true)
    XCTAssertNil(AppLaunchBridge.foregroundTripInstallation(create: false, in: first))
    XCTAssertFalse(files.fileExists(atPath: first.path))
    let saved = try XCTUnwrap(AppLaunchBridge.foregroundTripInstallation(create: true, in: first))
    XCTAssertNotNil(UUID(uuidString: saved))
    let directory = first.appendingPathComponent("ForegroundTrips", isDirectory: true)
    let attributes = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(attributes.isExcludedFromBackup, true)
    XCTAssertEqual(AppLaunchBridge.foregroundTripInstallation(create: false, in: first), saved)
    XCTAssertNil(AppLaunchBridge.foregroundTripInstallation(create: false, in: other))
    let fresh = try XCTUnwrap(AppLaunchBridge.foregroundTripInstallation(create: true, in: other))
    XCTAssertNotEqual(fresh, saved)
  }

  func testStationWidgetDeepLinkCreatesStationLaunchTarget() throws {
    let url = try XCTUnwrap(
      URL(string: "yabus://station?provider=tpe&stationId=TPE-STATION-1")
    )
    let payload = try XCTUnwrap(AppLaunchBridge.shared.payloadForTesting(url: url))

    XCTAssertEqual(payload["target"] as? String, "station_detail")
    XCTAssertEqual(payload["provider"] as? String, "tpe")
    XCTAssertEqual(payload["stationId"] as? String, "TPE-STATION-1")
  }

  func testStationUniversalLinkCreatesStationLaunchTarget() throws {
    let url = try XCTUnwrap(
      URL(string: "https://busapp.avianjay.sbs/station/tpe/TPE-STATION-1")
    )
    let payload = try XCTUnwrap(AppLaunchBridge.shared.payloadForTesting(url: url))

    XCTAssertEqual(payload["target"] as? String, "station_detail")
    XCTAssertEqual(payload["provider"] as? String, "tpe")
    XCTAssertEqual(payload["stationId"] as? String, "TPE-STATION-1")
  }

  func testLiveActivityDeepLinkPreservesSourceFlag() throws {
    let url = try XCTUnwrap(
      URL(string: "yabus://route?provider=txg&routeKey=300&pathId=1&stopId=42&source=live_activity")
    )
    let payload = try XCTUnwrap(AppLaunchBridge.shared.payloadForTesting(url: url))

    XCTAssertEqual(payload["target"] as? String, "route_detail")
    XCTAssertEqual(payload["provider"] as? String, "txg")
    XCTAssertEqual(payload["routeKey"] as? Int, 300)
    XCTAssertEqual(payload["pathId"] as? Int, 1)
    XCTAssertEqual(payload["stopId"] as? Int, 42)
    XCTAssertEqual(payload["source"] as? String, "live_activity")
  }

  func testPhaseAndProgressHelpersForWaitingAndBoardedStates() {
    let waiting = BusArrivalAttributes.ContentState(
      displayStopId: 101,
      displayStopName: "西門町",
      alertStopName: nil,
      previousStopName: "臺北車站",
      nextStopName: "龍山寺",
      lineStopNames: ["臺北車站", "西門町", "龍山寺"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 1,
      modeLabel: "等待上車",
      statusText: "公車進站",
      etaSeconds: 180,
      etaMessage: nil,
      vehicleId: "EAL-6059",
      progressValue: 2,
      progressTotal: 5,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertTrue(waiting.isWaitingPhase)
    XCTAssertFalse(waiting.isBoardedPhase)
    XCTAssertEqual(waiting.currentBusStopLabel, "臺北車站")
    XCTAssertEqual(waiting.phase, .waiting)
    XCTAssertEqual(
      waiting.track, .init(segments: 4, position: 1, isCut: false, hasTarget: true))

    let boarded = BusArrivalAttributes.ContentState(
      displayStopId: 102,
      displayStopName: "龍山寺",
      alertStopName: "龍山寺",
      previousStopName: "西門町",
      nextStopName: "江子翠",
      lineStopNames: ["西門町", "龍山寺", "江子翠"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 1,
      modeLabel: "已上車",
      statusText: "車程",
      etaSeconds: 90,
      etaMessage: nil,
      vehicleId: "EAL-6059",
      progressValue: 5,
      progressTotal: 5,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertTrue(boarded.isBoardedPhase)
    XCTAssertFalse(boarded.isWaitingPhase)
    XCTAssertEqual(boarded.phase, .boarded)
    XCTAssertEqual(
      boarded.track, .init(segments: 4, position: 4, isCut: false, hasTarget: true))

    let noBusYet = BusArrivalAttributes.ContentState(
      displayStopId: 101,
      displayStopName: "西門町",
      alertStopName: nil,
      previousStopName: "臺北車站",
      nextStopName: "龍山寺",
      lineStopNames: ["臺北車站", "西門町", "龍山寺"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 1,
      modeLabel: "等待上車",
      statusText: "尚未發車",
      etaSeconds: nil,
      etaMessage: "尚未發車",
      vehicleId: nil,
      progressValue: 0,
      progressTotal: 5,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertNil(noBusYet.currentBusStopLabel)

    let locatingNoBus = BusArrivalAttributes.ContentState(
      displayStopId: 100,
      displayStopName: "等待定位中",
      alertStopName: nil,
      previousStopName: nil,
      nextStopName: "西門町",
      lineStopNames: ["臺北車站", "西門町", "龍山寺"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 0,
      modeLabel: "定位中",
      statusText: "往板橋",
      etaSeconds: nil,
      etaMessage: nil,
      vehicleId: nil,
      progressValue: nil,
      progressTotal: nil,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertNil(locatingNoBus.currentBusStopLabel)
    XCTAssertNil(locatingNoBus.track.position)
  }

  func testJustBoardedProgressStartsNearBeginningAndCompactEtaLabelIsDeterministic() {
    let justBoarded = BusArrivalAttributes.ContentState(
      displayStopId: 47,
      displayStopName: "臺中市議會",
      alertStopName: "臺中市議會",
      previousStopName: "中山醫學大學",
      nextStopName: "文心南三民西路口",
      lineStopNames: ["中山醫學大學", "文心南三民西路口", "臺中市議會"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 2,
      modeLabel: "已上車",
      statusText: "最近站牌 中山醫學大學 · 公車還有 12 站",
      etaSeconds: 1341,
      etaMessage: nil,
      vehicleId: "EAL-5959",
      progressValue: 1,
      progressTotal: 13,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    XCTAssertEqual(justBoarded.progressRemainingStops, 12)
    XCTAssertEqual(
      justBoarded.track, .init(segments: 12, position: 0, isCut: false, hasTarget: true))
    XCTAssertTrue(justBoarded.track.showsDots)
    XCTAssertEqual(justBoarded.compactEtaLabel, "23分")

    let arriving = BusArrivalAttributes.ContentState(
      displayStopId: 47,
      displayStopName: "臺中市議會",
      alertStopName: "臺中市議會",
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: [],
      lineCurrentStopIndex: nil,
      lineHighlightedStopIndex: nil,
      modeLabel: "已上車",
      statusText: nil,
      etaSeconds: 0,
      etaMessage: nil,
      vehicleId: "EAL-5959",
      progressValue: 13,
      progressTotal: 13,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    XCTAssertEqual(arriving.compactEtaLabel, "進站")

    let noEtaFallsBackToStops = BusArrivalAttributes.ContentState(
      displayStopId: 47,
      displayStopName: "臺中市議會",
      alertStopName: "臺中市議會",
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: [],
      lineCurrentStopIndex: nil,
      lineHighlightedStopIndex: nil,
      modeLabel: "已上車",
      statusText: nil,
      etaSeconds: nil,
      etaMessage: nil,
      vehicleId: "EAL-5959",
      progressValue: 1,
      progressTotal: 13,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    XCTAssertEqual(noEtaFallsBackToStops.compactEtaLabel, "12站")
  }

  func testWaitingTrackCountsStopsBeforeTheRiderNotFromTheRouteStart() {
    func waiting(_ value: Int, of total: Int, eta: Int?) -> BusArrivalAttributes.ContentState {
      BusArrivalAttributes.ContentState(
        displayStopId: 1,
        displayStopName: "西門町",
        alertStopName: nil,
        previousStopName: nil,
        nextStopName: nil,
        lineStopNames: [],
        lineCurrentStopIndex: nil,
        lineHighlightedStopIndex: nil,
        modeLabel: "等待上車",
        statusText: nil,
        etaSeconds: eta,
        etaMessage: nil,
        vehicleId: "851-U5",
        vehiclePinned: true,
        progressValue: value,
        progressTotal: total,
        updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
      )
    }
    let fiveAway = waiting(25, of: 30, eta: 480)
    XCTAssertEqual(fiveAway.track, .init(segments: 8, position: 3, isCut: false, hasTarget: true))
    XCTAssertEqual(fiveAway.phase, .waiting)
    let farAway = waiting(5, of: 30, eta: 2400)
    XCTAssertEqual(farAway.track, .init(segments: 8, position: 0, isCut: true, hasTarget: true))
    XCTAssertEqual(waiting(29, of: 30, eta: 200).phase, .incoming)
    XCTAssertEqual(waiting(20, of: 30, eta: 100).phase, .incoming)
    XCTAssertEqual(waiting(30, of: 30, eta: 0).track.fraction, 1)
  }

  func testBoardedWithoutDestinationDoesNotShowStopsToTerminus() {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 47,
      displayStopName: "臺中市議會",
      alertStopName: nil,
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: [],
      lineCurrentStopIndex: nil,
      lineHighlightedStopIndex: nil,
      modeLabel: "已上車",
      statusText: nil,
      etaSeconds: nil,
      etaMessage: nil,
      vehicleId: "EAL-5959",
      progressValue: 5,
      progressTotal: 13,
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    XCTAssertNil(state.progressRemainingStops)
    XCTAssertEqual(state.track.fraction, 4.0 / 12.0, accuracy: 0.001)
    XCTAssertFalse(state.track.showsDots)
    XCTAssertFalse(state.progressIsArriving)
    XCTAssertEqual(state.compactEtaLabel, "已上車")
  }

  func testLiveActivityBridgeSerializesOverlappingOperations() async {
    let bridge = LiveActivityBridge.shared
    let lock = NSLock()
    var events: [String] = []

    let first = bridge.enqueueOperation {
      lock.lock()
      events.append("start1")
      lock.unlock()
      try? await Task.sleep(nanoseconds: 50_000_000)
      lock.lock()
      events.append("end1")
      lock.unlock()
    }

    let second = bridge.enqueueOperation {
      lock.lock()
      events.append("start2")
      lock.unlock()
      lock.lock()
      events.append("end2")
      lock.unlock()
    }

    await first.value
    await second.value

    XCTAssertEqual(events, ["start1", "end1", "start2", "end2"])
  }

  func testContentStateBoardingPromptDefaultsFalseAndRoundTripsTrue() throws {
    let state = BusArrivalAttributes.ContentState(
      displayStopId: 73,
      displayStopName: "文心南大慶街口",
      alertStopName: nil,
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: ["文心南大慶街口"],
      lineCurrentStopIndex: 0,
      lineHighlightedStopIndex: 0,
      modeLabel: "等待上車",
      statusText: "公車即將進站",
      etaSeconds: 0,
      etaMessage: "進站中",
      vehicleId: "761-U5",
      progressValue: 1,
      progressTotal: 1,
      boardingPromptActive: true,
      boardingPromptId: "window-A",
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    let encoded = try JSONEncoder().encode(state)
    let decoded = try JSONDecoder().decode(
      BusArrivalAttributes.ContentState.self,
      from: encoded
    )
    XCTAssertTrue(decoded.boardingPromptActive)
    XCTAssertEqual(decoded.boardingPromptId, "window-A")

    // Decoding legacy payloads without boardingPromptActive defaults to false.
    var dict = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    dict.removeValue(forKey: "boardingPromptActive")
    dict.removeValue(forKey: "boardingPromptId")
    let legacyData = try JSONSerialization.data(withJSONObject: dict)
    let legacyDecoded = try JSONDecoder().decode(
      BusArrivalAttributes.ContentState.self,
      from: legacyData
    )
    XCTAssertFalse(legacyDecoded.boardingPromptActive)
    XCTAssertNil(legacyDecoded.boardingPromptId)
  }

  @available(iOS 17.0, *)
  func testBoardingIntentPostsNotificationWithBoardedFlag() async throws {
    var received: [Bool] = []
    let token = NotificationCenter.default.addObserver(
      forName: .yabusLiveActivityBoardingAction,
      object: nil,
      queue: .main
    ) { notification in
      if let boarded = notification.userInfo?["boarded"] as? Bool,
         notification.userInfo?["promptId"] as? String == "window-A" {
        received.append(boarded)
      }
    }
    defer { NotificationCenter.default.removeObserver(token) }

    _ = try await BusArrivalBoardingIntent(boarded: true, promptId: "window-A").perform()
    _ = try await BusArrivalBoardingIntent(boarded: false, promptId: "window-A").perform()

    XCTAssertEqual(received, [true, false])
  }
}
