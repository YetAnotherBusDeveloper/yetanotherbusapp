import Flutter
import GoogleMaps
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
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
    AnnouncementPushBridge.shared.registered(deviceToken)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if AnnouncementPushBridge.announcementID(notification) != nil {
      completionHandler([.banner, .list, .sound])
      return
    }
    super.userNotificationCenter(
      center, willPresent: notification, withCompletionHandler: completionHandler
    )
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if AnnouncementPushBridge.announcementID(response.notification) != nil {
      DispatchQueue.main.async {
        AnnouncementPushBridge.shared.open(response)
        completionHandler()
      }
      return
    }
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

// Direct APNs messages don't carry Firebase message IDs. Keep their token and
// notification callbacks separate from FCM and local trip notifications.
final class AnnouncementPushBridge {
  static let shared = AnnouncementPushBridge()
  private var channel: FlutterMethodChannel?
  private var ready = false
  private var authorized = false
  private var earlyToken: Data?
  private var pendingID: String?
  private var lastRequestID: String?

  func configure(messenger: FlutterBinaryMessenger) {
    guard channel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "tw.avianjay.taiwanbus.flutter/announcement_push",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "start" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.pendingID)
      self.pendingID = nil
      self.refreshRegistration()
    }
    self.channel = channel
  }

  func refreshRegistration() {
    guard ready else { return }
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      DispatchQueue.main.async {
        let allowed: [UNAuthorizationStatus] = [.authorized, .provisional, .ephemeral]
        self.authorized = allowed.contains(settings.authorizationStatus)
        guard self.authorized else {
          self.earlyToken = nil
          return
        }
        if let token = self.earlyToken {
          self.earlyToken = nil
          self.registered(token)
        } else {
          UIApplication.shared.registerForRemoteNotifications()
        }
      }
    }
  }

  func registered(_ token: Data) {
    guard !token.isEmpty else { return }
    // A plugin can initiate registration before the Flutter listener is ready.
    guard ready, authorized else {
      earlyToken = token
      return
    }
    channel?.invokeMethod("onToken", arguments: token.map { String(format: "%02x", $0) }.joined())
  }

  static func announcementID(_ notification: UNNotification) -> String? {
    guard notification.request.trigger is UNPushNotificationTrigger,
      let id = notification.request.content.userInfo["announcement_id"] as? String,
      !id.isEmpty
    else { return nil }
    return id
  }

  func open(_ response: UNNotificationResponse) {
    // A cold start may arrive from both the scene and the notification delegate.
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
      let id = Self.announcementID(response.notification),
      lastRequestID != response.notification.request.identifier
    else { return }
    lastRequestID = response.notification.request.identifier
    if ready {
      channel?.invokeMethod("onOpen", arguments: id)
    } else {
      pendingID = id
    }
  }
}
