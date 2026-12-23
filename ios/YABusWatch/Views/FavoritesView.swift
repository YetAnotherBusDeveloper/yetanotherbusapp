import SwiftUI

/// The first screen: one card per favorite with its arrival time.
struct FavoritesView: View {
  @EnvironmentObject private var model: WatchAppModel
  @State private var showsGroups = false
  @State private var failed = false

  var body: some View {
    Group {
      if let group = model.currentGroup {
        list(group)
      } else {
        empty
      }
    }
    .navigationTitle {
      Text(model.groups.count > 1 ? "" : model.currentGroup?.name ?? "最愛")
        .foregroundStyle(WatchTheme.accent)
    }
    .toolbar {
      if model.groups.count > 1, model.tab == .favorites {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            showsGroups = true
          } label: {
            HStack(spacing: 3) {
              Text(model.currentGroup?.name ?? "").font(.headline).lineLimit(1)
              Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .foregroundStyle(WatchTheme.accent)
          }
          .accessibilityHint("切換群組")
        }
      }
    }
    .sheet(isPresented: $showsGroups) { GroupPicker() }
  }

  private func list(_ group: WatchFavoriteGroup) -> some View {
    let visible = model.tab == .favorites && model.path.isEmpty && !showsGroups
    return ScrollView {
      LazyVStack(spacing: 5) {
        if failed { StaleNote(updatedAt: model.updatedAt) }
        ForEach(group.items) { favorite in
          NavigationLink(value: WatchDestination(favorite)) {
            FavoriteCard(favorite: favorite, arrival: model.arrivals[favorite.id])
          }
          .buttonStyle(.plain)
        }
      }
    }
    .liveRefresh(id: group, enabled: visible) {
      try await model.refresh(group.items)
    } onResult: { error in
      failed = error != nil
    }
  }

  private var empty: some View {
    ScrollView {
      VStack(spacing: 6) {
        StatusView(icon: "star.fill", title: "還沒有最愛", detail: "不需要 iPhone，直接在手錶加入")
        Button("尋找附近站牌") { model.tab = .nearby }
          .buttonStyle(.borderedProminent)
          .tint(WatchTheme.brand)
        Button("搜尋路線") { model.tab = .search }
      }
    }
  }
}

/// Shown when a refresh fails, so old times are never mistaken for live ones.
struct StaleNote: View {
  var updatedAt: Date?

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: "wifi.exclamationmark")
      if let updatedAt {
        Text("無法更新，資料為 \(updatedAt, format: .dateTime.hour().minute())")
      } else {
        Text("無法連線，重試中")
      }
    }
    .font(.caption2)
    .foregroundStyle(.orange)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.leading, 6)
  }
}

private struct FavoriteCard: View {
  var favorite: WatchFavorite
  var arrival: WatchArrival?

  var body: some View {
    HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: 0) {
        Text(favorite.title).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
        Text(subtitle).font(.footnote).lineLimit(1)
        if let detail {
          Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      if favorite.kind == .route {
        Image(systemName: "chevron.right").foregroundStyle(.secondary)
      } else {
        ETABadge(eta: arrival?.eta)
      }
    }
    .padding(.vertical, 8)
    .padding(.leading, 12)
    .padding(.trailing, 8)
    .frame(minHeight: 60)
    .background(WatchTheme.card, in: RoundedRectangle(cornerRadius: 17))
    .contentShape(RoundedRectangle(cornerRadius: 17))
    .accessibilityElement(children: .combine)
  }

  private var subtitle: String {
    switch favorite.kind {
    case .boarding: return favorite.stopName ?? "站牌 \(favorite.stopId)"
    case .route: return favorite.routeDescription ?? WatchCity.name(for: favorite.provider)
    case .station: return arrival?.routeName.map { "整站 · \($0)" } ?? "整站所有路線"
    }
  }

  private var detail: String? {
    guard favorite.kind != .route else { return nil }
    return (arrival?.direction ?? favorite.routeDescription).map { "往 \($0)" }
  }
}

private struct GroupPicker: View {
  @EnvironmentObject private var model: WatchAppModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    List(model.groups) { group in
      Button {
        model.select(group: group.name)
        dismiss()
      } label: {
        HStack {
          VStack(alignment: .leading) {
            Text(group.name)
            Text("\(group.items.count) 個最愛").font(.footnote).foregroundStyle(.secondary)
          }
          Spacer()
          if group.name == model.currentGroup?.name {
            Image(systemName: "checkmark").foregroundStyle(WatchTheme.accent)
          }
        }
      }
    }
  }
}
