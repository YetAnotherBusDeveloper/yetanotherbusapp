import Flutter
import firebase_messaging
import GoogleMaps
import GoogleMobileAds
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Location access is for transit features. GMA 13.12+ otherwise reuses it.
    MobileAds.shared.requestConfiguration.coarseLocationCollectionEnabled = false
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      // The local action isolate only needs this plugin to read the callback
      // handle; it forwards the user's answer over an IsolateNameServer port.
      // Re-registering FlutterFire's shared instance here steals the main
      // engine's messaging channel after the first boarding action.
      if let registrar = registry.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
        FlutterLocalNotificationsPlugin.register(with: registrar)
      }
    }
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
    // UIScene registers Flutter plugins later. Set this before launch returns.
    // FlutterFire retains FlutterAppLifeCycleProvider as the shared delegate.
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    GMSServices.provideAPIKey("AIzaSyBYliaV-a04zp5u7rhLr9UVaa0wDbfjwf8")
    WatchSyncBridge.shared.activate()
    if let registrar = registrar(forPlugin: "YABusHostBridges") {
      configureBridges(messenger: registrar.messenger())
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    configureBridges(messenger: engineBridge.applicationRegistrar.messenger())
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    // FlutterFire >=17.1 lets the Firebase SDK derive the token type from
    // the provisioning profile. Never infer the APNs environment from DEBUG.
    AnnouncementPushBridge.shared.apnsReady()
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if AnnouncementPushBridge.isLegacy(notification) {
      completionHandler([.banner, .list, .sound])
      return
    }
    // FlutterFire 17 leaves forwarded local notifications to their owner.
    // The local plugin's per-notification presentation options are preserved.
    super.userNotificationCenter(
      center, willPresent: notification, withCompletionHandler: completionHandler
    )
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if AnnouncementPushBridge.isLegacy(response.notification) {
      DispatchQueue.main.async {
        AnnouncementPushBridge.shared.open(response)
        completionHandler()
      }
      return
    }
    // Response handling must still reach flutter_local_notifications,
    // including its background action isolate, even when FCM is enabled.
    super.userNotificationCenter(
      center, didReceive: response, withCompletionHandler: completionHandler
    )
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if AppLaunchBridge.shared.handle(url: url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if AppLaunchBridge.shared.handle(userActivity: userActivity) {
      return true
    }
    return super.application(
      application,
      continue: userActivity,
      restorationHandler: restorationHandler
    )
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    LiveActivityBridge.shared.endAllActivitiesFromHost()
    super.applicationWillTerminate(application)
  }
  private func configureBridges(messenger: FlutterBinaryMessenger) {
    AnnouncementPushBridge.shared.configure(messenger: messenger)
    AppLaunchBridge.shared.configure(messenger: messenger)
    WidgetDataBridge.shared.configure(messenger: messenger)
    LiveActivityBridge.shared.configure(messenger: messenger)
  }
}

// FlutterFire owns FCM. This bridge only conveys APNs readiness (not the
// token), old TestFlight announcement taps and UIScene cold-launch responses.
final class AnnouncementPushBridge {
  static let shared = AnnouncementPushBridge()
  static var environment: String {
    let configured = Bundle.main.object(forInfoDictionaryKey: "YABusAPNsEnvironment") as? String
    return configured == "production" ? "production" : "sandbox"
  }
  private var channel: FlutterMethodChannel?
  private var ready = false
  private var pending: [String: String]?
  private var lastRequestID: String?

  func configure(messenger: FlutterBinaryMessenger) {
    guard channel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "tw.avianjay.taiwanbus.flutter/announcement_push",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "start":
        self.ready = true
        var initial = ["environment": Self.environment] as [String: Any]
        if let pending = self.pending { initial["open"] = pending }
        self.pending = nil
        result(initial)
      case "register":
        UIApplication.shared.registerForRemoteNotifications()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  func apnsReady() {
    if ready { channel?.invokeMethod("onApnsReady", arguments: nil) }
  }

  static func isLegacy(_ notification: UNNotification) -> Bool {
    let info = notification.request.content.userInfo
    return notification.request.trigger is UNPushNotificationTrigger
      && info["gcm.message_id"] == nil && info["announcement_id"] is String
  }

  static func openData(action: String, userInfo: [AnyHashable: Any]) -> [String: String]? {
    guard action == UNNotificationDefaultActionIdentifier || action == "yabus_trip_review" else {
      return nil
    }
    var data = [String: String]()
    for key in ["type", "request_id", "reminder_id", "fired_at", "link", "expires_at", "announcement_id"] {
      data[key] = userInfo[key] as? String
    }
    if data["announcement_id"] != nil { return data }
    guard userInfo["gcm.message_id"] is String,
      data["type"] == "trip_request" || data["type"] == "arrival_reminder"
    else { return nil }
    return data
  }

  func open(_ response: UNNotificationResponse) {
    let request = response.notification.request
    guard request.trigger is UNPushNotificationTrigger,
      let data = Self.openData(action: response.actionIdentifier, userInfo: request.content.userInfo),
      lastRequestID != request.identifier
    else { return }
    lastRequestID = request.identifier
    if ready {
      channel?.invokeMethod("onOpen", arguments: data)
    } else {
      pending = data
    }
  }
}
