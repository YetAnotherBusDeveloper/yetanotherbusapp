import SwiftUI

/// Colors shared with the phone app's ETA badges (`buildEtaPresentation`).
enum WatchTheme {
  static let accent = Color(red: 0.50, green: 0.86, blue: 0.91)
  static let brand = Color(red: 0.04, green: 0.45, blue: 0.52)
  static let card = Color(red: 0.11, green: 0.13, blue: 0.14)

  static func badge(_ level: WatchETA.Level) -> Color {
    switch level {
    case .arriving: return Color(red: 0.55, green: 0.10, blue: 0.10)
    case .now: return Color(red: 0.90, green: 0.22, blue: 0.21)
    case .soon: return Color(red: 0.80, green: 0.38, blue: 0.00)
    case .normal: return Color(red: 0.14, green: 0.23, blue: 0.25)
    case .message, .none: return Color(red: 0.16, green: 0.18, blue: 0.19)
    }
  }
}
