import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

struct BusArrivalLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: BusArrivalAttributes.self) { context in
      LockScreenActivityView(context: context)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          expandedLeading(context: context)
            .padding(.leading, 10)
        }
        DynamicIslandExpandedRegion(.trailing) {
          expandedTrailing(context: context)
            .padding(.trailing, 10)
        }
        DynamicIslandExpandedRegion(.bottom) {
          expandedBottom(context: context)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
      } compactLeading: {
        compactLeadingView(context: context)
      } compactTrailing: {
        compactTrailingView(context: context)
      } minimal: {
        minimalView(context: context)
      }
      .widgetURL(
        BusArrivalDeepLink.route(
          provider: context.attributes.provider,
          routeKey: context.attributes.routeKey,
          pathId: context.attributes.pathId,
          stopId: context.state.displayStopId
        )
      )
      .keylineTint(etaColor(context.state))
    }
  }

  @ViewBuilder
  private func compactLeadingView(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    Text(compactRouteName(context.attributes.routeName))
      .font(.system(size: 12, weight: .heavy, design: .rounded))
      .foregroundStyle(.white)
      .lineLimit(1)
      .minimumScaleFactor(0.55)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(
        Capsule(style: .continuous)
          .fill(etaColor(context.state).opacity(0.9))
      )
      .frame(width: 42, alignment: .leading)
      .clipped()
  }

  @ViewBuilder
  private func compactTrailingView(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    countdownText(
      context.state,
      style: .compact,
      font: .system(size: 13, weight: .bold, design: .rounded)
    )
    .foregroundStyle(etaColor(context.state))
    .lineLimit(1)
    .minimumScaleFactor(0.45)
    .monospacedDigit()
    .frame(width: 58, alignment: .trailing)
  }

  @ViewBuilder
  private func minimalView(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    ZStack {
      Circle()
        .fill(etaColor(context.state).opacity(0.25))
      countdownText(
        context.state,
        style: .minimal,
        font: .system(size: 11, weight: .heavy, design: .rounded)
      )
      .foregroundStyle(etaColor(context.state))
      .minimumScaleFactor(0.5)
      .monospacedDigit()
    }
  }

  @ViewBuilder
  private func expandedLeading(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        routeBadge(context.attributes.routeName, surface: .dynamicIsland)
        Text(context.attributes.pathName)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      if let modeLabel = trimmedText(context.state.modeLabel) {
        modePill(modeLabel, surface: .dynamicIsland)
      }

      HStack(spacing: 5) {
        Image(systemName: "mappin.circle.fill")
          .font(.system(size: 13))
          .foregroundStyle(.cyan)
        Text(displayStopName(context.state))
          .font(.system(size: 14, weight: .semibold))
          .lineLimit(1)
      }
    }
  }

  @ViewBuilder
  private func expandedTrailing(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    VStack(alignment: .trailing, spacing: 2) {
      countdownText(
        context.state,
        style: .expanded,
        font: .system(size: 24, weight: .bold, design: .rounded)
      )
      .foregroundStyle(etaColor(context.state))
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .monospacedDigit()

      if let vehicleId = trimmedText(context.state.vehicleId) {
        HStack(spacing: 3) {
          Image(systemName: "bus")
            .font(.system(size: 10))
          Text(vehicleId)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .lineLimit(1)
        }
        .foregroundStyle(.secondary)
      }
    }
  }

  @ViewBuilder
  private func expandedBottom(
    context: ActivityViewContext<BusArrivalAttributes>
  ) -> some View {
    VStack(spacing: 3) {
      BusProgressBarView(
        state: context.state,
        isDark: true
      )

      HStack {
        if let statusText = trimmedText(context.state.statusText) {
          Text(dynamicIslandStatusText(statusText))
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.75))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .allowsTightening(true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Spacer(minLength: 6)
        Text(context.state.updatedAt, style: .time)
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(Color(white: 0.5))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .layoutPriority(1)
      }
      .padding(.horizontal, 2)
    }
  }

  // lockScreenView 已移至 LockScreenActivityView struct（見下方）

  @ViewBuilder
  private func routeBadge(
    _ name: String,
    surface: ActivitySurface
  ) -> some View {
    Text(name)
      .font(.system(size: 14, weight: .heavy, design: .rounded))
      .foregroundStyle(routeBadgeTextColor(surface: surface))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(
            LinearGradient(
              colors: [Color(red: 0.0, green: 0.7, blue: 0.8), Color(red: 0.0, green: 0.55, blue: 0.75)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
      )
  }

  @ViewBuilder
  private func modePill(_ label: String, surface: ActivitySurface, colorScheme: ColorScheme = .dark) -> some View {
    let accent = modePillAccentColor(label)
    HStack(spacing: 4) {
      if let accent {
        Circle()
          .fill(accent)
          .frame(width: 5.5, height: 5.5)
      }
      Text(label)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(accent ?? modePillTextColor(surface: surface, colorScheme: colorScheme))
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(
      Capsule(style: .continuous)
        .fill(
          accent?.opacity(0.18)
            ?? modePillBackgroundColor(surface: surface, colorScheme: colorScheme)
        )
    )
  }

  private func modePillAccentColor(_ label: String) -> Color? {
    if label.contains("已上車")
      || label.localizedCaseInsensitiveContains("boarded")
      || label.localizedCaseInsensitiveContains("on board")
    {
      return Color(red: 0.22, green: 0.84, blue: 0.56)
    }
    if label.contains("等待")
      || label.contains("尚未")
      || label.localizedCaseInsensitiveContains("waiting")
    {
      return Color(red: 0.25, green: 0.82, blue: 0.92)
    }
    return nil
  }

  @ViewBuilder
  private func stopLineView(
    _ state: BusArrivalAttributes.ContentState,
    surface: ActivitySurface,
    colorScheme: ColorScheme = .dark
  ) -> some View {
    if let stopLine = stopLineData(state) {
      VStack(spacing: 6) {
        HStack(spacing: 0) {
          ForEach(stopLine.stopNames.indices, id: \.self) { index in
            stopMarker(
              isCurrent: index == stopLine.currentStopIndex,
              isHighlighted: index == stopLine.highlightedStopIndex,
              surface: surface,
              colorScheme: colorScheme
            )
            .frame(width: 18)

            if index < stopLine.stopNames.count - 1 {
              stopConnector(
                intensity: stopConnectorOpacity(
                  currentStopIndex: stopLine.currentStopIndex,
                  connectorIndex: index
                ),
                surface: surface,
                colorScheme: colorScheme
              )
            }
          }
        }

        HStack(alignment: .top, spacing: 6) {
          ForEach(stopLine.stopNames.indices, id: \.self) { index in
            stopLineLabel(
              stopLine.stopNames[index],
              isCurrent: index == stopLine.currentStopIndex,
              isHighlighted: index == stopLine.highlightedStopIndex,
              surface: surface,
              colorScheme: colorScheme
            )
          }
        }
      }
    } else {
      let previousStopName = trimmedText(state.previousStopName)
      let nextStopName = trimmedText(state.nextStopName)
      let currentStopName = displayStopName(state)

      if previousStopName == nil && nextStopName == nil {
        HStack {
          Spacer(minLength: 0)
          stopLineLabel(
            currentStopName,
            isCurrent: true,
            isHighlighted: true,
            surface: surface,
            colorScheme: colorScheme
          )
          Spacer(minLength: 0)
        }
      } else {
        VStack(spacing: 6) {
          HStack(spacing: 0) {
            stopMarker(isCurrent: false, isHighlighted: false, surface: surface, colorScheme: colorScheme)
              .frame(width: 18)
            stopConnector(intensity: 0.4, surface: surface, colorScheme: colorScheme)
            stopMarker(isCurrent: true, isHighlighted: true, surface: surface, colorScheme: colorScheme)
              .frame(width: 18)
            stopConnector(intensity: 0.22, surface: surface, colorScheme: colorScheme)
            stopMarker(isCurrent: false, isHighlighted: false, surface: surface, colorScheme: colorScheme)
              .frame(width: 18)
          }

          HStack(alignment: .center, spacing: 8) {
            stopLineLabel(
              previousStopName ?? "起點",
              isCurrent: false,
              isHighlighted: false,
              surface: surface,
              colorScheme: colorScheme
            )
            stopLineLabel(
              currentStopName,
              isCurrent: true,
              isHighlighted: true,
              surface: surface,
              colorScheme: colorScheme
            )
            stopLineLabel(
              nextStopName ?? "終點",
              isCurrent: false,
              isHighlighted: false,
              surface: surface,
              colorScheme: colorScheme
            )
          }
        }
      }
    }
  }

  @ViewBuilder
  private func stopMarker(
    isCurrent: Bool,
    isHighlighted: Bool,
    surface: ActivitySurface,
    colorScheme: ColorScheme = .dark
  ) -> some View {
    if isCurrent {
      ZStack {
        if isHighlighted {
          Circle()
            .stroke(stopMarkerRingColor(surface: surface, colorScheme: colorScheme), lineWidth: 2)
            .frame(width: 20, height: 20)
        }
        Circle()
          .fill(Color(red: 0.0, green: 0.74, blue: 0.83))
          .frame(width: 16, height: 16)
        Image(systemName: "bus.fill")
          .font(.system(size: 8, weight: .bold))
          .foregroundStyle(.white)
      }
    } else if isHighlighted {
      Circle()
        .strokeBorder(Color(red: 0.0, green: 0.74, blue: 0.83), lineWidth: 2)
        .background(
          Circle()
            .fill(Color(red: 0.0, green: 0.74, blue: 0.83).opacity(0.18))
        )
        .frame(width: 12, height: 12)
    } else {
      Circle()
        .fill(stopMarkerColor(surface: surface, colorScheme: colorScheme))
        .frame(width: 8, height: 8)
    }
  }

  @ViewBuilder
  private func stopConnector(intensity: Double, surface: ActivitySurface, colorScheme: ColorScheme = .dark) -> some View {
    let passed = intensity >= 0.4
    Capsule(style: .continuous)
      .fill(
        passed
          ? Color(red: 0.0, green: 0.74, blue: 0.83).opacity(surface == .dynamicIsland ? 0.65 : 0.72)
          : stopConnectorColor(surface: surface, intensity: intensity, colorScheme: colorScheme)
      )
      .frame(maxWidth: .infinity)
      .frame(height: passed ? 2.5 : 2)
      .padding(.horizontal, 4)
  }

  @ViewBuilder
  private func stopLineLabel(
    _ text: String,
    isCurrent: Bool,
    isHighlighted: Bool,
    surface: ActivitySurface,
    colorScheme: ColorScheme = .dark
  ) -> some View {
    Text(compactStopLineLabel(text))
      .font(
        .system(
          size: isCurrent ? 10.5 : 9.5,
          weight: isCurrent || isHighlighted ? .semibold : .medium
        )
      )
      .foregroundStyle(
        stopLineLabelColor(
          isCurrent: isCurrent,
          isHighlighted: isHighlighted,
          surface: surface,
          colorScheme: colorScheme
        )
      )
      .lineLimit(2)
      .minimumScaleFactor(0.7)
      .lineSpacing(-1)
      .multilineTextAlignment(.center)
      .frame(
        maxWidth: .infinity,
        minHeight: surface == .dynamicIsland ? 23 : 28,
        alignment: .top
      )
  }

  private func stopLineData(
    _ state: BusArrivalAttributes.ContentState
  ) -> StopLineData? {
    guard !state.lineStopNames.isEmpty else {
      return nil
    }

    let currentStopIndex = normalizedStopLineIndex(
      state.lineCurrentStopIndex,
      count: state.lineStopNames.count
    ) ?? 0
    let highlightedStopIndex = normalizedStopLineIndex(
      state.lineHighlightedStopIndex,
      count: state.lineStopNames.count
    )

    return StopLineData(
      stopNames: state.lineStopNames,
      currentStopIndex: currentStopIndex,
      highlightedStopIndex: highlightedStopIndex
    )
  }

  private func normalizedStopLineIndex(
    _ index: Int?,
    count: Int
  ) -> Int? {
    guard let index, count > 0, index >= 0, index < count else {
      return nil
    }
    return index
  }

  private func stopConnectorOpacity(
    currentStopIndex: Int,
    connectorIndex: Int
  ) -> Double {
    return connectorIndex < currentStopIndex ? 0.46 : 0.18
  }

  private func stopLineLabelColor(
    isCurrent: Bool,
    isHighlighted: Bool,
    surface: ActivitySurface,
    colorScheme: ColorScheme = .dark
  ) -> Color {
    if surface == .dynamicIsland {
      if isCurrent {
        return .primary
      }
      if isHighlighted {
        return Color(red: 0.0, green: 0.5, blue: 0.62)
      }
      return .secondary
    }

    if isCurrent {
      return lockScreenPrimaryTextColor(colorScheme: colorScheme)
    }
    if isHighlighted {
      return lockScreenHighlightTextColor(colorScheme: colorScheme)
    }
    return lockScreenSecondaryTextColor(colorScheme: colorScheme)
  }

  private func compactStopLineLabel(_ text: String) -> String {
    let trimmed = trimmedText(text) ?? text
    let separators = ["(", "（", " ", "/", "／", "-", "－"]
    var candidate = trimmed
    for separator in separators {
      if let range = candidate.range(of: separator) {
        candidate = String(candidate[..<range.lowerBound])
        break
      }
    }

    if candidate.count <= 4 {
      return candidate
    }

    return String(candidate.prefix(4)) + "…"
  }

  private func dynamicIslandStatusText(_ statusText: String) -> String {
    let parts = statusText
      .components(separatedBy: " · ")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }

    guard !parts.isEmpty else {
      return statusText
    }

    var selected: [String] = []
    if let destination = parts.first(where: { $0.hasPrefix("目的地 ") }) {
      selected.append(destination)
    } else if let boarding = parts.first(where: { $0.hasPrefix("上車站 ") }) {
      selected.append(boarding)
    } else if let nearest = parts.first(where: { $0.hasPrefix("最近站牌 ") }) {
      selected.append(nearest)
    } else {
      selected.append(parts[0])
    }

    if let eta = parts.first(where: isCompactEtaStatusPart), !selected.contains(eta) {
      selected.append(eta)
    } else if let busSummary = parts.first(where: { $0.hasPrefix("公車") }), !selected.contains(busSummary) {
      selected.append(busSummary)
    }

    return selected.joined(separator: " · ")
  }

  private func isCompactEtaStatusPart(_ value: String) -> Bool {
    if value.hasPrefix("目的地 ") ||
      value.hasPrefix("上車站 ") ||
      value.hasPrefix("最近站牌 ") ||
      value.hasPrefix("公車") {
      return false
    }

    return value.contains("秒") ||
      value.contains("分") ||
      value.contains("進站") ||
      value.contains("發車") ||
      value.contains("末班")
  }

  private func trimmedText(_ value: String?) -> String? {
    guard let value else {
      return nil
    }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private func displayStopName(_ state: BusArrivalAttributes.ContentState) -> String {
    trimmedText(state.displayStopName) ?? "背景乘車提醒"
  }

  private func compactRouteName(_ text: String) -> String {
    let trimmed = trimmedText(text) ?? text
    if trimmed.count <= 4 {
      return trimmed
    }
    return String(trimmed.prefix(4))
  }

  private func routeBadgeTextColor(surface: ActivitySurface) -> Color {
    if surface == .dynamicIsland {
      return .primary
    }
    return .white
  }

  private func modePillTextColor(surface: ActivitySurface, colorScheme: ColorScheme) -> Color {
    if surface == .dynamicIsland {
      return .primary
    }
    return lockScreenPrimaryTextColor(colorScheme: colorScheme).opacity(0.92)
  }

  private func modePillBackgroundColor(surface: ActivitySurface, colorScheme: ColorScheme) -> Color {
    if surface == .dynamicIsland {
      return .secondary.opacity(0.18)
    }
    return lockScreenModePillBackgroundColor(colorScheme: colorScheme)
  }

  private func stopMarkerRingColor(surface: ActivitySurface, colorScheme: ColorScheme) -> Color {
    if surface == .dynamicIsland {
      return .primary.opacity(0.32)
    }
    return lockScreenPrimaryTextColor(colorScheme: colorScheme).opacity(0.75)
  }

  private func stopMarkerColor(surface: ActivitySurface, colorScheme: ColorScheme) -> Color {
    if surface == .dynamicIsland {
      return .secondary.opacity(0.45)
    }
    return lockScreenSecondaryTextColor(colorScheme: colorScheme).opacity(0.45)
  }

  private func stopConnectorColor(surface: ActivitySurface, intensity: Double, colorScheme: ColorScheme) -> Color {
    if surface == .dynamicIsland {
      return .primary.opacity(max(intensity * 0.55, 0.1))
    }
    return lockScreenSecondaryTextColor(colorScheme: colorScheme).opacity(max(intensity, 0.12))
  }

  private func lockScreenBackgroundTintColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(red: 0.08, green: 0.11, blue: 0.17)
    }
    return Color(red: 0.95, green: 0.96, blue: 0.98)
  }

  private func lockScreenActionForegroundColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return .white
    }
    return Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private func lockScreenPrimaryTextColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(white: 1).opacity(0.96)
    }
    return Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private func lockScreenSecondaryTextColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(white: 0.82)
    }
    return Color(red: 0.39, green: 0.43, blue: 0.49)
  }

  private func lockScreenHighlightTextColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(red: 0.55, green: 0.9, blue: 0.98)
    }
    return Color(red: 0.0, green: 0.5, blue: 0.62)
  }

  private func lockScreenTimestampTextColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(white: 0.55)
    }
    return Color(red: 0.56, green: 0.59, blue: 0.64)
  }

  private func lockScreenModePillBackgroundColor(colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      return Color(white: 1).opacity(0.14)
    }
    return Color(red: 0.16, green: 0.22, blue: 0.31).opacity(0.1)
  }

  @ViewBuilder
  private func countdownText(
    _ state: BusArrivalAttributes.ContentState,
    style: CountdownStyle,
    font: Font
  ) -> some View {
    if let text = etaFallbackText(state, style: style) {
      Text(text)
        .font(font)
    } else if let timerInterval = state.etaTimerInterval {
      Text(
        timerInterval: timerInterval,
        pauseTime: nil,
        countsDown: true,
        showsHours: state.etaShowsHours
      )
      .font(font)
    } else {
      Text("--")
        .font(font)
    }
  }

  private func etaFallbackText(
    _ state: BusArrivalAttributes.ContentState,
    style: CountdownStyle
  ) -> String? {
    if let msg = trimmedText(state.etaMessage) {
      switch style {
      case .minimal:
        return String(msg.prefix(2))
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
      case .minimal:
        return "到"
      case .compact:
        return "進站"
      case .expanded:
        return "進站中"
      }
    }

    return nil
  }

  private func etaColor(_ state: BusArrivalAttributes.ContentState) -> Color {
    if trimmedText(state.etaMessage) != nil {
      return Color(red: 0.0, green: 0.7, blue: 0.65)
    }
    guard let sec = state.etaSeconds else {
      return Color(white: 0.5)
    }
    if sec <= 0 {
      return Color(red: 0.9, green: 0.22, blue: 0.21)
    }
    if sec < 60 {
      return Color(red: 0.9, green: 0.3, blue: 0.25)
    }
    if sec < 180 {
      return Color(red: 0.94, green: 0.42, blue: 0.0)
    }
    return Color(red: 0.0, green: 0.74, blue: 0.83)
  }

}

// MARK: - Lock Screen / Notification Center Live Activity View

private struct LockScreenActivityView: View {
  let context: ActivityViewContext<BusArrivalAttributes>

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 8) {
            lsRouteBadge(context.attributes.routeName)
            Text(context.attributes.pathName)
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(lsSecondaryTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }

          if let modeLabel = lsTrimmed(context.state.modeLabel) {
            lsModePill(modeLabel)
          }

          HStack(spacing: 5) {
            Image(systemName: "mappin.circle.fill")
              .font(.system(size: 14))
              .foregroundStyle(lsHighlightTextColor)
            Text(lsDisplayStopName(context.state))
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(lsPrimaryTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.82)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        VStack(alignment: .trailing, spacing: 3) {
          lsCountdownText(
            context.state,
            font: .system(size: 24, weight: .bold, design: .rounded)
          )
          .foregroundStyle(lsEtaColor(context.state))
          .lineLimit(1)
          .minimumScaleFactor(0.55)
          .monospacedDigit()
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 84, alignment: .trailing)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(lsEtaColor(context.state).opacity(colorScheme == .dark ? 0.18 : 0.14))
          )

          if let vehicleId = lsTrimmed(context.state.vehicleId) {
            HStack(spacing: 3) {
              Image(systemName: "bus")
                .font(.system(size: 10))
              Text(vehicleId)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
            }
            .foregroundStyle(lsSecondaryTextColor)
          }

          Text(context.state.updatedAt, style: .time)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(lsTimestampTextColor)
        }
      }

      if let statusText = lsTrimmed(context.state.statusText) {
        Text(statusText)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(lsSecondaryTextColor)
          .lineLimit(1)
          .minimumScaleFactor(0.78)
          .truncationMode(.tail)
      }

      BusProgressBarView(
        state: context.state,
        isDark: colorScheme == .dark
      )
      .padding(.top, 2)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .widgetURL(
      BusArrivalDeepLink.route(
        provider: context.attributes.provider,
        routeKey: context.attributes.routeKey,
        pathId: context.attributes.pathId,
        stopId: context.state.displayStopId
      )
    )
    .activityBackgroundTint(lsBackgroundTintColor)
    .activitySystemActionForegroundColor(lsActionForegroundColor)
  }

  // MARK: Colours (resolved via @Environment colorScheme)

  private var lsBackgroundTintColor: Color {
    colorScheme == .dark
      ? Color(red: 0.08, green: 0.11, blue: 0.17)
      : Color(red: 0.95, green: 0.96, blue: 0.98)
  }

  private var lsActionForegroundColor: Color {
    colorScheme == .dark
      ? .white
      : Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private var lsPrimaryTextColor: Color {
    colorScheme == .dark
      ? Color(white: 1).opacity(0.96)
      : Color(red: 0.11, green: 0.14, blue: 0.19)
  }

  private var lsSecondaryTextColor: Color {
    colorScheme == .dark
      ? Color(white: 0.82)
      : Color(red: 0.39, green: 0.43, blue: 0.49)
  }

  private var lsHighlightTextColor: Color {
    colorScheme == .dark
      ? Color(red: 0.55, green: 0.9, blue: 0.98)
      : Color(red: 0.0, green: 0.5, blue: 0.62)
  }

  private var lsTimestampTextColor: Color {
    colorScheme == .dark
      ? Color(white: 0.55)
      : Color(red: 0.56, green: 0.59, blue: 0.64)
  }

  private var lsModePillBackgroundColor: Color {
    colorScheme == .dark
      ? Color(white: 1).opacity(0.14)
      : Color(red: 0.16, green: 0.22, blue: 0.31).opacity(0.1)
  }

  // MARK: Helpers

  private func lsTrimmed(_ value: String?) -> String? {
    guard let value else { return nil }
    let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }

  private func lsDisplayStopName(_ state: BusArrivalAttributes.ContentState) -> String {
    lsTrimmed(state.displayStopName) ?? "背景乘車提醒"
  }

  private func lsEtaColor(_ state: BusArrivalAttributes.ContentState) -> Color {
    if lsTrimmed(state.etaMessage) != nil { return Color(red: 0.0, green: 0.7, blue: 0.65) }
    guard let sec = state.etaSeconds else { return Color(white: 0.5) }
    if sec <= 0 { return Color(red: 0.9, green: 0.22, blue: 0.21) }
    if sec < 60  { return Color(red: 0.9, green: 0.3, blue: 0.25) }
    if sec < 180 { return Color(red: 0.94, green: 0.42, blue: 0.0) }
    return Color(red: 0.0, green: 0.74, blue: 0.83)
  }

  // MARK: Sub-views

  @ViewBuilder
  private func lsRouteBadge(_ name: String) -> some View {
    Text(name)
      .font(.system(size: 14, weight: .heavy, design: .rounded))
      .foregroundStyle(Color.white)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(
            LinearGradient(
              colors: [Color(red: 0.0, green: 0.7, blue: 0.8), Color(red: 0.0, green: 0.55, blue: 0.75)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
      )
  }

  @ViewBuilder
  private func lsModePill(_ label: String) -> some View {
    let accent = lsModePillAccentColor(label)
    HStack(spacing: 5) {
      if let accent {
        Circle()
          .fill(accent)
          .frame(width: 6, height: 6)
      }
      Text(label)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(accent ?? lsPrimaryTextColor.opacity(0.92))
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 3.5)
    .background(
      Capsule(style: .continuous)
        .fill(
          accent?.opacity(colorScheme == .dark ? 0.18 : 0.14)
            ?? lsModePillBackgroundColor
        )
    )
  }

  private func lsModePillAccentColor(_ label: String) -> Color? {
    if label.contains("已上車")
      || label.localizedCaseInsensitiveContains("boarded")
      || label.localizedCaseInsensitiveContains("on board")
    {
      return colorScheme == .dark
        ? Color(red: 0.22, green: 0.84, blue: 0.56)
        : Color(red: 0.05, green: 0.56, blue: 0.34)
    }
    if label.contains("等待")
      || label.contains("尚未")
      || label.localizedCaseInsensitiveContains("waiting")
    {
      return colorScheme == .dark
        ? Color(red: 0.32, green: 0.84, blue: 0.94)
        : Color(red: 0.0, green: 0.5, blue: 0.62)
    }
    return nil
  }

  @ViewBuilder
  private func lsCountdownText(
    _ state: BusArrivalAttributes.ContentState,
    font: Font
  ) -> some View {
    if let msg = lsTrimmed(state.etaMessage) {
      Text(msg)
        .font(font)
    } else if let timerInterval = state.etaTimerInterval {
      Text(
        timerInterval: timerInterval,
        pauseTime: nil,
        countsDown: true,
        showsHours: state.etaShowsHours
      )
      .font(font)
    } else if let sec = state.etaSeconds, sec <= 0 {
      Text("進站中")
        .font(font)
    } else {
      Text("--")
        .font(font)
    }
  }

  @ViewBuilder
  private func lsStopLineView(_ state: BusArrivalAttributes.ContentState) -> some View {
    if !state.lineStopNames.isEmpty {
      let count = state.lineStopNames.count
      let currentIdx = (state.lineCurrentStopIndex.map { $0 >= 0 && $0 < count ? $0 : 0 }) ?? 0
      let highlightIdx = state.lineHighlightedStopIndex.flatMap { $0 >= 0 && $0 < count ? $0 : nil }

      VStack(spacing: 6) {
        HStack(spacing: 0) {
          ForEach(state.lineStopNames.indices, id: \.self) { index in
            lsStopMarker(isCurrent: index == currentIdx, isHighlighted: index == highlightIdx)
              .frame(width: 18)
            if index < count - 1 {
              lsStopConnector(intensity: index < currentIdx ? 0.46 : 0.18)
            }
          }
        }
        HStack(alignment: .top, spacing: 6) {
          ForEach(state.lineStopNames.indices, id: \.self) { index in
            lsStopLabel(
              state.lineStopNames[index],
              isCurrent: index == currentIdx,
              isHighlighted: index == highlightIdx
            )
          }
        }
      }
    } else {
      let prev = lsTrimmed(state.previousStopName)
      let next = lsTrimmed(state.nextStopName)
      let current = lsDisplayStopName(state)

      if prev == nil && next == nil {
        HStack {
          Spacer(minLength: 0)
          lsStopLabel(current, isCurrent: true, isHighlighted: true)
          Spacer(minLength: 0)
        }
      } else {
        VStack(spacing: 6) {
          HStack(spacing: 0) {
            lsStopMarker(isCurrent: false, isHighlighted: false).frame(width: 18)
            lsStopConnector(intensity: 0.4)
            lsStopMarker(isCurrent: true, isHighlighted: true).frame(width: 18)
            lsStopConnector(intensity: 0.22)
            lsStopMarker(isCurrent: false, isHighlighted: false).frame(width: 18)
          }
          HStack(alignment: .center, spacing: 8) {
            lsStopLabel(prev ?? "起點", isCurrent: false, isHighlighted: false)
            lsStopLabel(current, isCurrent: true, isHighlighted: true)
            lsStopLabel(next ?? "終點", isCurrent: false, isHighlighted: false)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func lsStopMarker(isCurrent: Bool, isHighlighted: Bool) -> some View {
    if isCurrent {
      ZStack {
        if isHighlighted {
          Circle()
            .stroke(lsPrimaryTextColor.opacity(0.75), lineWidth: 2)
            .frame(width: 20, height: 20)
        }
        Circle()
          .fill(Color(red: 0.0, green: 0.74, blue: 0.83))
          .frame(width: 16, height: 16)
        Image(systemName: "bus.fill")
          .font(.system(size: 8, weight: .bold))
          .foregroundStyle(.white)
      }
    } else if isHighlighted {
      Circle()
        .strokeBorder(Color(red: 0.0, green: 0.74, blue: 0.83), lineWidth: 2)
        .background(Circle().fill(Color(red: 0.0, green: 0.74, blue: 0.83).opacity(0.18)))
        .frame(width: 12, height: 12)
    } else {
      Circle()
        .fill(lsSecondaryTextColor.opacity(0.45))
        .frame(width: 8, height: 8)
    }
  }

  @ViewBuilder
  private func lsStopConnector(intensity: Double) -> some View {
    let passed = intensity >= 0.4
    Capsule(style: .continuous)
      .fill(
        passed
          ? Color(red: 0.0, green: 0.74, blue: 0.83).opacity(colorScheme == .dark ? 0.72 : 0.65)
          : lsSecondaryTextColor.opacity(max(intensity, 0.12))
      )
      .frame(maxWidth: .infinity)
      .frame(height: passed ? 2.5 : 2)
      .padding(.horizontal, 4)
  }

  @ViewBuilder
  private func lsStopLabel(_ text: String, isCurrent: Bool, isHighlighted: Bool) -> some View {
    let label = lsCompactStopLabel(text)
    let color: Color = isCurrent ? lsPrimaryTextColor : (isHighlighted ? lsHighlightTextColor : lsSecondaryTextColor)
    Text(label)
      .font(.system(
        size: isCurrent ? 10.5 : 9.5,
        weight: isCurrent || isHighlighted ? .semibold : .medium
      ))
      .foregroundStyle(color)
      .lineLimit(2)
      .minimumScaleFactor(0.7)
      .lineSpacing(-1)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, minHeight: 20, alignment: .top)
  }

  private func lsCompactStopLabel(_ text: String) -> String {
    let trimmed = lsTrimmed(text) ?? text
    let separators = ["(", "（", " ", "/", "／", "-", "－"]
    var candidate = trimmed
    for sep in separators {
      if let range = candidate.range(of: sep) {
        candidate = String(candidate[..<range.lowerBound])
        break
      }
    }
    return candidate.count <= 4 ? candidate : String(candidate.prefix(4)) + "…"
  }
}

private struct BusProgressBarView: View {
  let state: BusArrivalAttributes.ContentState
  let isDark: Bool

  private var isBoarded: Bool {
    guard let label = state.modeLabel else { return false }
    return label.contains("已上車")
      || label.localizedCaseInsensitiveContains("boarded")
      || label.localizedCaseInsensitiveContains("on board")
  }

  private var remainingStops: Int? {
    if let total = state.progressTotal, total > 0,
      let value = state.progressValue, value > 0
    {
      return max(total - min(value, total), 0)
    }
    if let current = state.lineCurrentStopIndex,
      let target = state.lineHighlightedStopIndex,
      !state.lineStopNames.isEmpty
    {
      return max(target - current, 0)
    }
    return nil
  }

  private var isArriving: Bool {
    if let message = state.etaMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
      !message.isEmpty,
      message.contains("進站") || message.contains("即將") || message.contains("到站")
    {
      return true
    }
    if let eta = state.etaSeconds, eta <= 60 {
      return true
    }
    if let remaining = remainingStops, remaining == 0 {
      return true
    }
    return false
  }

  private var progressFraction: Double {
    if isArriving {
      return 0.96
    }
    if let total = state.progressTotal, total > 0,
      let value = state.progressValue
    {
      let clamped = min(max(value, 0), total)
      return min(max(Double(clamped) / Double(total), 0.06), 0.96)
    }
    if !state.lineStopNames.isEmpty, let current = state.lineCurrentStopIndex {
      let denom = max(state.lineStopNames.count - 1, 1)
      let clamped = min(max(current, 0), denom)
      return min(max(Double(clamped) / Double(denom), 0.08), 0.96)
    }
    return 0.12
  }

  private var accentStartColor: Color {
    if isArriving {
      return Color(red: 1.0, green: 0.56, blue: 0.16)
    }
    if isBoarded {
      return Color(red: 0.06, green: 0.72, blue: 0.51)
    }
    return Color(red: 0.0, green: 0.68, blue: 0.82)
  }

  private var accentEndColor: Color {
    if isArriving {
      return Color(red: 1.0, green: 0.42, blue: 0.12)
    }
    if isBoarded {
      return Color(red: 0.22, green: 0.85, blue: 0.60)
    }
    return Color(red: 0.18, green: 0.84, blue: 0.94)
  }

  private var trackBackgroundColor: Color {
    isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.11)
  }

  private var primaryLabelColor: Color {
    isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.82)
  }

  private var currentBusStopLabel: String? {
    if let idx = state.lineCurrentStopIndex,
      idx >= 0,
      idx < state.lineStopNames.count
    {
      let trimmed = state.lineStopNames[idx].trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        return trimmed
      }
    }
    if let prev = state.previousStopName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !prev.isEmpty
    {
      return prev
    }
    return nil
  }

  private var remainingLabel: String {
    if let remaining = remainingStops {
      if remaining == 0 {
        return isBoarded ? "即將抵達" : "即將進站"
      }
      return "還有 \(remaining) 站"
    }
    if isArriving {
      return isBoarded ? "即將抵達" : "即將進站"
    }
    return state.displayStopName
  }

  var body: some View {
    VStack(spacing: 3) {
      GeometryReader { geo in
        let width = max(geo.size.width, 1)
        let thumbSize: CGFloat = 18
        let thumbRadius = thumbSize / 2
        let usableWidth = max(width - thumbSize, 1)
        let thumbCenterX = thumbRadius + usableWidth * CGFloat(progressFraction)
        let fillWidth = max(thumbRadius, thumbCenterX)

        ZStack(alignment: .leading) {
          Capsule(style: .continuous)
            .fill(trackBackgroundColor)
            .frame(height: 6)

          Capsule(style: .continuous)
            .fill(
              LinearGradient(
                colors: [accentStartColor, accentEndColor],
                startPoint: .leading,
                endPoint: .trailing
              )
            )
            .frame(width: fillWidth, height: 6)

          Circle()
            .fill(isDark ? Color(red: 0.08, green: 0.11, blue: 0.16) : Color.white)
            .overlay(
              Circle()
                .strokeBorder(accentEndColor, lineWidth: 2)
            )
            .frame(width: 10, height: 10)
            .position(x: width - 5, y: 9)

          ZStack {
            Circle()
              .fill(accentEndColor)
              .overlay(
                Circle()
                  .strokeBorder(
                    isDark ? Color.white.opacity(0.92) : Color.white,
                    lineWidth: 1.5
                  )
              )
              .frame(width: thumbSize, height: thumbSize)
            Image(systemName: "bus.fill")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(.white)
          }
          .position(x: thumbCenterX, y: 9)
        }
      }
      .frame(height: 18)

      HStack(spacing: 8) {
        if let busStop = currentBusStopLabel {
          HStack(spacing: 4) {
            Image(systemName: "bus.fill")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(accentEndColor)
            Text(busStop)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(primaryLabelColor)
              .lineLimit(1)
              .truncationMode(.tail)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          Spacer(minLength: 0)
        }

        Text(remainingLabel)
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(accentEndColor)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .layoutPriority(1)
      }
    }
  }
}

private enum ActivitySurface {
  case dynamicIsland
  case lockScreen
}

private enum CountdownStyle {
  case compact
  case minimal
  case expanded
}

private struct StopLineData {
  let stopNames: [String]
  let currentStopIndex: Int
  let highlightedStopIndex: Int?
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
