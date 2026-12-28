import SwiftUI

/// Number pad for route numbers, with the system field for stop names.
struct SearchView: View {
  @EnvironmentObject private var model: WatchAppModel
  @State private var query = ""
  @State private var showsPrefixes = false

  private let prefixes = ["紅", "藍", "綠", "棕", "橘", "黃", "小", "F", "市民", "幹線"]

  var body: some View {
    GeometryReader { proxy in
      let height = max(24, (proxy.size.height - 34 - 4 * 4) / 4)
      VStack(spacing: 4) {
        HStack(spacing: 4) {
          // A `TextField` draws the system's taller box over the keys below.
          TextFieldLink(prompt: Text("路線或站牌")) {
            Text(query.isEmpty ? "路線或站牌" : query)
              .foregroundStyle(query.isEmpty ? .secondary : .primary)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 12)
              .frame(height: 34)
              .background(WatchTheme.card, in: Capsule())
          } onSubmit: { text in
            query = text
            search()
          }
          .buttonStyle(.plain)
          Button(action: search) {
            Image(systemName: "magnifyingglass")
              .frame(width: 38, height: 34)
              .background(WatchTheme.brand, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(query.trimmedOrNil == nil)
          .accessibilityLabel("搜尋")
        }
        // Clear of the page dots.
        .padding(.trailing, 10)
        ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { keys in
          HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
              KeyButton(height: height) { query += key } label: { Text(key) }
            }
          }
        }
        HStack(spacing: 4) {
          KeyButton(height: height) { showsPrefixes = true } label: { Text("紅藍").font(.footnote) }
            .accessibilityLabel("路線字首")
          KeyButton(height: height) { query += "0" } label: { Text("0") }
          KeyButton(height: height) { _ = query.popLast() } label: {
            Image(systemName: "delete.left")
          }
          .accessibilityLabel("刪除")
        }
      }
    }
    // The pad needs the height; the margin keeps it off the rounded corners.
    .padding(.bottom, 18)
    .ignoresSafeArea(.container, edges: .bottom)
    .navigationTitle { Text("搜尋").foregroundStyle(WatchTheme.accent) }
    .sheet(isPresented: $showsPrefixes) {
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)) {
          ForEach(prefixes, id: \.self) { prefix in
            KeyButton(height: 40) {
              query = prefix + query
              showsPrefixes = false
            } label: {
              Text(prefix)
            }
          }
        }
      }
    }
  }

  private func search() {
    guard let text = query.trimmedOrNil else { return }
    model.path.append(.search(text))
  }
}

private struct KeyButton<Label: View>: View {
  var height: CGFloat
  var action: () -> Void
  @ViewBuilder var label: () -> Label

  var body: some View {
    Button(action: action) {
      label()
        .font(.title3.bold())
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(.white.opacity(0.15), in: .rect(cornerRadius: 11))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

struct SearchResultsView: View {
  @EnvironmentObject private var model: WatchAppModel
  var query: String

  @State private var routes: [WatchRouteResult] = []
  @State private var stops: [WatchStopResult] = []
  @State private var isLoading = true
  @State private var failed = false
  @State private var attempt = 0

  var body: some View {
    Group {
      if isLoading {
        ProgressView()
      } else if failed {
        ScrollView {
          StatusView(icon: "wifi.exclamationmark", title: "搜尋失敗", detail: "請確認網路後再試")
          Button("重試") { attempt += 1 }
        }
      } else if routes.isEmpty, stops.isEmpty {
        StatusView(icon: "magnifyingglass", title: "沒有結果", detail: "找不到「\(query)」")
      } else {
        List {
          if !routes.isEmpty {
            Section("路線") {
              ForEach(routes) { route in
                NavigationLink(value: destination(route)) { row(route) }
              }
            }
          }
          if !stops.isEmpty {
            Section("站牌") {
              ForEach(stops) { stop in
                NavigationLink(value: WatchDestination.stop(stop)) { StopResultRow(stop: stop) }
              }
            }
          }
        }
      }
    }
    .navigationTitle { Text(query).foregroundStyle(WatchTheme.accent) }
    .task(id: attempt) { await load() }
  }

  private func row(_ route: WatchRouteResult) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(route.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
        Spacer(minLength: 4)
        Text(WatchCity.name(for: route.provider)).font(.caption2).foregroundStyle(.secondary)
      }
      Text(route.description).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
    }
  }

  private func destination(_ route: WatchRouteResult) -> WatchDestination {
    .route(
      WatchFavorite(
        kind: .route, provider: route.provider, routeKey: TransitID.routeKey(for: route.id),
        routeId: route.id, routeName: route.name, routeDescription: route.description
      )
    )
  }

  private func load() async {
    // Coming back from a result re-runs the task; keep what is shown.
    guard routes.isEmpty, stops.isEmpty else { return }
    isLoading = true
    failed = false
    // A bare number is a route; stop names are searched for anything else.
    let wantsStops = Int(query) == nil
    do {
      async let foundRoutes = WatchBusAPI.searchRoutes(query)
      async let foundStops = wantsStops ? WatchBusAPI.searchStops(query) : []
      let results = try await (foundRoutes, foundStops)
      let home = Set(model.groups.flatMap(\.items).map(\.provider))
      routes = Self.rank(results.0, query: query, home: home)
      stops = results.1
    } catch {
      if Task.isCancelled { return }
      failed = true
    }
    isLoading = false
  }

  /// The same number exists in many cities: cities the user already has
  /// favorites in come first, then exact names, then the server's order.
  static func rank(
    _ results: [WatchRouteResult], query: String, home: Set<String>
  ) -> [WatchRouteResult] {
    func score(_ route: WatchRouteResult) -> Int {
      (home.contains(route.provider) ? 0 : 2) + (route.name == query ? 0 : 1)
    }
    return results.enumerated()
      .sorted { (score($0.element), $0.offset) < (score($1.element), $1.offset) }
      .map(\.element)
  }
}
