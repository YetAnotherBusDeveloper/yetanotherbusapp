import SwiftUI

private struct LiveRefresh<ID: Hashable>: ViewModifier {
  private struct Trigger: Hashable {
    var id: ID
    var active: Bool
  }

  let id: ID
  let enabled: Bool
  let action: () async throws -> Void
  let onResult: (Error?) -> Void
  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    // Runs only while the screen is on: lowering the wrist cancels the task,
    // raising it starts a new one with an immediate refresh.
    let active = enabled && scenePhase == .active
    content.task(id: Trigger(id: id, active: active)) {
      guard active else { return }
      var pace = RefreshPace()
      while !Task.isCancelled {
        let started = Date()
        var failure: Error?
        do { try await action() } catch { failure = error }
        if Task.isCancelled { return }
        onResult(failure)
        let wait = pace.delay(after: failure, took: Date().timeIntervalSince(started))
        try? await Task.sleep(for: .seconds(wait))
      }
    }
  }
}

extension View {
  func liveRefresh<ID: Hashable>(
    id: ID, enabled: Bool = true, _ action: @escaping () async throws -> Void,
    onResult: @escaping (Error?) -> Void
  ) -> some View {
    modifier(LiveRefresh(id: id, enabled: enabled, action: action, onResult: onResult))
  }
}
