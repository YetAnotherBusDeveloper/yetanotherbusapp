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
    // A zero value means the live bus position was unavailable. The line
    // indices can both point at the boarding stop as placeholders.
    if progressValue == 0 {
      return nil
    }
    if let total = progressTotal, total > 0, let value = progressValue, value > 0 {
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
}
