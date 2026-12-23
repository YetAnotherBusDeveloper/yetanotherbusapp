import Foundation

/// Pace of the automatic refresh: every 5 seconds while it works, slower while
/// it does not, and never sooner than the server asks for.
struct RefreshPace {
  static let interval: TimeInterval = 5
  static let slowest: TimeInterval = 60

  private(set) var failures = 0

  mutating func delay(after error: Error?, took elapsed: TimeInterval) -> TimeInterval {
    guard let error else {
      failures = 0
      return max(1, Self.interval - elapsed)
    }
    failures = min(failures + 1, 5)
    let backoff = min(Self.slowest, Self.interval * pow(2, Double(failures - 1)))
    if case WatchAPIError.rateLimited(let retryAfter?) = error {
      return max(backoff, retryAfter)
    }
    return backoff
  }
}
