import ActivityKit
import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

extension Notification.Name {
  static let yabusLiveActivityBoardingAction = Notification.Name(
    "tw.avianjay.yabus.liveActivityBoardingAction"
  )
}

struct BusArrivalAttributes: ActivityAttributes {
  let routeName: String
  let pathName: String
  let routeKey: Int
  let provider: String
  let pathId: Int

  struct ContentState: Codable, Hashable {
    let displayStopId: Int
    let displayStopName: String
    let alertStopName: String?
    let previousStopName: String?
    let nextStopName: String?
    let lineStopNames: [String]
    let lineCurrentStopIndex: Int?
    let lineHighlightedStopIndex: Int?
    let modeLabel: String?
    let statusText: String?
    let etaSeconds: Int?
    let etaMessage: String?
    let vehicleId: String?
    let vehiclePinned: Bool
    let progressValue: Int?
    let progressTotal: Int?
    let boardingPromptActive: Bool
    let boardingPromptId: String?
    let updatedAt: Date

    init(
      displayStopId: Int,
      displayStopName: String,
      alertStopName: String?,
      previousStopName: String?,
      nextStopName: String?,
      lineStopNames: [String],
      lineCurrentStopIndex: Int?,
      lineHighlightedStopIndex: Int?,
      modeLabel: String?,
      statusText: String?,
      etaSeconds: Int?,
      etaMessage: String?,
      vehicleId: String?,
      vehiclePinned: Bool = false,
      progressValue: Int?,
      progressTotal: Int?,
      boardingPromptActive: Bool = false,
      boardingPromptId: String? = nil,
      updatedAt: Date
    ) {
      self.displayStopId = displayStopId
      self.displayStopName = displayStopName
      self.alertStopName = alertStopName
      self.previousStopName = previousStopName
      self.nextStopName = nextStopName
      self.lineStopNames = lineStopNames
      self.lineCurrentStopIndex = lineCurrentStopIndex
      self.lineHighlightedStopIndex = lineHighlightedStopIndex
      self.modeLabel = modeLabel
      self.statusText = statusText
      self.etaSeconds = etaSeconds
      self.etaMessage = etaMessage
      self.vehicleId = vehicleId
      self.vehiclePinned = vehiclePinned
      self.progressValue = progressValue
      self.progressTotal = progressTotal
      self.boardingPromptActive = boardingPromptActive
      self.boardingPromptId = boardingPromptId
      self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      displayStopId = try container.decode(Int.self, forKey: .displayStopId)
      displayStopName = try container.decode(String.self, forKey: .displayStopName)
      alertStopName = try container.decodeIfPresent(String.self, forKey: .alertStopName)
      previousStopName = try container.decodeIfPresent(String.self, forKey: .previousStopName)
      nextStopName = try container.decodeIfPresent(String.self, forKey: .nextStopName)
      lineStopNames = try container.decode([String].self, forKey: .lineStopNames)
      lineCurrentStopIndex = try container.decodeIfPresent(Int.self, forKey: .lineCurrentStopIndex)
      lineHighlightedStopIndex = try container.decodeIfPresent(Int.self, forKey: .lineHighlightedStopIndex)
      modeLabel = try container.decodeIfPresent(String.self, forKey: .modeLabel)
      statusText = try container.decodeIfPresent(String.self, forKey: .statusText)
      etaSeconds = try container.decodeIfPresent(Int.self, forKey: .etaSeconds)
      etaMessage = try container.decodeIfPresent(String.self, forKey: .etaMessage)
      vehicleId = try container.decodeIfPresent(String.self, forKey: .vehicleId)
      vehiclePinned = try container.decodeIfPresent(Bool.self, forKey: .vehiclePinned) ?? false
      progressValue = try container.decodeIfPresent(Int.self, forKey: .progressValue)
      progressTotal = try container.decodeIfPresent(Int.self, forKey: .progressTotal)
      boardingPromptActive =
        try container.decodeIfPresent(Bool.self, forKey: .boardingPromptActive) ?? false
      boardingPromptId = try container.decodeIfPresent(String.self, forKey: .boardingPromptId)
      updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
  }
}

#if canImport(AppIntents)
@available(iOS 17.0, *)
struct BusArrivalBoardingIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "上車確認"
  static var description = IntentDescription("回報是否已搭上公車")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "已上車")
  var boarded: Bool

  @Parameter(title: "上車確認識別碼")
  var promptId: String

  init() {
    self.boarded = true
    self.promptId = ""
  }

  init(boarded: Bool, promptId: String) {
    self.boarded = boarded
    self.promptId = promptId
  }

  func perform() async throws -> some IntentResult {
    // Only Dart knows whether this is still the current boarding window.
    // A stale intent must not cancel a newer notification.
    await MainActor.run {
      NotificationCenter.default.post(
        name: .yabusLiveActivityBoardingAction,
        object: nil,
        userInfo: ["boarded": boarded, "promptId": promptId]
      )
    }
    return .result()
  }
}
#endif

extension BusArrivalAttributes.ContentState {
  var progressRemainingStops: Int? {
    // Without a destination the bar tracks the whole route, not the rider’s
    // journey. Neither compact nor expanded views should count down to its end.
    guard !isBoardedPhase || alertStopName != nil else { return nil }
    // A nil or zero value means the live bus position was unavailable. The line
    // indices can both point at the boarding or first stop as placeholders.
    guard let value = progressValue, value > 0 else {
      return nil
    }
    if let total = progressTotal, total > 0 {
      return max(total - min(value, total), 0)
    }
    if let current = lineCurrentStopIndex, let target = lineHighlightedStopIndex,
      lineStopNames.indices.contains(current), lineStopNames.indices.contains(target)
    {
      return max(target - current, 0)
    }
    return nil
  }

  var progressIsArriving: Bool {
    guard !isBoardedPhase || alertStopName != nil else { return false }
    if let message = etaMessage,
      message.contains("進站") || message.contains("即將") || message.contains("到站")
    {
      return true
    }
    if let etaSeconds, etaSeconds <= 60 {
      return true
    }
    return progressRemainingStops == 0
  }

  var hasEtaMessage: Bool {
    guard let etaMessage else {
      return false
    }
    return !etaMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var etaTimerInterval: ClosedRange<Date>? {
    guard !hasEtaMessage, let etaSeconds, etaSeconds > 0 else {
      return nil
    }

    return updatedAt...updatedAt.addingTimeInterval(TimeInterval(etaSeconds))
  }

  var etaShowsHours: Bool {
    guard let etaSeconds else {
      return false
    }
    return etaSeconds >= 3600
  }

  var isBoardedPhase: Bool {
    guard let label = modeLabel else { return false }
    return label.contains("已上車")
      || label.localizedCaseInsensitiveContains("boarded")
      || label.localizedCaseInsensitiveContains("on board")
  }

  var isWaitingPhase: Bool {
    !isBoardedPhase
  }

  var currentBusStopLabel: String? {
    guard let progressValue, progressValue > 0 else { return nil }
    if let idx = lineCurrentStopIndex,
      idx >= 0,
      idx < lineStopNames.count
    {
      let trimmed = lineStopNames[idx].trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        return trimmed
      }
    }
    if let prev = previousStopName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !prev.isEmpty
    {
      return prev
    }
    return nil
  }

  /// Static fallback for the compact island. Live numeric ETAs use the
  /// bounded system timer instead of leaving a snapshot on screen.
  var compactEtaLabel: String {
    if let message = etaMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
      !message.isEmpty
    {
      if message.contains("進站") || message.contains("到站") {
        return "進站"
      }
      if message.contains("即將") {
        return "即將"
      }
      return message.count > 4 ? String(message.prefix(4)) : message
    }
    if let etaSeconds {
      if etaSeconds <= 0 {
        return "進站"
      }
      if etaSeconds < 60 {
        return "\(etaSeconds)秒"
      }
      let minutes = Int(ceil(Double(etaSeconds) / 60.0))
      if minutes >= 60 {
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "\(hours)時" : "\(hours)h\(remainder)m"
      }
      return "\(minutes)分"
    }
    if let remaining = progressRemainingStops {
      return remaining <= 0 ? "即將" : "\(remaining)站"
    }
    if let mode = modeLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
      !mode.isEmpty
    {
      return mode.count > 4 ? String(mode.prefix(4)) : mode
    }
    return "--"
  }

  /// What the card's colour says at a glance.
  enum Phase: Equatable {
    case waiting
    case incoming
    case boarded
  }

  var phase: Phase {
    if isBoardedPhase { return .boarded }
    if progressIsArriving { return .incoming }
    if let remaining = progressRemainingStops, remaining <= 1 { return .incoming }
    if !hasEtaMessage, let etaSeconds, etaSeconds <= 120 { return .incoming }
    return .waiting
  }

  /// The line the bus is drawn on. One segment is one stop, always.
  struct Track: Equatable {
    /// Stops between the two ends; the right end is the rider's stop.
    let segments: Int
    /// Stops from the left end to the bus, or nil if nobody knows where it is.
    let position: Double?
    /// The bus is further away than the line is long.
    let isCut: Bool
    let hasTarget: Bool

    static let waitingSegments = 8
    /// More dots than this run into each other.
    static let maxDots = 24

    var showsDots: Bool { hasTarget && segments <= Track.maxDots }
    var fraction: Double {
      guard let position else { return 0 }
      return min(max(position / Double(segments), 0), 1)
    }
  }

  var track: Track {
    let total = max(progressTotal ?? 0, 0)
    let value = progressValue ?? 0

    if isBoardedPhase {
      // The ride: from the stop the rider got on to the one they get off at.
      let segments = max(total - 1, 1)
      let hasTarget = alertStopName != nil
      guard value > 0, total > 0 else {
        return Track(segments: segments, position: nil, isCut: false, hasTarget: hasTarget)
      }
      let position = total == 1 ? 1 : Double(min(value, total) - 1)
      return Track(segments: segments, position: position, isCut: false, hasTarget: hasTarget)
    }

    // The last few stops before the rider's. Measuring from the first stop of
    // the route would put a bus five stops away at the end of a long line.
    let segments = min(max(total - 1, 1), Track.waitingSegments)
    guard let remaining = progressRemainingStops else {
      return Track(
        segments: segments,
        position: progressIsArriving ? Double(segments) - 0.5 : nil,
        isCut: false,
        hasTarget: true
      )
    }
    return Track(
      segments: segments,
      position: Double(max(segments - remaining, 0)),
      isCut: remaining > segments,
      hasTarget: true
    )
  }
}
