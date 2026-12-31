import ActivityKit
import Flutter
import Foundation

final class LiveActivityBridge {
  static let shared = LiveActivityBridge()

  private let channelName = "tw.avianjay.taiwanbus.flutter/live_activity"
  private var channel: FlutterMethodChannel?
  private var currentActivityId: String?
  private let operationLock = NSLock()
  private var pendingOperation: Task<Void, Never>?
  private var pendingBoardingAction: [String: Any]?
  private var isBoardingActionListenerReady = false
  private var boardingObserver: NSObjectProtocol?

  private init() {
    boardingObserver = NotificationCenter.default.addObserver(
      forName: .yabusLiveActivityBoardingAction,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard let boarded = notification.userInfo?["boarded"] as? Bool,
            let promptId = notification.userInfo?["promptId"] as? String,
            !promptId.isEmpty else {
        return
      }
      self?.handleBoardingAction(boarded: boarded, promptId: promptId)
    }
  }

  private func handleBoardingAction(boarded: Bool, promptId: String) {
    let action: [String: Any] = ["boarded": boarded, "promptId": promptId]
    if isBoardingActionListenerReady, let channel {
      channel.invokeMethod("onBoardingAction", arguments: action)
    } else {
      pendingBoardingAction = action
    }
  }

  @discardableResult
  func enqueueOperation(
    _ operation: @escaping () async -> Void
  ) -> Task<Void, Never> {
    operationLock.lock()
    let previous = pendingOperation
    let next = Task {
      await previous?.value
      await operation()
    }
    pendingOperation = next
    operationLock.unlock()
    return next
  }

  func endAllActivitiesFromHost() {
    guard #available(iOS 16.2, *) else {
      currentActivityId = nil
      return
    }
    enqueueOperation { [weak self] in
      await self?.endActivitiesAsync()
    }
  }

  func configure(messenger: FlutterBinaryMessenger) {
    if channel != nil {
      return
    }

    let methodChannel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call: call, result: result)
    }
    channel = methodChannel
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startLiveActivity":
      handleStart(call: call, result: result)
    case "updateLiveActivity":
      handleUpdate(call: call, result: result)
    case "endLiveActivity":
      handleEnd(call: call, result: result)
    case "isLiveActivityActive":
      handleIsActive(result: result)
    case "setBoardingActionListenerReady":
      isBoardingActionListenerReady = true
      result(nil)
    case "takePendingBoardingAction":
      let pending = pendingBoardingAction
      pendingBoardingAction = nil
      result(pending)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Start

  private func handleStart(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(FlutterError(code: "unsupported", message: "Live Activities require iOS 16.2+", details: nil))
      return
    }

    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      result(FlutterError(code: "disabled", message: "Live Activities are disabled.", details: nil))
      return
    }

    guard let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "invalid_args", message: "Missing arguments.", details: nil))
      return
    }

    let routeName = args["routeName"] as? String ?? ""
    let pathName = args["pathName"] as? String ?? ""
    let routeKey = args["routeKey"] as? Int ?? 0
    let provider = args["provider"] as? String ?? ""
    let pathId = args["pathId"] as? Int ?? 0
    let displayStopId = args["displayStopId"] as? Int ?? 0
    let displayStopName = args["displayStopName"] as? String ?? ""
    let alertStopName = args["alertStopName"] as? String
    let previousStopName = args["previousStopName"] as? String
    let nextStopName = args["nextStopName"] as? String
    let lineStopNames = args["lineStopNames"] as? [String] ?? []
    let lineCurrentStopIndex = args["lineCurrentStopIndex"] as? Int
    let lineHighlightedStopIndex = args["lineHighlightedStopIndex"] as? Int
    let modeLabel = args["modeLabel"] as? String
    let statusText = args["statusText"] as? String

    let etaSeconds = args["etaSeconds"] as? Int
    let etaMessage = args["etaMessage"] as? String
    let vehicleId = args["vehicleId"] as? String
    let progressValue = args["progressValue"] as? Int
    let progressTotal = args["progressTotal"] as? Int
    let boardingPromptActive = args["boardingPromptActive"] as? Bool ?? false

    let attributes = BusArrivalAttributes(
      routeName: routeName,
      pathName: pathName,
      routeKey: routeKey,
      provider: provider,
      pathId: pathId
    )

    let state = BusArrivalAttributes.ContentState(
      displayStopId: displayStopId,
      displayStopName: displayStopName,
      alertStopName: alertStopName,
      previousStopName: previousStopName,
      nextStopName: nextStopName,
      lineStopNames: lineStopNames,
      lineCurrentStopIndex: lineCurrentStopIndex,
      lineHighlightedStopIndex: lineHighlightedStopIndex,
      modeLabel: modeLabel,
      statusText: statusText,
      etaSeconds: etaSeconds,
      etaMessage: etaMessage,
      vehicleId: vehicleId,
      vehiclePinned: args["vehiclePinned"] as? Bool ?? false,
      progressValue: progressValue,
      progressTotal: progressTotal,
      boardingPromptActive: boardingPromptActive,
      boardingPromptId: args["boardingPromptId"] as? String,
      updatedAt: Date()
    )

    enqueueOperation { [weak self] in
      guard let self else {
        await MainActor.run {
          result(FlutterError(code: "deallocated", message: "LiveActivityBridge deallocated.", details: nil))
        }
        return
      }
      await self.endActivitiesAsync()

      guard ActivityAuthorizationInfo().areActivitiesEnabled else {
        await MainActor.run {
          result(FlutterError(code: "disabled", message: "Live Activities are disabled.", details: nil))
        }
        return
      }

      do {
        let content = ActivityContent(
          state: state,
          staleDate: self.resolveStaleDate(for: state)
        )
        let activity = try Activity<BusArrivalAttributes>.request(
          attributes: attributes,
          content: content,
          pushType: nil
        )
        self.currentActivityId = activity.id
        await MainActor.run { result(activity.id) }
      } catch {
        await MainActor.run {
          result(FlutterError(code: "start_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  // MARK: - Update

  private func handleUpdate(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(false)
      return
    }

    guard let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "invalid_args", message: "Missing arguments.", details: nil))
      return
    }

    let displayStopId = args["displayStopId"] as? Int ?? 0
    let displayStopName = args["displayStopName"] as? String ?? ""
    let alertStopName = args["alertStopName"] as? String
    let previousStopName = args["previousStopName"] as? String
    let nextStopName = args["nextStopName"] as? String
    let lineStopNames = args["lineStopNames"] as? [String] ?? []
    let lineCurrentStopIndex = args["lineCurrentStopIndex"] as? Int
    let lineHighlightedStopIndex = args["lineHighlightedStopIndex"] as? Int
    let modeLabel = args["modeLabel"] as? String
    let statusText = args["statusText"] as? String
    let ownerActivityId = args["ownerActivityId"] as? String
    let alertKind = args["alertKind"] as? String
    let etaSeconds = args["etaSeconds"] as? Int
    let etaMessage = args["etaMessage"] as? String
    let vehicleId = args["vehicleId"] as? String
    let progressValue = args["progressValue"] as? Int
    let progressTotal = args["progressTotal"] as? Int
    let boardingPromptActive = args["boardingPromptActive"] as? Bool ?? false

    let state = BusArrivalAttributes.ContentState(
      displayStopId: displayStopId,
      displayStopName: displayStopName,
      alertStopName: alertStopName,
      previousStopName: previousStopName,
      nextStopName: nextStopName,
      lineStopNames: lineStopNames,
      lineCurrentStopIndex: lineCurrentStopIndex,
      lineHighlightedStopIndex: lineHighlightedStopIndex,
      modeLabel: modeLabel,
      statusText: statusText,
      etaSeconds: etaSeconds,
      etaMessage: etaMessage,
      vehicleId: vehicleId,
      vehiclePinned: args["vehiclePinned"] as? Bool ?? false,
      progressValue: progressValue,
      progressTotal: progressTotal,
      boardingPromptActive: boardingPromptActive,
      boardingPromptId: args["boardingPromptId"] as? String,
      updatedAt: Date()
    )

    enqueueOperation { [weak self] in
      // Check inside the queue: a preceding start can still be ending the
      // old activity when the next update reaches the method channel.
      guard let self, let activityId = self.currentActivityId, activityId == ownerActivityId else {
        await MainActor.run { result(false) }
        return
      }

      let activities = Activity<BusArrivalAttributes>.activities
      guard
        let activity = activities.first(where: { $0.id == activityId }),
        activity.activityState != .ended && activity.activityState != .dismissed
      else {
        // The activity was dismissed or replaced; let Dart know so it can
        // restart instead of assuming the update succeeded.
        self.currentActivityId = nil
        await MainActor.run { result(false) }
        return
      }

      let content = ActivityContent(
        state: state,
        staleDate: self.resolveStaleDate(for: state)
      )
      if let alertConfiguration = self.makeAlertConfiguration(
        kind: alertKind,
        state: state
      ) {
        await activity.update(content, alertConfiguration: alertConfiguration)
      } else {
        await activity.update(content)
      }
      await MainActor.run { result(true) }
    }
  }

  // MARK: - End

  private func handleEnd(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(nil)
      return
    }

    let ownerActivityId = (call.arguments as? [String: Any])?["ownerActivityId"] as? String
    // Only the argument-free settings command is a global stop.
    guard call.arguments == nil || ownerActivityId != nil else {
      result(nil)
      return
    }
    enqueueOperation { [weak self] in
      await self?.endActivitiesAsync(ownerActivityId: ownerActivityId)
      await MainActor.run { result(nil) }
    }
  }

  // MARK: - Is Active

  private func handleIsActive(result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(false)
      return
    }

    let hasActive = !Activity<BusArrivalAttributes>.activities.filter {
      $0.activityState == .active
    }.isEmpty
    result(hasActive)
  }

  // MARK: - Helpers

  @available(iOS 16.2, *)
  private func endActivitiesAsync(ownerActivityId: String? = nil) async {
    if let ownerActivityId, ownerActivityId != currentActivityId { return }
    let activities = Activity<BusArrivalAttributes>.activities
    let finalState = BusArrivalAttributes.ContentState(
      displayStopId: 0,
      displayStopName: "",
      alertStopName: nil,
      previousStopName: nil,
      nextStopName: nil,
      lineStopNames: [],
      lineCurrentStopIndex: nil,
      lineHighlightedStopIndex: nil,
      modeLabel: nil,
      statusText: nil,
      etaSeconds: nil,
      etaMessage: nil,
      vehicleId: nil,
      progressValue: nil,
      progressTotal: nil,
      updatedAt: Date()
    )
    for activity in activities where ownerActivityId == nil || activity.id == ownerActivityId {
      let content = ActivityContent(state: finalState, staleDate: nil)
      await activity.end(content, dismissalPolicy: .immediate)
    }
    currentActivityId = nil
  }

  private func resolveStaleDate(
    for state: BusArrivalAttributes.ContentState
  ) -> Date {
    let minimumRefreshWindow: TimeInterval = 1800
    guard let etaSeconds = state.etaSeconds, etaSeconds > 0 else {
      return Date().addingTimeInterval(minimumRefreshWindow)
    }

    return Date().addingTimeInterval(
      max(Double(etaSeconds) + 120, minimumRefreshWindow)
    )
  }

  @available(iOS 16.2, *)
  private func makeAlertConfiguration(
    kind: String?,
    state: BusArrivalAttributes.ContentState
  ) -> AlertConfiguration? {
    let stopName = state.alertStopName ?? state.displayStopName
    switch kind {
    case "boarding_imminent":
      return AlertConfiguration(
        title: "快到站了",
        body: "\(stopName) 即將到站",
        sound: .default
      )
    case "boarded_no_destination":
      return AlertConfiguration(
        title: "已偵測上車",
        body: "要設定下車站嗎？",
        sound: .default
      )
    case "destination_imminent":
      return AlertConfiguration(
        title: "準備下車",
        body: "再幾站就到 \(stopName)",
        sound: .default
      )
    case "destination_arriving":
      return AlertConfiguration(
        title: "快到站了",
        body: "\(stopName) 快到了",
        sound: .default
      )
    default:
      return nil
    }
  }
}
