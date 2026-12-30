import SwiftUI

struct StarExpeditionDailyCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var store = StarRailStore.shared
    let date: Date
    var open: (StarRail.Expedition) -> Void
    var body: some View {
        let route = StarRail.Expedition.daily(at: date)
        Button { open(route) } label: {
            VStack(alignment: .leading, spacing: 12) {
                StarAdaptiveRow {
                    Label("今日挑战 · 分岔远征", systemImage: "point.topleft.down.to.point.bottomright.curvepath").font(.subheadline.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(route.code).font(.caption.monospaced()).foregroundStyle(TileTheme.gold)
                }
                HStack(spacing: 14) {
                    if !typeSize.isAccessibilitySize { RailBrandMark(side: 52).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(route.stage.title).font(.title3.bold())
                        Text("近岔 1 能量 · 远岔 2 能量 · 自选路线").font(.caption).foregroundStyle(.white.opacity(0.7))
                        if let best = store.expeditions.record(for: route) { TileStars(count: best.stars) }
                    }
                    Spacer(minLength: 0); Image(systemName: "arrow.up.right")
                }
                Text("36 条同盘航线轮换 · 北京时间 00:00 更新")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
            .padding(18).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(TileTheme.mint.opacity(0.3)))
        }.buttonStyle(.plain).accessibilityIdentifier("expeditions.daily")
    }
}

struct StarExpeditionHomeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = StarRailStore.shared
    @State private var play: StarRailPlay?
    @State private var replay: StarRailPlay?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("完成 \(store.expeditions.best.count) / 36 条航线").font(.system(.title2, design: .rounded).bold())
                            Label("\(store.expeditions.totalStars) 星章", systemImage: "star.fill")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(TileTheme.gold)
                        }
                        Spacer(); RailBrandMark(side: 48).accessibilityHidden(true)
                    }
                    ProgressView(value: Double(store.expeditions.best.count), total: 36).tint(TileTheme.mint)
                        .accessibilityLabel("远征进度")
                    if let notice = store.notice {
                        Label(notice, systemImage: "externaldrive.badge.exclamationmark")
                            .font(.callout).foregroundStyle(TileTheme.gold)
                    }
                    Text("近岔和返航各耗 1 点能量，远岔耗 2 点。换岔前须先返回起点。")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    Button("继续远征 · \(store.expeditions.next.code)") { open(store.expeditions.next) }
                        .buttonStyle(TilePrimaryButton()).accessibilityIdentifier("expeditions.continue")
                    ForEach(0..<6, id: \.self) { template in
                        let routes = StarRail.Expedition.all.filter { $0.template == template }
                        VStack(alignment: .leading, spacing: 12) {
                            if let first = routes.first {
                                Text(first.stage.title.components(separatedBy: " · ").first ?? first.stage.title)
                                    .font(.title3.bold()).foregroundStyle(TileTheme.mint)
                                    .accessibilityAddTraits(.isHeader)
                                Text(first.stage.lesson).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                            }
                            ForEach(routes) { route in row(route) }
                        }.padding(.top, 6)
                    }
                }.padding(20).frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .background(RailSkyBackdrop(theme: store.sky).ignoresSafeArea())
            .navigationTitle("分岔远征").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() }.accessibilityIdentifier("expeditions.close") } }
            .fullScreenCover(item: $play) { StarRailBoardView(game: $0.game) }
            .sheet(item: $replay) { StarRailReplayView(game: $0.game, back: store.cardBack, sky: store.sky) }
        }.preferredColorScheme(.dark).foregroundStyle(.white)
    }
    private func row(_ route: StarRail.Expedition) -> some View {
        let best = store.expeditions.record(for: route)
        let resumed = !(store.expeditions.runs[route.id]?.actions.isEmpty ?? true)
        return StarAdaptiveRow {
            Button { open(route) } label: {
                StarAdaptiveRow(spacing: 14) {
                    Text(String(format: "%02d", route.id)).font(.system(.title2, design: .rounded).bold()).foregroundStyle(TileTheme.mint)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(route.code).font(.subheadline.monospaced().bold())
                        TileStars(count: best?.stars ?? 0)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(resumed ? "继续" : "出发").font(.subheadline.bold())
                }.padding(14).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("expeditions.route.\(route.id)")
            if let best {
                Button { replay = StarRailPlay(game: best) } label: {
                    Image(systemName: "play.rectangle").frame(minWidth: 44, minHeight: 48)
                        .padding(.horizontal, 8).contentShape(Rectangle())
                }
                    .accessibilityLabel("回看第 \(route.id) 条最佳航线").accessibilityIdentifier("expeditions.best.\(route.id)")
            }
        }.background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
    }
    private func open(_ route: StarRail.Expedition) { play = StarRailPlay(game: store.expeditions.game(for: route)) }
}
