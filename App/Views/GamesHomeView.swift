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
                Button {
                    Haptics.tap()
                    showingArena = true
                } label: {
                    gameHeroCard(
                        title: "勇者乱斗",
                        subtitle: "多人竞技 · 13 位英雄",
                        tags: ["3v3 乱斗", "面对面 / 远程联机"],
                        icon: "flame.fill",
                        badgeText: "竞技",
                        gradient: [Color(red: 0.78, green: 0.24, blue: 0.16), Color(red: 0.34, green: 0.10, blue: 0.14)],
                        accent: Color(red: 1.0, green: 0.56, blue: 0.24)
                    )
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("arena.enter")

                Button {
                    Haptics.tap()
                    ArenaOrientation.hold(duelOrientationID)
                    showingDuel = true
                } label: {
                    gameHeroCard(
                        title: "裂隙对决",
                        subtitle: "双人格斗 · 练习与联机",
                        tags: ["3D 动作格斗", "4 位角色"],
                        icon: "figure.boxing",
                        badgeText: "3D 格斗",
                        gradient: [Color(red: 0.24, green: 0.16, blue: 0.52), Color(red: 0.09, green: 0.14, blue: 0.28)],
                        accent: Color(red: 0.44, green: 0.78, blue: 1.0)
                    )
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("duel.enter")

                NavigationLink {
                    TileGameHomeView()
                } label: {
                    gameHeroCard(
                        title: "星了个星",
                        subtitle: "叠层三消 · 每日挑战",
                        tags: ["星际旅程", "分岔远征"],
                        icon: "square.stack.3d.up.fill",
                        badgeText: "益智",
                        gradient: [Color(red: 0.13, green: 0.28, blue: 0.50), Color(red: 0.08, green: 0.12, blue: 0.26)],
                        accent: Color(red: 0.98, green: 0.80, blue: 0.32)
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

    private func gameHeroCard(
        title: String,
        subtitle: String,
        tags: [String],
        icon: String,
        badgeText: String,
        gradient: [Color],
        accent: Color
    ) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))

            // Subtle ambient highlight orb
            Circle()
                .fill(accent.opacity(0.24))
                .frame(width: 150, height: 150)
                .blur(radius: 26)
                .offset(x: 36, y: 24)
                .allowsHitTesting(false)

            // Large subtle watermark emblem
            Image(systemName: icon)
                .font(.system(size: 72, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.11))
                .padding(.trailing, 18)
                .padding(.bottom, 10)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 44, height: 44)
                        Image(systemName: icon)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                            Text(badgeText)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.28), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Color.white.opacity(0.84))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .accessibilityHidden(true)
                }

                HStack(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.24), in: Capsule())
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 148 : 124, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: gradient.first?.opacity(0.28) ?? .black.opacity(0.2), radius: 12, x: 0, y: 6)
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
