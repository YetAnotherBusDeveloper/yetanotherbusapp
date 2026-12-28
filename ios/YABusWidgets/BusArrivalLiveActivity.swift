import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

struct BusArrivalLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: BusArrivalAttributes.self) { context in
      LockScreenActivityView(context: context)
    } dynamicIsland: { context in
      let accent = busPhaseAccentColor(state: context.state)
      let badgeTint = busBadgeColor(state: context.state, accent: accent)
      let countdownTint = busCountdownColor(state: context.state, accent: accent)

      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          BusRouteBadgeView(
            label: expandedLeadingRouteName(context.attributes.routeName),
            accent: badgeTint,
            textColor: context.state.isWaitingPhase ? .black : .white
          )
          .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          VStack(alignment: .trailing, spacing: 2) {
            BusCountdownText(
              state: context.state,
              style: .expanded,
              font: .system(size: 20, weight: .heavy, design: .rounded)
            )
            .foregroundStyle(countdownTint)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
          }
          .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.bottom) {
          ExpandedBusBodyView(
            context: context,
            accent: accent,
            isDark: true,
            isDynamicIsland: true
          )
          .padding(.horizontal, 8)
          .padding(.top, 2)
          .padding(.bottom, 4)
        }
      } compactLeading: {
        HStack(spacing: 4) {
          let label = compactBusRouteName(context.attributes.routeName)
          if !label.isEmpty {
            Text(label)
              .font(.system(size: 11, weight: .heavy, design: .rounded))
              .foregroundStyle(context.state.isWaitingPhase ? Color.black : Color.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(accent)
              .clipShape(Capsule())
              .lineLimit(1)
              .minimumScaleFactor(0.75)
              .fixedSize(horizontal: true, vertical: false)
          } else {
            Image(systemName: "bus.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(accent)
          }
        }
      } compactTrailing: {
        BusCountdownText(
          state: context.state,
          style: .compact,
          font: .system(size: 12, weight: .heavy, design: .rounded)
        )
        .monospacedDigit()
        .foregroundStyle(countdownTint)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      } minimal: {
        ZStack {
          Circle()
            .fill(accent.opacity(0.22))
          Circle()
            .stroke(accent, lineWidth: 1.8)
          Image(systemName: "bus.fill")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(accent)
        }
      }
      .widgetURL(
        BusArrivalDeepLink.route(
          provider: context.attributes.provider,
          routeKey: context.attributes.routeKey,
          pathId: context.attributes.pathId,
          stopId: context.state.displayStopId
        )
      )
      .keylineTint(accent)
    }
  }
}

// MARK: - Expanded Body (shared by Dynamic Island & Lock Screen)

private struct ExpandedBusBodyView: View {
  let context: ActivityViewContext<BusArrivalAttributes>
  let accent: Color
  let isDark: Bool
  var isDynamicIsland: Bool = false

  private var primaryTextColor: Color {
    isDark ? .white : Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private var secondaryTextColor: Color {
    isDark ? Color(white: 0.68) : Color(red: 0.39, green: 0.43, blue: 0.49)
  }

  private var plateTextColor: Color {
    isDark ? Color(white: 0.78) : Color(red: 0.25, green: 0.29, blue: 0.36)
  }

  private var statusLabel: String {
    if let mode = busTrimmedText(context.state.modeLabel) {
      return mode
    }
    return context.state.isBoardedPhase ? "已上車" : "等待上車"
  }

  private var targetStopName: String {
    busTrimmedText(context.state.displayStopName) ?? "背景乘車提醒"
  }

  private var headlineStopName: String {
    if let liveBusStop = context.state.currentBusStopLabel,
      liveBusStop != targetStopName
    {
      return liveBusStop
    }
    return targetStopName
  }

  private var bottomSubtitle: String {
    if let status = busTrimmedText(context.state.statusText) {
      return status
    }
    if let path = busTrimmedText(context.attributes.pathName) {
      return path
    }
    return context.state.isBoardedPhase ? "搭乘中" : "等待公車進站"
  }

  private var remainingStopsText: String? {
    if let stops = context.state.progressRemainingStops {
      if stops <= 0 {
        return context.state.isBoardedPhase ? "即將抵達" : "即將進站"
      }
      return "還有 \(stops) 站"
    }
    if context.state.progressIsArriving {
      return context.state.isBoardedPhase ? "即將抵達" : "即將進站"
    }
    return nil
  }

  var body: some View {
    let state = context.state
    let showsVehicle = (state.progressValue ?? 0) > 0 || state.progressIsArriving
    let showsBoardingPrompt = state.isWaitingPhase && state.boardingPromptActive

    VStack(alignment: .leading, spacing: isDynamicIsland ? (showsBoardingPrompt ? 4 : 5) : 7) {
      // Status pill + direction (in Dynamic Island) + vehicle plate row
      HStack(alignment: .center, spacing: 6) {
        HStack(spacing: 5) {
          Circle()
            .fill(accent)
            .frame(width: 6, height: 6)
          Text(statusLabel)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(isDark ? accent : busLightModeAccent(state: state))
            .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(accent.opacity(isDark ? 0.18 : 0.14))
        .clipShape(Capsule())

        if isDynamicIsland, let dir = busTrimmedText(context.attributes.pathName) {
          Text(dir)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(secondaryTextColor)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .truncationMode(.tail)
        }

        Spacer(minLength: 4)

        if let plate = busTrimmedText(state.vehicleId) {
          HStack(spacing: 4) {
            Image(systemName: "bus.fill")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(secondaryTextColor)
            Text(plate)
              .font(.system(size: 12, weight: .semibold, design: .monospaced))
              .foregroundStyle(plateTextColor)
              .lineLimit(1)
          }
          .fixedSize(horizontal: true, vertical: false)
        } else {
          Text(state.isBoardedPhase ? "車程" : "公車進站")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(secondaryTextColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
      }

      // Current stop / headline row
      HStack(spacing: 7) {
        ZStack {
          Circle()
            .fill(accent)
            .frame(width: 18, height: 18)
          Image(systemName: "mappin")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(state.isWaitingPhase ? Color.black : Color.white)
        }
        Text(headlineStopName)
          .font(.system(size: isDynamicIsland ? 15 : 16, weight: .bold))
          .foregroundStyle(primaryTextColor)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
      }

      // TaipeiFlow-style transit progress bar with moving bus badge
      BusTransitProgressTrack(
        progress: state.progressFraction,
        accent: accent,
        showsVehicle: showsVehicle,
        isDark: isDark
      )

      // Bottom target stop + stops-remaining + timestamp row
      if isDynamicIsland {
        HStack(alignment: .center, spacing: 8) {
          HStack(spacing: 5) {
            Image(systemName: "bus.fill")
              .font(.system(size: 11.5, weight: .bold))
              .foregroundStyle(isDark ? accent : busLightModeAccent(state: state))
            Text(targetStopName)
              .font(.system(size: 12.5, weight: .bold))
              .foregroundStyle(primaryTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.75)
          }

          Spacer(minLength: 8)

          if let remainingText = remainingStopsText {
            Text(remainingText)
              .font(.system(size: 12.5, weight: .heavy))
              .foregroundStyle(isDark ? accent : busLightModeAccent(state: state))
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          } else {
            Text(state.updatedAt, style: .time)
              .font(.system(size: 11, weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(secondaryTextColor)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }
        }
        .padding(.horizontal, 4)
      } else {
        HStack(alignment: .bottom, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
              Image(systemName: "bus.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(isDark ? accent : busLightModeAccent(state: state))
              Text(targetStopName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            Text(bottomSubtitle)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(secondaryTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
              .truncationMode(.tail)
          }

          Spacer(minLength: 8)

          VStack(alignment: .trailing, spacing: 2) {
            if let remainingText = remainingStopsText {
              Text(remainingText)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(isDark ? accent : busLightModeAccent(state: state))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            Text(state.updatedAt, style: .time)
              .font(.system(size: 11, weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(secondaryTextColor)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }
        }
      }

      if showsBoardingPrompt, let promptId = state.boardingPromptId {
        BusBoardingPromptRow(
          promptId: promptId,
          isDark: isDark,
          isDynamicIsland: isDynamicIsland
        )
      }
    }
  }
}

private struct BusBoardingPromptRow: View {
  let promptId: String
  let isDark: Bool
  let isDynamicIsland: Bool

  var body: some View {
    HStack(spacing: 6) {
      Text("你上車了嗎？")
        .font(.system(size: isDynamicIsland ? 11.5 : 12.5, weight: .bold))
        .foregroundStyle(
          isDark ? .white : Color(red: 0.11, green: 0.14, blue: 0.19)
        )
        .lineLimit(1)
        .minimumScaleFactor(0.8)

      Spacer(minLength: 4)

      Button(intent: BusArrivalBoardingIntent(boarded: false, promptId: promptId)) {
        Text("還沒上車")
          .font(.system(size: isDynamicIsland ? 11 : 12, weight: .bold))
          .foregroundStyle(
            isDark
              ? Color(white: 0.88)
              : Color(red: 0.25, green: 0.29, blue: 0.36)
          )
          .padding(.horizontal, isDynamicIsland ? 9 : 11)
          .padding(.vertical, isDynamicIsland ? 4 : 5)
          .background(
            isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
          )
          .clipShape(Capsule())
      }
      .buttonStyle(.plain)

      Button(intent: BusArrivalBoardingIntent(boarded: true, promptId: promptId)) {
        Text("我已上車")
          .font(.system(size: isDynamicIsland ? 11 : 12, weight: .bold))
          .foregroundStyle(.white)
          .padding(.horizontal, isDynamicIsland ? 10 : 12)
          .padding(.vertical, isDynamicIsland ? 4 : 5)
          .background(Color(red: 0.12, green: 0.68, blue: 0.44))
          .clipShape(Capsule())
      }
      .buttonStyle(.plain)
    }
    .padding(.top, isDynamicIsland ? 1 : 2)
  }
}

// MARK: - Lock Screen / Notification Center Live Activity View

private struct LockScreenActivityView: View {
  let context: ActivityViewContext<BusArrivalAttributes>

  @Environment(\.colorScheme) private var colorScheme

  private var isDark: Bool {
    colorScheme == .dark
  }

  private var backgroundTint: Color {
    isDark
      ? Color(red: 0.05, green: 0.06, blue: 0.08)
      : Color(red: 0.95, green: 0.96, blue: 0.98)
  }

  private var actionForeground: Color {
    isDark ? .white : Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private var directionTextColor: Color {
    isDark ? Color(white: 0.72) : Color(red: 0.39, green: 0.43, blue: 0.49)
  }

  var body: some View {
    let accent = busPhaseAccentColor(state: context.state)
    let badgeTint = busBadgeColor(state: context.state, accent: accent)
    let countdownTint = isDark
      ? busCountdownColor(state: context.state, accent: accent)
      : busLightModeAccent(state: context.state)

    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center) {
        HStack(spacing: 8) {
          BusRouteBadgeView(
            label: context.attributes.routeName,
            accent: badgeTint,
            textColor: context.state.isWaitingPhase ? .black : .white
          )
          if let dir = busTrimmedText(context.attributes.pathName) {
            Text(dir)
              .font(.system(size: 13.5, weight: .semibold))
              .foregroundStyle(directionTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
        }
        Spacer(minLength: 8)
        BusCountdownText(
          state: context.state,
          style: .expanded,
          font: .system(size: 24, weight: .heavy, design: .rounded)
        )
        .monospacedDigit()
        .foregroundStyle(countdownTint)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      }

      ExpandedBusBodyView(
        context: context,
        accent: accent,
        isDark: isDark
      )
    }
    .padding(14)
    .widgetURL(
      BusArrivalDeepLink.route(
        provider: context.attributes.provider,
        routeKey: context.attributes.routeKey,
        pathId: context.attributes.pathId,
        stopId: context.state.displayStopId
      )
    )
    .activityBackgroundTint(backgroundTint)
    .activitySystemActionForegroundColor(actionForeground)
  }
}

// MARK: - Subviews

private struct BusRouteBadgeView: View {
  let label: String
  let accent: Color
  let textColor: Color

  var body: some View {
    HStack(spacing: 4) {
      if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Image(systemName: "bus.fill")
          .font(.system(size: 13, weight: .bold))
      } else {
        Text(label)
          .font(.system(size: 14, weight: .heavy, design: .rounded))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    }
    .foregroundStyle(textColor)
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(accent)
    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
  }
}

private struct BusTransitProgressTrack: View {
  let progress: Double
  let accent: Color
  let showsVehicle: Bool
  let isDark: Bool

  var body: some View {
    let clamped = min(max(progress, 0.08), 0.92)
    GeometryReader { geo in
      let trackW = max(1, geo.size.width)
      let knobSize: CGFloat = 22
      let knobX = (trackW - knobSize) * clamped

      ZStack(alignment: .leading) {
        Capsule()
          .fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
          .frame(height: 6)

        Capsule()
          .fill(
            LinearGradient(
              colors: [accent.opacity(0.75), accent],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
          .frame(width: max(12, knobX + knobSize * 0.5), height: 6)
          .opacity(showsVehicle ? 1 : 0)

        HStack {
          Spacer()
          Circle()
            .stroke(accent, lineWidth: 2.2)
            .background(Circle().fill(isDark ? Color.black : Color.white))
            .frame(width: 11, height: 11)
        }

        ZStack {
          Circle()
            .fill(accent)
            .frame(width: knobSize, height: knobSize)
          Circle()
            .stroke(Color.white, lineWidth: 2)
            .frame(width: knobSize, height: knobSize)
          Image(systemName: "bus.fill")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white)
        }
        .offset(x: knobX)
        .opacity(showsVehicle ? 1 : 0)
      }
      .frame(height: knobSize)
    }
    .frame(height: 22)
  }
}

private struct BusCountdownText: View {
  let state: BusArrivalAttributes.ContentState
  let style: BusCountdownStyle
  let font: Font

  var body: some View {
    if let timerInterval = state.etaTimerInterval {
      let timer = Text(
        timerInterval: timerInterval,
        pauseTime: nil,
        countsDown: true,
        showsHours: state.etaShowsHours
      )
      .font(font)

      if style == .compact {
        // The system ticks even without another ActivityKit update. Bound the
        // timer's otherwise flexible width so it cannot stretch the island.
        timer
          .multilineTextAlignment(.trailing)
          .frame(width: state.etaShowsHours ? 50 : 40, alignment: .trailing)
      } else {
        // Text(timerInterval:) expands greedily in WidgetKit if left unbounded,
        // which collapses Dynamic Island regions or crushes Lock Screen titles.
        timer
          .multilineTextAlignment(.trailing)
          .frame(width: state.etaShowsHours ? 96 : 68, alignment: .trailing)
      }
    } else if style == .compact {
      Text(state.compactEtaLabel)
        .font(font)
    } else {
      Text(fallbackText ?? defaultText)
        .font(font)
    }
  }

  private var fallbackText: String? {
    if let msg = busTrimmedText(state.etaMessage) {
      switch style {
      case .compact:
        return msg.count > 4 ? String(msg.prefix(4)) : msg
      case .expanded:
        return msg
      }
    }
    guard let sec = state.etaSeconds else {
      return nil
    }
    if sec <= 0 {
      switch style {
      case .compact:
        return "進站"
      case .expanded:
        return "進站中"
      }
    }
    return nil
  }

  private var defaultText: String {
    if style == .compact, let mode = busTrimmedText(state.modeLabel) {
      return mode.count > 4 ? String(mode.prefix(4)) : mode
    }
    return "--"
  }
}

// MARK: - Phase Colors & Helpers

private enum BusCountdownStyle {
  case compact
  case expanded
}

private func busPhaseAccentColor(state: BusArrivalAttributes.ContentState) -> Color {
  if state.isBoardedPhase {
    // Vibrant emerald green when on board the bus (TaipeiFlow riding accent)
    return Color(red: 0.22, green: 0.84, blue: 0.56)
  }
  // Warm amber-yellow when waiting for bus (TaipeiFlow waiting accent)
  return Color(red: 0.96, green: 0.68, blue: 0.08)
}

private func busBadgeColor(
  state: BusArrivalAttributes.ContentState,
  accent: Color
) -> Color {
  if state.isWaitingPhase {
    return accent
  }
  return Color(red: 0.09, green: 0.60, blue: 0.85)
}

private func busCountdownColor(
  state: BusArrivalAttributes.ContentState,
  accent: Color
) -> Color {
  if state.isWaitingPhase {
    if let sec = state.etaSeconds, sec <= 60 {
      return Color(red: 0.98, green: 0.45, blue: 0.20)
    }
    return Color(red: 0.99, green: 0.74, blue: 0.14)
  }
  return Color(red: 0.20, green: 0.80, blue: 0.92)
}

private func busLightModeAccent(state: BusArrivalAttributes.ContentState) -> Color {
  if state.isBoardedPhase {
    return Color(red: 0.05, green: 0.56, blue: 0.34)
  }
  return Color(red: 0.76, green: 0.48, blue: 0.0)
}

private func busTrimmedText(_ value: String?) -> String? {
  guard let value else { return nil }
  let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
  return trimmed.isEmpty ? nil : trimmed
}

private func compactBusRouteName(_ text: String) -> String {
  let trimmed = busTrimmedText(text) ?? text
  if trimmed.count <= 5 {
    return trimmed
  }
  return String(trimmed.prefix(5))
}

private func expandedLeadingRouteName(_ text: String) -> String {
  let trimmed = busTrimmedText(text) ?? text
  if let range = trimmed.range(of: " / ") {
    let prefix = trimmed[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    if !prefix.isEmpty {
      return prefix
    }
  }
  return trimmed
}

private enum BusArrivalDeepLink {
  static func route(
    provider: String,
    routeKey: Int,
    pathId: Int,
    stopId: Int
  ) -> URL? {
    var components = URLComponents()
    components.scheme = "yabus"
    components.host = "route"
    components.queryItems = [
      URLQueryItem(name: "provider", value: provider),
      URLQueryItem(name: "routeKey", value: String(routeKey)),
      URLQueryItem(name: "pathId", value: String(pathId)),
      URLQueryItem(name: "stopId", value: String(stopId)),
      URLQueryItem(name: "source", value: "live_activity"),
    ]
    return components.url
  }
}
