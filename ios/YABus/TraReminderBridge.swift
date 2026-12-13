import Foundation
import Flutter
import UserNotifications

/// Daily OD times are Taipei wall clocks. Dart resolves the service date and
/// sends an absolute second, so device time-zone changes must not shift a trip.
struct TraReminderPayload {
  let title: String
  let body: String
  let triggerDate: Date

  init?(_ arguments: Any?, now: Date) {
    guard let values = arguments as? [String: Any],
          let title = values["title"] as? String, !title.isEmpty,
          let body = values["body"] as? String, !body.isEmpty,
          let seconds = values["triggerEpochSeconds"] as? Int else { return nil }
    let fire = Date(timeIntervalSince1970: TimeInterval(seconds))
    guard fire > now, fire.timeIntervalSince(now) < 16 * 86_400 else { return nil }
    self.title = title
    self.body = body
    triggerDate = fire
  }

  var components: DateComponents {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Taipei") ?? TimeZone(secondsFromGMT: 28_800)!
    return calendar.dateComponents(
      [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
      from: triggerDate
    )
  }
}

final class TraReminderBridge {
  static let shared = TraReminderBridge()
  private let prefix = "yabus.tra.arrival."
  private var channel: FlutterMethodChannel?
  private var busy = false

  private init() {}

  func configure(messenger: FlutterBinaryMessenger) {
    guard channel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "tw.avianjay.taiwanbus.flutter/tra_reminder", binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      self.handle(call, result: result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Flutter delivers calls on the main thread. Hold this single slot across
    // OS awaits so a second screen cannot silently replace a pending ride.
    let changed = FlutterError(code: "changed", message: nil, details: nil)
    let unavailable = FlutterError(code: "unavailable", message: nil, details: nil)
    guard !busy else { return result(changed) }
    busy = true
    Task { @MainActor in
      defer { self.busy = false }
      let center = UNUserNotificationCenter.current()
      let pending = await center.pendingNotificationRequests()
      let existing = pending.first { $0.identifier.hasPrefix(self.prefix) }
      switch call.method {
      case "pending":
        result(existing.map { ["id": $0.identifier, "body": $0.content.body] })
      case "cancel":
        guard let id = (call.arguments as? [String: Any])?["id"] as? String,
              existing?.identifier == id else { return result(changed) }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let remaining = await center.pendingNotificationRequests()
        if remaining.contains(where: { $0.identifier == id }) { return result(unavailable) }
        result(nil)
      case "schedule":
        guard existing == nil else { return result(changed) }
        // Leave room for existing local notifications. Never evict a bus alert.
        guard pending.count < 64 else { return result(unavailable) }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
          return result(FlutterError(code: "denied", message: nil, details: nil))
        }
        guard let plan = TraReminderPayload(call.arguments, now: Date()) else {
          return result(changed)
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching: plan.components, repeats: false)
        guard trigger.nextTriggerDate() == plan.triggerDate else { return result(changed) }
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.sound = .default
        let id = self.prefix + UUID().uuidString
        do {
          try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
          result(nil)
        } catch {
          result(unavailable)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
