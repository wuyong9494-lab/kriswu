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
        ZStack {
            DuelNetworkBackdrop()
                .ignoresSafeArea()
            VStack(spacing: 0) {
                entryHeader
                ScrollView {
                    VStack(spacing: 16) {
                        Group {
                            if textSize.isAccessibilitySize {
                                VStack(spacing: DS.Space.m) { nearby; remote }
                            } else {
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .top, spacing: 18) {
                                        nearby.frame(maxWidth: 340)
                                        remote.frame(maxWidth: 340)
                                    }
                                    VStack(spacing: DS.Space.m) { nearby; remote }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 14)

                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                Text("本局可选：")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color(red: 0.92, green: 0.80, blue: 0.48))
                                ForEach(heroes, id: \.self) { hero in
                                    Text(hero.name)
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9).padding(.vertical, 3)
                                        .background(Color.white.opacity(0.08), in: Capsule())
                                        .overlay(Capsule().stroke(Color(red: 0.90, green: 0.74, blue: 0.38).opacity(0.42), lineWidth: 0.8))
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("本局可选：" + heroes.map(\.name).joined(separator: "、"))
                            .accessibilityIdentifier("duel.network.selectedPair")

                            Text(usesShadowArena
                                 ? "面对面连接附近玩家，远程使用 Game Center 房间号。"
                                 : "连接前将校验本机资源，双方选角并就绪后开始。")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                                .accessibilityIdentifier("duel.network.scope")
                        }
                        .padding(.bottom, 18)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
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

    private var entryHeader: some View {
        ZStack {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                        Text("返回")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(Color(red: 0.96, green: 0.88, blue: 0.68))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.black.opacity(0.50), in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("duel.network.entry.close")
                Spacer()
            }
            HStack(spacing: 8) {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 0.95, green: 0.80, blue: 0.44))
                Text("\(DuelBrandIdentity.displayTitle) · 联机大厅")
                    .font(.system(size: 16, weight: .black, design: .serif))
                    .tracking(1.2)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.96, blue: 0.84), Color(red: 0.90, green: 0.74, blue: 0.38)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            Color.black.opacity(0.45)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, Color(red: 0.90, green: 0.74, blue: 0.38).opacity(0.55), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(height: 1)
                }
        )
    }

    private var nearby: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.44))
                Text("面对面 · 同屏切磋")
                    .font(.system(size: 16, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.84))
            }
            TextField("", text: $nickname, prompt: Text("对方看到的武者名号").foregroundColor(Color.white.opacity(0.42)))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(red: 0.88, green: 0.74, blue: 0.42).opacity(0.42), lineWidth: 1))
                .onChange(of: nickname) { GameProfile.nickname = $0 }
                .accessibilityIdentifier("duel.network.nickname")
            HStack(spacing: 10) {
                Button { open(.nearbyHost) } label: {
                    Text("创建双人房间")
                        .font(.system(size: 13.5, weight: .black, design: .rounded))
                        .foregroundStyle(Color(red: 0.08, green: 0.06, blue: 0.03))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.98, green: 0.86, blue: 0.48), Color(red: 0.84, green: 0.62, blue: 0.24)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.45), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("duel.network.create")

                Button { open(.nearbyGuest) } label: {
                    Text("寻找附近房间")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.96, green: 0.88, blue: 0.66))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("duel.network.browse")
            }
            Text("两台设备开启 Wi-Fi 与蓝牙即可零延迟直连；无需 Game Center。")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.66))
        }
        .duelNetworkPanel()
    }

    private var remote: some View {
        let codeValid = DuelNetworkSelectionModel.roomCode(code) != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "globe.asia.australia.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(red: 0.42, green: 0.88, blue: 1.0))
                Text("远程 · 跨区约战")
                    .font(.system(size: 16, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.84))
            }
            HStack(spacing: 8) {
                TextField("", text: $code, prompt: Text("2 开头的 4 位房间号").foregroundColor(Color.white.opacity(0.42)))
                    .keyboardType(.numberPad)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(red: 0.42, green: 0.82, blue: 0.98).opacity(0.42), lineWidth: 1))
                    .accessibilityIdentifier("duel.network.code")
                Button { code = String(RoomCode.make(players: 2)) } label: {
                    Text("随机")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.96, green: 0.88, blue: 0.66))
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Button {
                guard let parsed = DuelNetworkSelectionModel.roomCode(code) else { return }
                open(.remote(code: parsed))
            } label: {
                Text("进入远程对战")
                    .font(.system(size: 13.5, weight: .black, design: .rounded))
                    .foregroundStyle(codeValid ? Color(red: 0.08, green: 0.06, blue: 0.03) : Color.white.opacity(0.42))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            colors: codeValid
                                ? [Color(red: 0.46, green: 0.90, blue: 1.0), Color(red: 0.16, green: 0.62, blue: 0.88)]
                                : [Color.white.opacity(0.10), Color.white.opacity(0.06)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(codeValid ? Color.white.opacity(0.45) : Color.white.opacity(0.16), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(!codeValid)
            .accessibilityIdentifier("duel.network.remote")
            Text("双方登录 Game Center 并输入相同 4 位房间号即可联机切磋。")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.66))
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
                Text(owner.nearbyCombat ? "\(DuelBrandIdentity.displayTitle) · 面对面对战" : "\(DuelBrandIdentity.displayTitle) · 远程对战").font(.headline)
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
