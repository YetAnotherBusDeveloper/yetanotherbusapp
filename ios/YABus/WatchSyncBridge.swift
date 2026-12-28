import Foundation
import WatchConnectivity

/// Sends favorite groups to the Apple Watch app. The watch loads arrivals by
/// itself, so favorites are all it needs from the phone.
final class WatchSyncBridge: NSObject, WCSessionDelegate {
  static let shared = WatchSyncBridge()

  private var pending: (json: String, order: [String])?

  private override init() { super.init() }

  func activate() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func sync(favoriteGroupsJSON json: String, order: [String]) {
    guard WCSession.isSupported() else { return }
    DispatchQueue.main.async {
      self.pending = (json, order)
      self.sendPending()
    }
  }

  /// The system keeps only the newest context and delivers it when the watch
  /// is next reachable. `pending` stays set so a watch app installed later
  /// still gets the current favorites.
  private func sendPending() {
    let session = WCSession.default
    guard
      let pending, session.activationState == .activated, session.isPaired,
      session.isWatchAppInstalled
    else { return }
    do {
      try session.updateApplicationContext([
        "favoriteGroups": pending.json,
        "groupOrder": pending.order,
        "syncedAt": Date().timeIntervalSince1970,
      ])
    } catch {
      NSLog("WatchSyncBridge could not send favorites: %@", error.localizedDescription)
    }
  }

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async { self.sendPending() }
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    DispatchQueue.main.async { self.sendPending() }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    // The user switched to another watch.
    session.activate()
  }
}
