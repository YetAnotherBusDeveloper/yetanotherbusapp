import CoreLocation
import SwiftUI

struct NearbyView: View {
  @EnvironmentObject private var model: WatchAppModel
  @StateObject private var locator = WatchLocator()
  @State private var stops: [WatchStopResult]?
  @State private var problem: String?
  @State private var attempt = 0

  var body: some View {
    Group {
      if let stops, !stops.isEmpty {
        List(stops) { stop in
          NavigationLink(value: WatchDestination.stop(stop)) { StopResultRow(stop: stop) }
        }
      } else if stops != nil {
        retry(icon: "mappin.slash", title: "附近沒有站牌", detail: "500 公尺內沒有找到")
      } else if let problem {
        retry(icon: "location.slash", title: "無法定位", detail: problem)
      } else {
        ProgressView("定位中")
      }
    }
    .navigationTitle { Text("附近").foregroundStyle(WatchTheme.accent) }
    .task(id: "\(model.tab == .nearby)-\(attempt)") {
      // Ask for location only once this page is opened.
      guard model.tab == .nearby else { return }
      await load()
    }
  }

  private func retry(icon: String, title: String, detail: String) -> some View {
    ScrollView {
      StatusView(icon: icon, title: title, detail: detail)
      Button("重試") {
        stops = nil
        problem = nil
        attempt += 1
      }
    }
  }

  private func load() async {
    do {
      let location = try await locator.current()
      let found = try await WatchBusAPI.nearbyStops(
        latitude: location.coordinate.latitude, longitude: location.coordinate.longitude
      )
      try Task.checkCancellation()
      stops = found
      problem = nil
    } catch is CancellationError {
      return
    } catch WatchLocator.Failure.denied {
      problem = "請在手錶的設定允許 YABus 使用位置"
    } catch {
      if Task.isCancelled { return }
      problem = "請確認網路與定位後再試"
    }
  }
}

struct StopResultRow: View {
  var stop: WatchStopResult

  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 0) {
        Text(stop.name).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
        if let direction = stop.direction {
          Text("往 \(direction)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        Text(stop.routeNames.joined(separator: " · "))
          .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      Text(stop.distance.map { "\(Int($0))m" } ?? WatchCity.name(for: stop.provider))
        .font(.caption2.bold()).foregroundStyle(.secondary)
    }
  }
}

/// One-shot location using the watch's own GPS.
@MainActor
final class WatchLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
  enum Failure: Error { case denied, unavailable }

  private let manager = CLLocationManager()
  private var waiting: [CheckedContinuation<CLLocation, Error>] = []

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
  }

  func current() async throws -> CLLocation {
    try await withCheckedThrowingContinuation { continuation in
      waiting.append(continuation)
      request()
    }
  }

  private func request() {
    guard !waiting.isEmpty else { return }
    switch manager.authorizationStatus {
    case .notDetermined: manager.requestWhenInUseAuthorization()
    case .denied, .restricted: finish(.failure(Failure.denied))
    default: manager.requestLocation()
    }
  }

  private func finish(_ result: Result<CLLocation, Error>) {
    let pending = waiting
    waiting = []
    pending.forEach { $0.resume(with: result) }
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor in self.request() }
  }

  nonisolated func locationManager(
    _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
  ) {
    guard let location = locations.last else { return }
    Task { @MainActor in self.finish(.success(location)) }
  }

  nonisolated func locationManager(
    _ manager: CLLocationManager, didFailWithError error: Error
  ) {
    Task { @MainActor in self.finish(.failure(Failure.unavailable)) }
  }
}
