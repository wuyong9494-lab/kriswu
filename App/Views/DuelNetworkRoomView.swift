import SwiftUI

/// Explicit entry only. Opening this form does not start a transport or sign in.
struct DuelNetworkEntryView: View {
    let heroes: [DuelGame.Hero]
    var usesShadowArena: Bool = false
    var initialHero: DuelGame.Hero = .wuYong
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    #if !BLADERIFT_STANDALONE
    @EnvironmentObject private var store: AppStore
    #endif
    @State private var nickname = GameProfile.nickname
    @State private var code = ""
    @State private var roomEntry: GameRoomEntry?

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if textSize.isAccessibilitySize {
                        VStack(spacing: DS.Space.m) { nearby; remote }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: DS.Space.m) {
                                nearby.frame(width: 310)
                                remote.frame(width: 310)
                            }
                            VStack(spacing: DS.Space.m) { nearby; remote }
                        }
                    }
                }
                .padding(20)
                Text("本局可选：" + heroes.map(\.name).joined(separator: "、"))
                    .font(.callout).accessibilityIdentifier("duel.network.selectedPair")
                Text(usesShadowArena
                     ? "面对面连接附近玩家，远程使用 Game Center 房间号。"
                     : "连接前将校验本机资源，双方选角并就绪后开始。")
                    .font(.callout).foregroundStyle(.white.opacity(0.8))
                    .padding([.horizontal, .bottom], 20)
                    .accessibilityIdentifier("duel.network.scope")
            }
            .background(DuelNetworkBackdrop())
            .foregroundStyle(.white)
            .navigationTitle("双人格斗 · 联机测试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }.accessibilityIdentifier("duel.network.entry.close")
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .modifier(ArenaLandscape())
        .onAppear {
            #if !BLADERIFT_STANDALONE
            if nickname.isEmpty { nickname = store.settings.aliases.first ?? "" }
            #else
            if nickname.isEmpty { nickname = "裂隙武者" }
            #endif
        }
        .fullScreenCover(item: $roomEntry) { entry in
            if usesShadowArena {
                DuelShadowArenaNetworkRoomView(room: entry.room, initialHero: initialHero)
            } else {
                DuelNetworkRoomView(room: entry.room, heroes: heroes)
            }
        }
    }

    private var nearby: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("面对面 · 两位玩家", systemImage: "person.2.fill").font(.title3.bold())
            TextField("对方看到的名字", text: $nickname)
                .textFieldStyle(.roundedBorder).foregroundStyle(.primary)
                .onChange(of: nickname) { GameProfile.nickname = $0 }
                .accessibilityIdentifier("duel.network.nickname")
            Button("创建双人房间") { open(.nearbyHost) }
                .buttonStyle(.borderedProminent).tint(.orange)
                .accessibilityIdentifier("duel.network.create")
            Button("寻找附近房间") { open(.nearbyGuest) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("duel.network.browse")
            Text("两台手机打开 Wi-Fi 和蓝牙；首次连接需允许本地网络访问。无需 Game Center。")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .duelNetworkPanel()
    }

    private var remote: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("远程 · Game Center 对战", systemImage: "globe.asia.australia").font(.title3.bold())
            HStack {
                TextField("2 开头的 4 位房间号", text: $code)
                    .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("duel.network.code")
                Button("随机") { code = String(RoomCode.make(players: 2)) }
                    .buttonStyle(.bordered)
            }
            Button("进入远程对战") {
                guard let parsed = DuelNetworkSelectionModel.roomCode(code) else { return }
                open(.remote(code: parsed))
            }
            .buttonStyle(.borderedProminent).tint(.orange)
            .disabled(DuelNetworkSelectionModel.roomCode(code) == nil)
            .accessibilityIdentifier("duel.network.remote")
            Text("请先在系统设置登录各自的 Game Center，再输入相同房间号。完整资源校验通过后才连接；若首次系统登录中断房间，登录完成后重新进入。")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .duelNetworkPanel()
    }

    private func open(_ mode: GameRoom.Mode) {
        guard roomEntry == nil else { return }
        roomEntry = GameRoomEntry(room: GameRoom(kind: .fighter, mode: mode, name: nickname, capacity: 2))
    }
}

/// Keeps one screen mounted while selection is replaced inline by combat.
/// The pending committed mount, not coordinator.presentation, drives rendering.
struct DuelNetworkRoomView: View {
    @ObservedObject private var room: GameRoom
    @StateObject private var owner: DuelNetworkRoomModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(room: GameRoom, heroes: [DuelGame.Hero]? = nil) {
        self.room = room
        _owner = StateObject(wrappedValue: DuelNetworkRoomModel(room: room, heroes: heroes))
    }

    /// Character labels always use the person's name. Equipment and source-set
    /// identity are validated separately from this presentation-only value.
    static func choiceName(_ choice: DuelMultiplayerSelection.Choice) -> String {
        choice.hero.name
    }

    #if DEBUG
    init(testing room: GameRoom, owner: DuelNetworkRoomModel) {
        self.room = room
        _owner = StateObject(wrappedValue: owner)
    }
    #endif

    var body: some View {
        // A concrete persistent container owns lifecycle, not a transparent
        // Group whose conditional branch can disappear during the inline swap.
        ZStack {
            if let preparation = owner.pendingPreparation, owner.state != .closed {
                // Match content also requests exit while being dismantled.
                // Keep terminal reasons visible; only the room's Leave dismisses.
                DuelMatchView(external: preparation) { owner.close() }
            } else if let selection = owner.selection, owner.state != .closed {
                DuelNetworkLobbyContent(room: room, model: selection, owner: owner)
            } else {
                VStack(spacing: 20) {
                    if owner.state == .closed {
                        Text(owner.error ?? "房间已关闭，请重新进入。").multilineTextAlignment(.center)
                            .accessibilityIdentifier("duel.network.closed")
                    } else {
                        ProgressView(owner.state == .preparing ? "正在校验并准备本机联机资源…" : "正在连接双人房间…").tint(.orange)
                            .accessibilityIdentifier("duel.network.preflight")
                        Text("此步骤会在本机同步解码原始资源，完成前不会连接房间。")
                            .font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                    Button("离开") { owner.close(); dismiss() }.buttonStyle(.bordered)
                        .accessibilityIdentifier("duel.network.leave")
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.white).background(DuelNetworkBackdrop())
            }
        }
        .modifier(ArenaLandscape())
        .interactiveDismissDisabled()
        .onAppear { owner.begin() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { owner.begin() } else { owner.interrupt() }
        }
        .onDisappear { owner.close() }
    }
}

private struct DuelNetworkLobbyContent: View {
    @ObservedObject var room: GameRoom
    @ObservedObject var model: DuelNetworkSelectionModel
    @ObservedObject var owner: DuelNetworkRoomModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                header
                if geometry.size.width > geometry.size.height && !textSize.isAccessibilitySize {
                    HStack(alignment: .top, spacing: 16) {
                        showcase.frame(maxWidth: .infinity, maxHeight: .infinity)
                        ScrollView { controls }.frame(width: min(350, geometry.size.width * 0.43))
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            showcase.frame(height: 280)
                            controls
                        }
                    }
                }
            }
            .padding(16)
            .background(DuelNetworkBackdrop())
            .foregroundStyle(.white)
        }
    }

    private var header: some View {
        HStack {
            Button { owner.close(); dismiss() } label: {
                Label("离开", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("duel.network.leave")
            Spacer()
            VStack(spacing: 2) {
                Text(owner.nearbyCombat ? "裂隙对决 · 面对面对战" : "裂隙对决 · 远程对战").font(.headline)
                Text(room.code.map { "远程房间 \($0)" } ?? "面对面房间")
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
        }
    }

    private var showcase: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 20).fill(.black.opacity(0.3))
            if let hero = model.localPlayer?.choice?.hero, owner.state == .selecting, model.status == .selecting, hasPreview(hero) {
                DuelLobbyPreview(hero: hero)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .accessibilityIdentifier("duel.network.preview")
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "figure.boxing").font(.system(size: 52))
                    Text(model.status == .closed ? "选角已结束" : "选择你的武者")
                }
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxHeight: .infinity)
            }
            HStack(alignment: .top, spacing: 10) {
                seat(.host)
                Text("VS").font(.headline.italic()).foregroundStyle(.orange).padding(.top, 16)
                seat(.guest)
            }
            .padding(12)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
            .padding(12)
        }
    }

    private func seat(_ seat: DuelMultiplayerSelection.Seat) -> some View {
        let player = model.snapshot?.players.first { $0.seat == seat }
        let member = room.members.first { $0.id == player?.id }
        return VStack(alignment: .leading, spacing: 5) {
            Text(seat == .host ? "1P · 房主" : "2P · 来宾").font(.caption.bold()).foregroundStyle(.orange)
            Text(member.map { $0.name + ($0.id == room.me.id ? "（我）" : "") } ?? "等待玩家")
                .font(.subheadline.bold()).lineLimit(1)
            Text(player?.choice.map(DuelNetworkRoomView.choiceName) ?? "尚未选择").font(.caption)
            Text(player?.isReady == true ? "已准备" : "未准备")
                .font(.caption.bold()).foregroundStyle(player?.isReady == true ? Color.green : Color.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("duel.network.seat.\(seat.rawValue)")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("双方选角、准备后由房主开始；画面与操作界面确认就绪后进入对战。")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
                .accessibilityIdentifier("duel.network.scope")
            if let notice = room.notice { message(notice, warning: true) }
            if let error = model.error {
                message(error, warning: true).accessibilityIdentifier("duel.network.error")
            }
            if case .closed(let reason) = room.phase {
                message(reason, warning: true).accessibilityIdentifier("duel.network.disconnected")
            } else if model.status == .started {
                ProgressView("双方选角已确认，正在确认联机画面与操作界面…").tint(.orange)
                    .accessibilityIdentifier("duel.network.starting")
            } else if model.status == .selecting {
                selectionControls
            } else if model.status == .connecting {
                ProgressView("正在同步选角…").tint(.orange)
            } else if model.status != .closed {
                connectionControls
            }
        }
        .duelNetworkPanel()
    }

    private var selectionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择武者").font(.title3.bold())
            ForEach(owner.coordinator?.availableChoices ?? [], id: \.hero.rawValue) { choice in
                choiceButton(choice)
            }
            if model.hasConflict {
                message("双方选择了同一位武者。请其中一人换选，才能准备。", warning: true)
                    .accessibilityIdentifier("duel.network.conflict")
            } else {
                Text("任何一人换选，双方都需要重新准备。")
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
            }
            if model.pending != nil {
                ProgressView("等待房主确认，尚未生效…").tint(.orange)
                    .accessibilityIdentifier("duel.network.pending")
            }
            Button(model.localPlayer?.isReady == true ? "取消准备" : "准备") { model.toggleReady() }
                .buttonStyle(.borderedProminent).tint(.orange)
                .disabled(!model.canReady)
                .accessibilityIdentifier("duel.network.ready")
            if model.isHost {
                Button(owner.nearbyCombat ? "开始面对面对战" : "开始远程对战") { owner.startSelection() }
                    .buttonStyle(.bordered).disabled(!model.canStart)
                    .accessibilityIdentifier("duel.network.start")
            } else {
                Text("双方准备后，由房主确认选角。")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    @ViewBuilder private var connectionControls: some View {
        switch room.phase {
        case .idle, .waiting:
            ProgressView(room.code == nil ? "等待另一位玩家加入…" : "等待另一位玩家输入同一房间号…").tint(.orange)
        case .browsing, .joining:
            if room.rooms.isEmpty { ProgressView("正在寻找附近的双人房间…").tint(.orange) }
            ForEach(room.rooms) { nearby in
                Button {
                    room.join(nearby)
                } label: {
                    HStack {
                        Text("\(nearby.name) 的房间")
                        if room.phase == .joining(nearby.name) { ProgressView().tint(.orange) }
                    }
                }
                .buttonStyle(.bordered).disabled(room.phase != .browsing)
            }
        case .ready:
            ProgressView("正在建立选角连接…").tint(.orange)
        case .closed:
            EmptyView()
        }
    }

    private func choiceButton(_ choice: DuelMultiplayerSelection.Choice) -> some View {
        let selected = model.localPlayer?.choice == choice
        return Button { model.choose(choice) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(DuelNetworkRoomView.choiceName(choice)).font(.headline)
                    Text(selected ? "房主已确认" : "选择这位武者").font(.caption)
                }
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill") }
            }
            .padding(12)
            .background(selected ? Color.orange.opacity(0.28) : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.orange : Color.white.opacity(0.15)))
        }
        .buttonStyle(.plain).disabled(!model.canChoose)
        .accessibilityIdentifier("duel.network.choose.\(choice.hero.rawValue)")
    }

    private func message(_ text: String, warning: Bool) -> some View {
        Label(text, systemImage: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.callout).foregroundStyle(warning ? Color.orange : Color.green)
    }

    private func hasPreview(_ hero: DuelGame.Hero) -> Bool {
        DuelStageAsset.bundledURL(for: .autumnLobby) != nil &&
            (DuelWeaponAssets.catalogURL() != nil || DuelCharacterAsset.bundledURL(for: hero) != nil)
    }
}

private struct DuelNetworkBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.055, green: 0.065, blue: 0.10),
                                Color(red: 0.19, green: 0.14, blue: 0.13)],
                       startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
    }
}

private extension View {
    func duelNetworkPanel() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.orange.opacity(0.25)))
    }
}
