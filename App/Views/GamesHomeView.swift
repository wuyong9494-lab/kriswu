import SwiftUI

/// 小游戏里共用的：面对面时别人看到的名字
enum GameProfile {
    private static let key = "games.nickname"

    static var nickname: String {
        get { UserDefaults.standard.string(forKey: key) ?? UserDefaults.standard.string(forKey: "tileGame.nickname") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// 小游戏：原生游戏入口（支持从首页直达或从标签栏进入；3D 动作格斗已独立分拆至 BladeRift 商业包）
struct GamesHomeView: View {
    var onReturnHome: (() -> Void)? = nil

    /// 勇者乱斗的大厅是全屏横着的
    @State private var showingArena = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            let split = typeSize < .xxLarge
            LazyVStack(spacing: DS.Space.m) {
                if !GameProfile.nickname.isEmpty {
                    Label(GameProfile.nickname, systemImage: "person.crop.circle")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: split ? 330 : 600), spacing: DS.Space.m)], spacing: DS.Space.m) {
                // 多人战术乱斗：勇者乱斗
                Button {
                    Haptics.tap()
                    showingArena = true
                } label: {
                    flagshipGameCard(
                        title: "勇者乱斗",
                        subtitle: "13 位英雄实时团战 · 面对面与远程联机",
                        iconImageName: "GameIconBrawl",
                        backgroundImageName: "GameBgBrawl"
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
                        subtitle: "叠层三消 · 每日挑战与星际分岔远征",
                        iconImageName: "GameIconStarfall",
                        backgroundImageName: "GameBgStarfall"
                    )
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("games.tiles")

                NavigationLink {
                    GomokuHomeView()
                } label: {
                    HStack(spacing: DS.Space.m) {
                        Image(systemName: "circle.grid.3x3.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 48, height: 48)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("五子棋").font(.headline)
                            Text("本机续局、双人对弈与轮流下").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(DS.Space.m)
                    .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("games.gomoku")
                }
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
        .fullScreenCover(isPresented: $showingArena) {
            ArenaHomeView(threeHeroSample: ProcessInfo.processInfo.arguments.contains("-demo") &&
                          UserDefaults.standard.bool(forKey: "arena.captureFlow"))
        }
    }

    private func flagshipGameCard(
        title: String, subtitle: String, iconImageName: String, backgroundImageName: String
    ) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        return layout {
            Image(iconImageName)
                .resizable()
                .scaledToFill()
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.m))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(title).font(.title3.bold())
                Text(subtitle)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white)
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, minHeight: 166, alignment: .leading)
        .background {
            Image(backgroundImageName).resizable().scaledToFill()
                .overlay(LinearGradient(colors: [.black.opacity(0.82), .black.opacity(0.54)],
                                        startPoint: .bottomLeading, endPoint: .topTrailing))
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.l))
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
