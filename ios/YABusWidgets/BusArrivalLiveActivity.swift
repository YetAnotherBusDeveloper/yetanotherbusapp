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

      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          BusRouteBadgeView(
            label: expandedLeadingRouteName(context.attributes.routeName),
            accent: accent,
            textColor: busInk
          )
          .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          BusCountdownBlock(
            state: context.state,
            size: 20,
            tint: accent,
            captionTint: Color(white: 0.68)
          )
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
              .foregroundStyle(busInk)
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
        .foregroundStyle(accent)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      } minimal: {
        ZStack {
          Circle()
            .stroke(accent.opacity(0.3), lineWidth: 2)
          Circle()
            .trim(from: 0, to: context.state.track.fraction)
            .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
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

  /// The accent, dark enough to read as text on a light Lock Screen.
  private var accentText: Color {
    isDark ? accent : busLightModeAccent(state: context.state)
  }

  private var statusLabel: String {
    if context.state.phase == .incoming {
      return "公車快到了"
    }
    if let mode = busTrimmedText(context.state.modeLabel) {
      return mode
    }
    return context.state.isBoardedPhase ? "已上車" : "等待上車"
  }

  private var targetStopName: String {
    busTrimmedText(context.state.displayStopName) ?? "背景乘車提醒"
  }

  /// Where the bus is now, or what is known instead.
  private var busCaption: (text: String, isLocation: Bool) {
    if let stop = context.state.currentBusStopLabel {
      return (stop, true)
    }
    if let status = busTrimmedText(context.state.statusText) {
      return (status, false)
    }
    return (context.state.isBoardedPhase ? "搭乘中" : "還不知道公車在哪", false)
  }

  private var remainingStopsText: String? {
    if let stops = context.state.progressRemainingStops, stops > 0 {
      return "還有 \(stops) 站"
    }
    if context.state.progressIsArriving {
      return context.state.isBoardedPhase ? "即將抵達" : "即將進站"
    }
    return nil
  }

  var body: some View {
    let state = context.state
    let showsBoardingPrompt = state.isWaitingPhase && state.boardingPromptActive

    VStack(alignment: .leading, spacing: showsBoardingPrompt ? 4 : 5) {
      // Status pill + direction (in Dynamic Island) + vehicle plate row
      HStack(alignment: .center, spacing: 6) {
        HStack(spacing: 5) {
          Circle()
            .fill(accentText)
            .frame(width: 6, height: 6)
          Text(statusLabel)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(accentText)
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
            Image(systemName: state.vehiclePinned ? "pin.fill" : "bus.fill")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(state.vehiclePinned ? accentText : secondaryTextColor)
            Text(plate)
              .font(.system(size: 12, weight: .semibold, design: .monospaced))
              .foregroundStyle(plateTextColor)
              .lineLimit(1)
          }
          .fixedSize(horizontal: true, vertical: false)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(state.vehiclePinned ? "釘選的公車 \(plate)" : plate)
        }
      }

      // The rider's stop, at the right end of the line below, and how far it is.
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(targetStopName)
          .font(.system(size: isDynamicIsland ? 15 : 17, weight: .bold))
          .foregroundStyle(primaryTextColor)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
        Spacer(minLength: 6)
        if let remainingText = remainingStopsText {
          Text(remainingText)
            .font(.system(size: isDynamicIsland ? 13.5 : 15, weight: .heavy))
            .monospacedDigit()
            .foregroundStyle(accentText)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
      }

      BusTrackView(track: state.track, accent: accent, isDark: isDark)

      // iOS cuts the card off at 160 points, so the question takes the place of
      // the caption.
      if showsBoardingPrompt, let promptId = state.boardingPromptId {
        BusBoardingPromptRow(
          promptId: promptId,
          isDark: isDark,
          isDynamicIsland: isDynamicIsland
        )
      } else {
        // Where the bus is, and how old that is.
        HStack(spacing: 5) {
          if busCaption.isLocation {
            Image(systemName: "bus.fill")
              .font(.system(size: 10.5, weight: .bold))
              .foregroundStyle(accentText)
          }
          Text(busCaption.text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(secondaryTextColor)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
          Spacer(minLength: 8)
          (Text(state.updatedAt, style: .time) + Text(" 更新"))
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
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
    let countdownTint = isDark ? accent : busLightModeAccent(state: context.state)

    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .center) {
        HStack(spacing: 8) {
          BusRouteBadgeView(
            label: context.attributes.routeName,
            accent: accent,
            textColor: busInk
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
        BusCountdownBlock(
          state: context.state,
          size: 22,
          tint: countdownTint,
          captionTint: directionTextColor
        )
      }

      ExpandedBusBodyView(
        context: context,
        accent: accent,
        isDark: isDark
      )
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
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

/// The line to the rider's stop: one dot per stop, the bus where it is now,
/// a ring at the rider's stop.
private struct BusTrackView: View {
  let track: BusArrivalAttributes.ContentState.Track
  let accent: Color
  let isDark: Bool

  private let busSize: CGFloat = 22
  private let lineHeight: CGFloat = 6

  var body: some View {
    GeometryReader { geo in
      let inset = busSize / 2
      let length = max(1, geo.size.width - busSize)
      let midY = geo.size.height / 2
      let step = length / CGFloat(track.segments)
      let busX = inset + length * track.fraction

      ZStack {
        Capsule()
          .fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
          .frame(width: length + lineHeight, height: lineHeight)
          .position(x: geo.size.width / 2, y: midY)

        if track.position != nil {
          Capsule()
            .fill(accent)
            .frame(width: length * track.fraction + lineHeight, height: lineHeight)
            .position(x: inset + length * track.fraction / 2, y: midY)
        }

        if track.showsDots, track.segments > 1 {
          ForEach(1..<track.segments, id: \.self) { stop in
            let passed = Double(stop) < (track.position ?? -1)
            Circle()
              .fill(passed ? busInk.opacity(0.45) : dotColor)
              .frame(width: 3, height: 3)
              .position(x: inset + step * CGFloat(stop), y: midY)
          }
        }

        if track.hasTarget {
          Circle()
            .fill(isDark ? Color.black : Color.white)
            .overlay(Circle().strokeBorder(accent, lineWidth: 3))
            .frame(width: 14, height: 14)
            .position(x: inset + length, y: midY)
        }

        if track.position != nil {
          ZStack {
            Circle().fill(accent)
            Circle().strokeBorder(Color.white, lineWidth: 2)
            Image(systemName: "bus.fill")
              .font(.system(size: 10.5, weight: .bold))
              .foregroundStyle(busInk)
          }
          .frame(width: busSize, height: busSize)
          .position(x: busX, y: midY)

          if track.isCut {
            // Further away than the line shows: it has not started along it.
            HStack(spacing: 2.5) {
              ForEach(0..<3, id: \.self) { _ in
                Image(systemName: "chevron.compact.right")
                  .font(.system(size: 9, weight: .heavy))
              }
            }
            .foregroundStyle(accent)
            .position(x: busX + busSize / 2 + 12, y: midY)
          }
        }
      }
    }
    .frame(height: busSize)
    .accessibilityHidden(true)
  }

  private var dotColor: Color {
    isDark ? Color.white.opacity(0.6) : Color.black.opacity(0.42)
  }
}

/// The countdown with what it counts down to. On its own, "8:03" on a Lock
/// Screen reads as a time of day.
private struct BusCountdownBlock: View {
  let state: BusArrivalAttributes.ContentState
  let size: CGFloat
  let tint: Color
  let captionTint: Color

  var body: some View {
    VStack(alignment: .trailing, spacing: 0) {
      BusCountdownText(
        state: state,
        style: .expanded,
        font: .system(size: size, weight: .heavy, design: .rounded)
      )
      .monospacedDigit()
      .foregroundStyle(tint)
      .lineLimit(1)
      .minimumScaleFactor(0.65)
      if state.etaTimerInterval != nil {
        Text(state.isBoardedPhase ? "後抵達" : "後進站")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(captionTint)
          .lineLimit(1)
      }
    }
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

/// Text and symbols on top of an accent colour.
private let busInk = Color(red: 0.05, green: 0.07, blue: 0.10)

/// One colour per phase, used for everything on the card: blue while waiting,
/// yellow once the bus is about to arrive, green on board.
private func busPhaseAccentColor(state: BusArrivalAttributes.ContentState) -> Color {
  switch state.phase {
  case .waiting:
    return Color(red: 0.38, green: 0.68, blue: 1.0)
  case .incoming:
    return Color(red: 1.0, green: 0.76, blue: 0.16)
  case .boarded:
    return Color(red: 0.22, green: 0.84, blue: 0.56)
  }
}

private func busLightModeAccent(state: BusArrivalAttributes.ContentState) -> Color {
  switch state.phase {
  case .waiting:
    return Color(red: 0.04, green: 0.38, blue: 0.82)
  case .incoming:
    return Color(red: 0.65, green: 0.40, blue: 0.0)
  case .boarded:
    return Color(red: 0.05, green: 0.50, blue: 0.30)
  }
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
