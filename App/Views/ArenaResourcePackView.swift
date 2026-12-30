import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let arenaResourcePack = UTType(exportedAs: "com.kriswu.arena-resource-pack", conformingTo: .data)
}

struct ArenaResourcePackView: View {
    let onClose: () -> Void
    var onSelectHero: ((ArenaSourceHero) -> Void)?
    var onProjectHeroes: (() -> Void)?
    @ObservedObject private var store = ArenaResourcePackStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var page = Page.heroes
    @State private var picking = false
    @State private var selectedMap: ArenaResourcePackManifest.Map?
    @State private var importError: String?
    @State private var installedSize: String?
    @AppStorage("arena.mixProjectHeroes") private var mixProjectHeroes = true
    private enum Page: String, CaseIterable { case heroes = "英雄资源", maps = "地图布局", themes = "大厅主题", music = "音乐" }

    private var stackControls: Bool {
        typeSize.isAccessibilitySize || (widthClass == .compact && heightClass != .compact)
    }

    private var pagePicker: some View {
        Picker("资源类别", selection: $page) {
            ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    var body: some View {
        ArenaMenuScreen(title: "原版资源", onClose: onClose) {
            VStack(alignment: .leading, spacing: 10) {
                let layout = stackControls ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    if let manifest = store.manifest {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(installedSize.map { "已安装 · " + $0 } ?? "已安装", systemImage: "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(.mint)
                                .accessibilityIdentifier("arena.resources.size")
                            Text("\(manifest.heroes.count) 位英雄 · \(manifest.maps.count) 个布局 · \(manifest.music.count) 首音乐")
                                .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                            Text("当前可本地对战：原资源 \(ArenaImportedCombatAssets.shared.playable.count) 位 + 项目 \(Brawler.allCases.count) 位")
                                .font(.caption2).foregroundStyle(.green)
                        }
                    } else if store.hasBundledPack {
                        Text(store.error == nil ? "正在自动准备内置资源…" : "内置资源暂未加载完成")
                            .font(.subheadline)
                    } else {
                        Text("此版本尚未包含内置的原版资源。")
                            .font(.subheadline)
                    }
                    if !stackControls { Spacer() }
                    if let onProjectHeroes {
                        Button("项目英雄", action: onProjectHeroes).buttonStyle(ArenaMenuButtonStyle())
                    }
                    if store.hasBundledPack, store.error != nil {
                        Button("重新加载") {
                            Task { await store.loadBundledPackIfNeeded() }
                        }.buttonStyle(ArenaMenuButtonStyle()).disabled(store.preparingResources)
                    }
                    Menu("更多") {
                        Button("从文件导入其他资源包") { picking = true }
                    }.buttonStyle(ArenaMenuButtonStyle()).disabled(store.preparingResources)
                }
                if store.preparingResources {
                    VStack(alignment: .leading, spacing: 4) {
                        let ratio = store.progress.isFinite ? max(0, min(1, store.progress)) : 0
                        let percent = Int(ratio * 100)
                        ProgressView(value: store.importing ? ratio : nil).tint(.cyan)
                            .accessibilityLabel(store.importing ? "正在导入资源" : "正在校验内置资源")
                            .accessibilityValue(store.importing ? "\(percent)%" : "请稍候")
                        Text(store.importing ? "正在准备资源 · \(percent)%" : "正在检查内置资源…")
                            .font(.body.monospacedDigit()).foregroundStyle(.white.opacity(0.86))
                    }
                }
                if let error = importError ?? store.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.yellow)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("你可以重试或从文件重新选择资源包。战绩和存档单独保留。")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    Button("重新选择文件") { picking = true }
                        .buttonStyle(ArenaMenuButtonStyle()).disabled(store.preparingResources)
                }
                if let error = store.lobbySceneError {
                    layout {
                        Text(error).font(.caption).foregroundStyle(.orange)
                        Button("重新加载大厅动画") { store.retryLobbyScene() }
                            .buttonStyle(ArenaMenuButtonStyle())
                    }
                }
                if let manifest = store.manifest {
                    if page == .heroes {
                        Toggle("本地对战加入项目英雄（混合队友和对手）", isOn: $mixProjectHeroes)
                            .font(.caption).tint(.cyan)
                    }
                    if stackControls { pagePicker.pickerStyle(.menu) }
                    else { pagePicker.pickerStyle(.segmented) }
                    Group {
                        switch page {
                        case .heroes: heroes(manifest)
                        case .maps: maps(manifest)
                        case .themes: themes(manifest)
                        case .music: music(manifest)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: store.hasBundledPack ? "shippingbox.fill" : "arrow.down.app")
                            .font(.system(size: 34))
                        Text(store.hasBundledPack
                             ? "大厅、英雄、地图和音乐已随 App 提供，首次进入时会自动准备，无需选择文件。"
                             : "更新到含内置资源的版本后，大厅、英雄、地图和音乐会自动加载。")
                            .multilineTextAlignment(.center)
                    }.frame(maxWidth: 460)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.white.opacity(0.75)).font(.subheadline)
                    Spacer()
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.arenaResourcePack, .data], allowsMultipleSelection: false) { result in
            do {
                if let url = try result.get().first {
                    importError = nil
                    Task { await store.install(from: url) }
                }
            } catch let error as CocoaError where error.code == .userCancelled {
                importError = nil
            } catch { importError = "无法读取所选文件，请检查文件位置和访问权限。" }
        }
        .task(id: store.contentRevision) {
            guard let manifest = store.manifest else { installedSize = nil; return }
            let bytes = manifest.files.reduce(Int64(0)) { $0 + Int64($1.bytes) }
            installedSize = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
        .task {
            await store.loadBundledPackIfNeeded()
            chooseFirstHero()
        }
        .onChange(of: store.manifest?.id) { _ in chooseFirstHero() }
        .sheet(item: $selectedMap) { map in ArenaResourceMapView(map: map) }
    }

    private func chooseFirstHero() {
        guard store.selectedHero == nil, let heroes = store.manifest?.heroes,
              let first = heroes.first(where: { $0.id == ArenaImportedCombatAssets.shared.playable.first?.id })
                ?? heroes.first(where: { $0.faceComposed && $0.modelFile != nil }) ?? heroes.first(where: { $0.modelFile != nil }) else { return }
        store.selectHero(id: first.id)
    }

    private var useHeroMenu: Bool { stackControls || heightClass == .compact }

    private func heroStatus(_ hero: ArenaResourcePackManifest.Hero, playable: Set<String>) -> String {
        guard hero.modelFile != nil else { return "暂无模型" }
        return playable.contains(hero.id) ? "可对战" : "仅预览"
    }

    @ViewBuilder private func heroSelector(_ manifest: ArenaResourcePackManifest) -> some View {
        let playable = Set(ArenaImportedCombatAssets.shared.playable.map(\.id))
        let ordered = manifest.heroes.sorted {
            if playable.contains($0.id) != playable.contains($1.id) { return playable.contains($0.id) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if useHeroMenu {
            Menu {
                ForEach(ordered) { hero in
                    Button { store.selectHero(id: hero.id) } label: {
                        Text("\(hero.name) · \(heroStatus(hero, playable: playable))")
                    }.disabled(hero.modelFile == nil)
                        .accessibilityAddTraits(hero.id == store.selectedHeroID ? .isSelected : [])
                }
            } label: {
                Label("切换英雄", systemImage: "person.2.fill").padding(.horizontal, 12)
            }.buttonStyle(ArenaMenuButtonStyle())
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(ordered) { hero in
                        Button { store.selectHero(id: hero.id) } label: {
                            HStack {
                                Text(hero.name).multilineTextAlignment(.leading)
                                Spacer()
                                if playable.contains(hero.id) { Image(systemName: "play.circle.fill").foregroundStyle(.green) }
                                if hero.id == store.selectedHeroID { Image(systemName: "checkmark") }
                            }.padding(9).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(ArenaMenuButtonStyle()).disabled(hero.modelFile == nil)
                            .accessibilityAddTraits(hero.id == store.selectedHeroID ? .isSelected : [])
                            .accessibilityValue(heroStatus(hero, playable: playable))
                    }
                }
            }
            .frame(width: 180, height: 420)
        }
    }

    private func heroes(_ manifest: ArenaResourcePackManifest) -> some View {
        let layout = useHeroMenu ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            heroSelector(manifest)
            if let hero = store.selectedHero, let file = hero.modelFile, let url = store.url(for: file) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(hero.name).font(.title3.bold())
                    ArenaImportedHeroView(url: url, name: hero.name, idleAnimation: hero.idleAnimation,
                                          heroID: hero.id,
                                          live: !picking && !store.importing)
                        .frame(maxWidth: .infinity).frame(height: heightClass == .compact ? 150 : 240)
                    Text("左右拖动查看").font(.caption)
                    if let profile = ArenaImportedCombatAssets.shared.hero(id: hero.id), profile.canPlay {
                        Text("生命 \(profile.health) · 移速 \(profile.speed, specifier: "%.2f") · 弹药 \(profile.weapon?.ammoCapacity ?? 0)")
                            .font(.caption)
                        if profile.compatibilityPolicy.contains("host-pattern9-seeded-cone") {
                            Text("技能散射采用本地兼容算法，尚未验证与原客户端逐帧一致。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-self-shield60") {
                            Text("护盾采用本地 60% 减伤兼容规则，原客户端的精确减伤数值尚待核实。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-damage-taken-permille-health") {
                            Text("受伤积累大招采用按基础生命值计算的本地兼容规则，尚未验证原客户端精确公式。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-poco-ally-heal5pct-and-super") {
                            Text("辅助治疗采用本地兼容规则：普攻击中队友回复基础生命比例，大招回复队友和自己；精确数值仍需原客户端比对。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-mortis-dash90pct-after6s") {
                            Text("蓄力长冲刺采用本地兼容规则：6 秒不使用普攻后冲刺距离增加 90%；并非已验证的原客户端计时公式。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-brock-caster-tracked-impact") {
                            Text("连续火箭的大招落点会跟随施法者位移；采用可测试的本地预测规则，尚非原客户端精确轨迹。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-sandy-ally-smoke-nine-seconds") {
                            Text("沙迪的普攻按三发扇形散射，大招生成持续 9 秒的队友隐蔽区域；属于本地兼容玩法，尚待原客户端对照。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-tara-pull-and-delayed-blast700ms") {
                            Text("塔拉大招会吸引敌人，0.7 秒后在中心爆炸并破坏障碍；吸引速度为本地兼容参数，尚未验证原客户端数值。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-gale-lateral-line-and-forward-knockback") {
                            Text("盖尔普攻与大招按并排弹道发射，大招能击退敌人；弹道间距及击退方式为本地兼容规则。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if profile.compatibilityPolicy.contains("host-bull-release-and-press-to-cancel-charge") {
                            Text("公牛大招冲锋可在松开后再次点击大招键提前停止，并触发减速区域；操作规则是本地兼容方案。")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        Button("选择\(hero.name)对战") {
                            store.selectCombatHero(id: hero.id)
                            if let onSelectHero { onSelectHero(profile) } else { onClose() }
                        }.buttonStyle(ArenaMenuButtonStyle())
                    } else {
                        Text("模型与动作可查看；特殊技能规则仍在适配，暂未开放对战。")
                            .font(.caption).foregroundStyle(.orange)
                        if let profile = ArenaImportedCombatAssets.shared.hero(id: hero.id) {
                            if profile.compatibilityPolicy.contains("host-self-shield60") {
                                Text("持续护盾已有本地减伤兼容实现；受击充能等剩余规则未适配，仍不可对战。")
                                    .font(.caption2).foregroundStyle(.cyan)
                            }
                            let remaining = profile.unsupportedReasons + profile.unavailableCapabilities.map { "缺少能力：\($0)" }
                            if !remaining.isEmpty {
                                Text("待适配规则 \(remaining.count) 项")
                                    .font(.caption2.bold()).foregroundStyle(.orange)
                                ForEach(Array(remaining.prefix(3)), id: \.self) { reason in
                                    Text("• \(reason)").font(.caption2)
                                        .foregroundStyle(.white.opacity(0.7))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    ForEach(hero.notes, id: \.self) { note in
                        Text(note).font(.caption2).foregroundStyle(.white.opacity(0.75))
                    }
                }
            } else {
                Text("选择一个有模型的角色").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func maps(_ manifest: ArenaResourcePackManifest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("已适配的地图可在大厅的地图选择中进入对战；这里同时保留所有已读取的原始布局。")
                .font(.caption).foregroundStyle(.orange)
            LazyVGrid(columns: [GridItem(typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 200))], spacing: 10) {
                ForEach(manifest.maps) { map in
                    Button { selectedMap = map } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(map.title).font(.headline)
                            Text("\(map.width) × \(map.height) · 查看布局").font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 62, alignment: .leading).padding(10)
                    }.buttonStyle(ArenaMenuButtonStyle())
                }
            }
        }
    }

    private func themes(_ manifest: ArenaResourcePackManifest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("在大厅使用原版背景和音乐", isOn: Binding(get: { store.enabled }, set: { store.setEnabled($0) }))
            Text(manifest.themes.contains(where: { $0.sceneFile != nil })
                 ? "选择后用于大厅，背景随原资源的动画时间轴播放。"
                 : "当前资源包提供静态背景；大厅按钮操作当前 App 的实际功能。")
                .font(.caption).foregroundStyle(.white.opacity(0.8))
            LazyVGrid(columns: [GridItem(typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 180))], spacing: 12) {
                ForEach(manifest.themes) { theme in
                    Button { store.selectTheme(id: theme.id) } label: {
                        VStack(spacing: 8) {
                            if let url = store.url(for: theme.backgroundFile), let image = UIImage(contentsOfFile: url.path) {
                                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 110)
                            }
                            Label(theme.title, systemImage: store.currentTheme?.id == theme.id ? "checkmark.circle.fill" : "circle")
                                .font(.subheadline)
                        }.padding(8).frame(maxWidth: .infinity)
                    }.buttonStyle(ArenaMenuButtonStyle())
                        .accessibilityAddTraits(store.currentTheme?.id == theme.id ? .isSelected : [])
                }
            }
        }
    }

    private func music(_ manifest: ArenaResourcePackManifest) -> some View {
        let selectedTrackID = store.music(for: "lobby")?.track.id
        return LazyVStack(alignment: .leading, spacing: 8) {
            Text("选择后立即用于大厅，音量和静音沿用现有声音设置。")
                .font(.caption).foregroundStyle(.white.opacity(0.8))
            Button("跟随大厅主题") { store.selectLobbyMusic(id: nil) }.buttonStyle(ArenaMenuButtonStyle())
            ForEach(manifest.music) { track in
                Button { store.setEnabled(true); store.selectLobbyMusic(id: track.id) } label: {
                    HStack {
                        Image(systemName: selectedTrackID == track.id ? "speaker.wave.2.fill" : "music.note")
                        Text(track.title).multilineTextAlignment(.leading)
                        Spacer()
                        if !stackControls { Text("用于大厅").font(.caption) }
                    }.padding(10).frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(ArenaMenuButtonStyle())
                    .accessibilityAddTraits(selectedTrackID == track.id ? .isSelected : [])
            }
        }
    }
}

private struct ArenaResourceMapView: View {
    let map: ArenaResourcePackManifest.Map
    @Environment(\.dismiss) private var dismiss
    @State private var layout: ArenaResourceMapLayout?
    @State private var error: String?
    @State private var attempt = 0
    @State private var totals: [Terrain: Int] = [:]

    private enum Terrain: String, CaseIterable, Hashable, Sendable {
        case open = "普通地面", wall = "阻挡移动", bush = "草丛", water = "水域", unknown = "待确认"

        init(_ tile: ArenaResourceMapLayout.Legend?) {
            guard let tile else { self = .unknown; return }
            self = tile.water ? .water : tile.bush ? .bush : tile.blocksMovement ? .wall : .open
        }

        var color: Color {
            switch self {
            case .open: return Color(white: 0.82)
            case .wall: return .brown
            case .bush: return .green
            case .water: return .blue
            case .unknown: return .purple
            }
        }
    }

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                contents
                ScrollView { contents }
            }
            .padding().navigationTitle(map.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .task(id: attempt) {
            self.error = nil
            do {
                guard let url = ArenaResourcePackStore.shared.url(for: map.layoutFile) else { throw CocoaError(.fileNoSuchFile) }
                let width = map.width, height = map.height, id = map.id
                let (value, counts) = try await Task.detached(priority: .userInitiated) {
                    let value = try JSONDecoder().decode(ArenaResourceMapLayout.self, from: Data(contentsOf: url))
                    try value.validate(width: width, height: height)
                    guard value.id == id else { throw ArenaResourcePackManifest.ValidationError.invalid("地图标识不匹配") }
                    var counts: [Terrain: Int] = [:]
                    for row in value.rows {
                        for symbol in row {
                            counts[Terrain(value.legend[String(symbol)]), default: 0] += 1
                        }
                    }
                    return (value, counts)
                }.value
                guard !Task.isCancelled else { return }
                totals = counts
                layout = value
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "无法读取地图布局，请重试或重新导入完整的资源包。"
            }
        }
    }

    private var contents: some View {
        VStack(spacing: 12) {
            if let layout {
                Canvas { context, size in
                    let cell = min(size.width / CGFloat(map.width), size.height / CGFloat(map.height))
                    let origin = CGPoint(x: (size.width - cell * CGFloat(map.width)) / 2, y: (size.height - cell * CGFloat(map.height)) / 2)
                    for (y, row) in layout.rows.enumerated() {
                        for (x, symbol) in row.enumerated() {
                            let color = Terrain(layout.legend[String(symbol)]).color
                            let rect = CGRect(x: origin.x + CGFloat(x) * cell, y: origin.y + CGFloat(y) * cell, width: cell + 0.2, height: cell + 0.2)
                            context.fill(Path(rect), with: .color(color))
                        }
                    }
                }
                .aspectRatio(CGFloat(map.width) / CGFloat(map.height), contentMode: .fit)
                .frame(minHeight: 150)
                .accessibilityLabel("地图布局，\(map.width) 列，\(map.height) 行")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], spacing: 10) {
                    ForEach(Terrain.allCases, id: \.self) { terrain in
                        if let count = totals[terrain] {
                            HStack(spacing: 6) {
                                Circle().fill(terrain.color).frame(width: 12, height: 12)
                                    .accessibilityHidden(true)
                                Text("\(terrain.rawValue) \(count) 格")
                                    .font(.subheadline).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if map.unresolvedCells > 0 {
                    Text("布局预览 · \(map.unresolvedCells) 格规则待确认")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            } else if let error {
                AppErrorBannerCard(message: error)
                Button("重新读取地图") { attempt += 1 }
                    .buttonStyle(.bordered)
            } else {
                ProgressView("正在读取布局…")
            }
        }
    }
}
