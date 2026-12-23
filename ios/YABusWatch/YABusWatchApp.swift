import SwiftUI

@main
struct YABusWatchApp: App {
  @StateObject private var model = WatchAppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(model)
        .onOpenURL { model.open($0) }
    }
    .onChange(of: scenePhase) { _, phase in
      // Hand the latest arrivals to the watch face when the app is left.
      if phase == .background { model.reloadWidgets() }
    }
  }
}
