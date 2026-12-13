import ActivityKit
import Foundation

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
    let progressValue: Int?
    let progressTotal: Int?
    let updatedAt: Date
  }
}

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

  /// Compact deterministic text for Dynamic Island `compactTrailing`.
  /// Avoids `Text(timerInterval:)` in compact slots, where SwiftUI's unbounded
  /// timer width causes the compact trailing pill to stretch and clip blank.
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

  var progressFraction: Double {
    if progressIsArriving {
      return 0.92
    }
    if let total = progressTotal, total > 0, let value = progressValue, value > 0 {
      let clamped = min(max(value, 1), total)
      let denominator = max(total - 1, 1)
      let ratio = Double(clamped - 1) / Double(denominator)
      return min(max(ratio, 0.08), 0.92)
    }
    if !lineStopNames.isEmpty, let current = lineCurrentStopIndex,
      let progressValue, progressValue > 0
    {
      let denom = max(lineStopNames.count - 1, 1)
      let clamped = min(max(current, 0), denom)
      return min(max(Double(clamped) / Double(denom), 0.08), 0.92)
    }
    return 0.12
  }
}
