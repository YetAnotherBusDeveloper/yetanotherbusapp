import Foundation
import WatchConnectivity

/// Receives favorite groups from the iPhone app. This is the only part of the
/// watch app that needs an iPhone; what arrives is stored and used offline.
final class PhoneSyncReceiver: NSObject, WCSessionDelegate {
  private let onReceive: ([WatchFavoriteGroup]) -> Void

  init(onReceive: @escaping ([WatchFavoriteGroup]) -> Void) {
    self.onReceive = onReceive
    super.init()
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func session(
    _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
    error: Error?
  ) {
    // Anything the phone sent while this app was not running.
    if state == .activated { handle(session.receivedApplicationContext) }
  }

  func session(
    _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    handle(applicationContext)
  }

  private func handle(_ context: [String: Any]) {
    guard
      let json = context["favoriteGroups"] as? String,
      let groups = WatchFavoriteStore.decodePhoneGroups(
        json: json, order: context["groupOrder"] as? [String] ?? []
      )
    else { return }
    onReceive(groups)
  }
}
