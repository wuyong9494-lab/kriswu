import SwiftUI

/// 小游戏里共用的：面对面时别人看到的名字
enum GameProfile {
    private static let key = "games.nickname"

    static var nickname: String {
        get { UserDefaults.standard.string(forKey: key) ?? UserDefaults.standard.string(forKey: "tileGame.nickname") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// 小游戏：沉浸式三合一游戏门面（支持从首页直达或从标签栏进入）
struct GamesHomeView: View {
    var onReturnHome: (() -> Void)? = nil

    /// 勇者乱斗的大厅是全屏横着的
    @State private var showingArena = false
    @State private var showingDuel = false
    #if L12_INTERNAL_PREVIEW
    @State private var showingXuPractice = false
    @State private var xuPracticeOrientationID = UUID()
    #endif
    // Own landscape across the complete fighter flow, not individual child views.
    @State private var duelOrientationID = UUID()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            LazyVStack(spacing: DS.Space.m) {
                hubHeader

                // 旗舰主推：是兄弟就来啃我 3D 动作格斗
                Button {
                    Haptics.tap()
                    ArenaOrientation.hold(duelOrientationID)
                    showingDuel = true
                } label: {
                    featuredDuelCard
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("duel.enter")

                // 多人战术乱斗：勇者乱斗
                Button {
                    Haptics.tap()
                    showingArena = true
                } label: {
                    flagshipGameCard(
                        title: "勇者乱斗",
                        englishTag: "HEROES ARENA · 3V3",
                        subtitle: "13 位英雄实时团战 · 面对面与远程联机",
                        tags: ["3v3 乱斗", "13 位英雄", "面对面 / 远程"],
                        iconImageName: "GameIconBrawl",
                        backgroundImageName: "GameBgBrawl",
                        badgeText: "多人竞技",
                        ctaLabel: "进入",
                        scrimColor: Color(red: 0.14, green: 0.04, blue: 0.06),
                        accent: Color(red: 1.0, green: 0.58, blue: 0.24)
                    )
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("arena.enter")

                // 星际叠层三消：星了个星
                NavigationLink {
                    TileGameHomeView()
                } label: {
                    flagshipGameCard(
                        title: "星了个星",
                        englishTag: "STARFALL TILES · PUZZLE",
                        subtitle: "叠层三消 · 每日挑战与星际分岔远征",
                        tags: ["星际旅程", "每日挑战", "分岔远征"],
                        iconImageName: "GameIconStarfall",
                        backgroundImageName: "GameBgStarfall",
                        badgeText: "星际益智",
                        ctaLabel: "开局",
                        scrimColor: Color(red: 0.05, green: 0.08, blue: 0.18),
                        accent: Color(red: 0.98, green: 0.82, blue: 0.34)
                    )
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("games.tiles")

                #if L12_INTERNAL_PREVIEW
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("内部测试")
                        .font(DS.Font.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    Button {
                        guard !showingDuel && !showingArena && !showingXuPractice else { return }
                        ArenaOrientation.hold(xuPracticeOrientationID)
                        showingXuPractice = true
                    } label: {
                        HStack(spacing: DS.Space.s) {
                            IconBadge(icon: "figure.fencing", color: DS.Palette.vivid[3], size: 36)
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text("徐骁 · 替代练习版").font(DS.Font.headline).foregroundStyle(.primary)
                                Text("示意人物、重建规则；缺少正式资源，仅单机练习")
                                    .font(DS.Font.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(DS.Space.m)
                        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("games.xuxiao.practice.enter")
                }
                .padding(.top, DS.Space.xs)
                #endif
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .appBackground()
        .navigationTitle("小游戏")
        .toolbar {
            if let onReturnHome {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Haptics.tap()
                        onReturnHome()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .semibold))
                            Text("首页")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .accessibilityIdentifier("games.backToHome")
                }
            }
        }
        // RootView owns a custom safe-area tab bar, not a SwiftUI TabView.
        // A navigation push cannot hide it. Keep the entire fighter flow in
        // its own presentation above the app shell, including the lobby.
        .fullScreenCover(isPresented: $showingDuel, onDismiss: {
            ArenaOrientation.release(duelOrientationID)
        }) { DuelHomeView() }
        #if L12_INTERNAL_PREVIEW
        .fullScreenCover(isPresented: $showingXuPractice, onDismiss: {
            ArenaOrientation.release(xuPracticeOrientationID)
        }) { DuelXuXiaoPracticeView() }
        #endif
        .fullScreenCover(isPresented: $showingArena) {
            ArenaHomeView(threeHeroSample: ProcessInfo.processInfo.arguments.contains("-demo") &&
                          UserDefaults.standard.bool(forKey: "arena.captureFlow"))
        }
    }

    // MARK: - 旗舰大厅顶栏

    private var hubHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("ARCADE LOUNGE · 休闲战区")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .kerning(1.3)
                    .foregroundStyle(Color(red: 0.85, green: 0.67, blue: 0.34))
                Text("值班之余 · 随时开局")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Image(systemName: "gamecontroller.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.96, green: 0.78, blue: 0.38))
                Text(GameProfile.nickname.isEmpty ? "支持手柄 / 联机" : GameProfile.nickname)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(DS.Palette.cardSurface, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.35), lineWidth: 1)
            )
        }
        .padding(.horizontal, 2)
    }

    // MARK: - 旗舰主推卡：是兄弟就来啃我

    private var featuredDuelCard: some View {
        let gold = Color(red: 0.98, green: 0.80, blue: 0.40)
        let ice = Color(red: 0.44, green: 0.84, blue: 1.0)
        let heroRoster: [(name: String, title: String, color: Color)] = [
            ("吴庸", "瞬狱杀", Color(red: 0.38, green: 0.82, blue: 1.0)),
            ("徐骁", "铁链战马", Color(red: 0.56, green: 0.86, blue: 0.96)),
            ("孙登", "擎天金箍", Color(red: 0.98, green: 0.78, blue: 0.32)),
            ("刘泉纬", "暗影君威", Color(red: 0.82, green: 0.52, blue: 1.0)),
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image("GameIconKenwo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [gold.opacity(0.90), ice.opacity(0.45)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: Color.black.opacity(0.48), radius: 8, x: 0, y: 4)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("3D 动作格斗 · 暗影武录")
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .kerning(0.8)
                            .foregroundStyle(gold)
                        Text("FLAGSHIP")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(gold, in: Capsule())
                            .foregroundStyle(Color(red: 0.08, green: 0.06, blue: 0.04))
                    }
                    Text("是兄弟就来啃我")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                        .shadow(color: Color.black.opacity(0.45), radius: 4, x: 0, y: 1)
                    Text("暗影二段大招 · 开场战马演出 · 面对面与手柄投屏")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            // 4 位武者铭牌条
            HStack(spacing: 6) {
                ForEach(heroRoster, id: \.name) { hero in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(hero.color)
                            .frame(width: 6, height: 6)
                        Text(hero.name)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.36), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(hero.color.opacity(0.45), lineWidth: 0.8)
                    )
                }
            }

            // 底部特性标签 + 锻金进入按钮
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 8) {
                    Label("60FPS", systemImage: "gauge.with.dots.needle.67percent")
                    Label("手柄 / 投屏", systemImage: "tv")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.88))
                .shadow(color: Color.black.opacity(0.4), radius: 2, x: 0, y: 1)

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Text("开始对决")
                        .font(.caption.weight(.heavy))
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Color(red: 0.08, green: 0.06, blue: 0.03))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    LinearGradient(
                        colors: [Color(red: 1.0, green: 0.86, blue: 0.48), gold],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
                .shadow(color: gold.opacity(0.42), radius: 8, x: 0, y: 3)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 196 : 176, alignment: .leading)
        .background {
            ZStack {
                Image("GameBgKenwo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.05, green: 0.06, blue: 0.13).opacity(0.72), location: 0.0),
                        .init(color: Color(red: 0.05, green: 0.06, blue: 0.13).opacity(0.40), location: 0.56),
                        .init(color: Color.black.opacity(0.16), location: 1.0),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.42)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [gold.opacity(0.72), ice.opacity(0.35), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.3
                )
        )
        .shadow(color: Color(red: 0.06, green: 0.10, blue: 0.28).opacity(0.42), radius: 16, x: 0, y: 8)
    }

    // MARK: - 高级主题背景图 + 独立图标游戏卡片

    private func flagshipGameCard(
        title: String,
        englishTag: String,
        subtitle: String,
        tags: [String],
        iconImageName: String,
        backgroundImageName: String,
        badgeText: String,
        ctaLabel: String,
        scrimColor: Color,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                Image(iconImageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(accent.opacity(0.72), lineWidth: 1.3)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 4)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(englishTag)
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .kerning(0.9)
                        .foregroundStyle(accent)
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .shadow(color: Color.black.opacity(0.45), radius: 3, x: 0, y: 1)
                        Text(badgeText)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.28), in: Capsule())
                            .overlay(Capsule().strokeBorder(accent.opacity(0.55), lineWidth: 0.7))
                            .foregroundStyle(.white)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)

                HStack(spacing: 3) {
                    Text(ctaLabel)
                        .font(.caption.weight(.bold))
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.36), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9))
                .accessibilityHidden(true)
            }

            HStack(spacing: 7) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.38), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                        .foregroundStyle(Color.white.opacity(0.94))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 156 : 136, alignment: .leading)
        .background {
            ZStack {
                Image(backgroundImageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                LinearGradient(
                    stops: [
                        .init(color: scrimColor.opacity(0.76), location: 0.0),
                        .init(color: scrimColor.opacity(0.42), location: 0.56),
                        .init(color: Color.black.opacity(0.16), location: 1.0),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.36)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accent.opacity(0.55), Color.white.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.15
                )
        )
        .shadow(color: scrimColor.opacity(0.42), radius: 13, x: 0, y: 6)
    }
}

// MARK: - 联机房间（各个游戏共用）

/// 开一个联机房间要的：面对面开房间 / 加入，或者远程房间号
struct GameRoomEntry: Identifiable {
    let id = UUID()
    let room: GameRoom
}

/// 和别人玩的几个按钮：面对面开房间、加入，远程输房间号。players：远程几个人（房间号第一位）
struct GameRoomButtons: View {
    let kind: GameKind
    /// 远程可以选几个人
    var remotePlayers: ClosedRange<Int> = 2...2
    var nearbyCapacity = 2
    var onOpen: (GameRoom) -> Void
    @State private var nickname = GameProfile.nickname
    @State private var code = ""
    @State private var players = 2
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            TextField("面对面时别人看到的名字", text: $nickname)
                .onChange(of: nickname) { GameProfile.nickname = $0 }
            Button {
                onOpen(GameRoom(kind: kind, mode: .nearbyHost, name: nickname, capacity: nearbyCapacity))
            } label: {
                Label("开房间", systemImage: "person.3")
            }
            Button {
                onOpen(GameRoom(kind: kind, mode: .nearbyGuest, name: nickname, capacity: nearbyCapacity))
            } label: {
                Label("加入身边同事的房间", systemImage: "person.badge.plus")
            }
        } header: {
            Text("面对面")
        } footer: {
            Text("手机离得近、打开 Wi-Fi 和蓝牙就行，不用联网。第一次会问能不能使用本地网络，要点允许。")
        }
        .onAppear {
            if nickname.isEmpty { nickname = store.settings.aliases.first ?? "" }
            if !remotePlayers.contains(players) { players = remotePlayers.lowerBound }
        }
        Section {
            if remotePlayers.count > 1 {
                Stepper("\(players) 个人", value: $players, in: remotePlayers)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                TextField("房间号（4 位数）", text: $code)
                    .keyboardType(.numberPad)
                Button("随机一个") { code = String(RoomCode.make(players: players)) }
                    .buttonStyle(.borderless)
            }
            Button {
                guard let room = RoomCode.parse(code) else {
                    ToastCenter.shared.show("房间号是 4 位数，第一位是几个人（比如 2 开头是两个人）", style: .warning)
                    return
                }
                onOpen(GameRoom(kind: kind, mode: .remote(code: room), name: nickname, capacity: RoomCode.players(of: room)))
            } label: {
                Label("进房间", systemImage: "globe.asia.australia")
            }
            .disabled(code.filter(\.isNumber).count != 4)
        } header: {
            Text("远程（不在一起）")
        } footer: {
            Text("一个人点「随机一个」生成房间号发给别人，大家输同一个房间号点「进房间」，人到齐了自动开始。房间号第一位是几个人玩。要联网、登录 Game Center。")
        }
    }
}

/// 房间里还没开始时的样子：等人、找附近的房间、远程配对、房间没了。ready 是人齐了以后游戏自己要放的东西
struct GameRoomLobby<Ready: View>: View {
    @ObservedObject var room: GameRoom
    @ViewBuilder var ready: () -> Ready

    var body: some View {
        if let notice = room.notice {
            Section { Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.warning) }
        }
        switch room.phase {
        case .idle:
            Section { ProgressView("正在打开房间…") }
        case .waiting:
            waiting
        case .browsing, .joining:
            nearbyRooms
        case .ready:
            members
            ready()
        case .closed(let reason):
            Section {
                Label(reason, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
            } footer: {
                Text("点左上角「离开」，再开一次房间。")
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if let code = room.code {
            Section {
                VStack(spacing: DS.Space.s) {
                    Text("房间号").font(DS.Font.caption).foregroundStyle(.secondary)
                    Text(String(code)).font(DS.Font.hero.monospacedDigit())
                    HStack(spacing: DS.Space.xs) {
                        ProgressView()
                        Text("等 \(RoomCode.players(of: code) - 1) 个人输入这个房间号…").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DS.Space.s)
                Button {
                    let text = "来「值班提醒」里玩\(room.kind.title)：小游戏 › \(room.kind.title) › 远程，房间号 \(code)"
                    ActivityShare.present([text], excluding: ActivityShare.chatOnly) { _ in }
                } label: {
                    Label("把房间号发到微信", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("大家都要登录 Game Center、联网。等的时候别离开这一页。")
            }
        } else {
            Section {
                HStack(spacing: DS.Space.xs) {
                    ProgressView()
                    Text("等身边的同事加入…").foregroundStyle(.secondary)
                }
            } footer: {
                Text("让同事打开「\(room.kind.title)」点「加入身边同事的房间」，找到「\(room.me.name)」点一下。")
            }
        }
    }

    @ViewBuilder private var nearbyRooms: some View {
        Section {
            if room.rooms.isEmpty {
                HStack(spacing: DS.Space.xs) {
                    ProgressView()
                    Text("正在找附近的房间…").foregroundStyle(.secondary)
                }
            }
            ForEach(room.rooms) { nearby in
                Button {
                    room.join(nearby)
                } label: {
                    HStack {
                        Label("\(nearby.name) 的房间", systemImage: "person.3")
                        Spacer()
                        if room.phase == .joining(nearby.name) { ProgressView() }
                    }
                }
                .disabled(room.phase != .browsing)
            }
        } footer: {
            Text("找不到的话：两台手机离近一点，打开 Wi-Fi 和蓝牙；系统问能不能使用本地网络时要点允许（在系统设置 › 隐私与安全性 › 本地网络 里也能打开）。")
        }
    }

    private var members: some View {
        Section {
            ForEach(room.members) { member in
                Label(member.id == room.me.id ? "\(member.name)（我）" : member.name,
                      systemImage: member.id == room.hostID ? "crown.fill" : "person.fill")
            }
        } header: {
            Text("房间里 \(room.members.count) 个人")
        }
    }
}
