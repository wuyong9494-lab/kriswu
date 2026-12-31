import AVFoundation
import Network
import SwiftUI

enum AILiveCallPhase: Equatable {
    case idle
    case connecting
    case listening
    case speaking
    case disconnected

    var title: String {
        switch self {
        case .idle: return "未通话"
        case .connecting: return "连接中"
        case .listening: return "正在听"
        case .speaking: return "正在播放回复"
        case .disconnected: return "连接中断"
        }
    }
}

struct AILiveVoiceTelemetry: Equatable {
    var micCaptured = false
    var audioSent = false
    var serverVADStopped = false
    var speechTurns = 0
    var interruptions = 0
    var firstAudioReceived = false
    var speakerPlaying = false
    var firstPlaybackMS: Int?
    var outputRoute = "系统默认输出"

}

@MainActor
struct AILiveCallView: View {
    private static var nextModel: (id: String, managed: Bool, owner: String, session: UUID)?

    /// A one-shot handoff. Opening the picker does not start a billable session.
    @discardableResult
    static func selectNextModel(id: String, managed: Bool) -> Bool {
        nextModel = nil
        let store = WuMindStore.shared
        let catalog = AILiveProtocol.voiceModels(managed: managed, config: store.managedConfig,
                                                  catalog: store.callableCatalogModels)
        guard catalog.contains(where: { $0.id == id }) else { return false }
        nextModel = (id, managed, WuMindWorksStore.shared.currentOwnerID, WuMindStore.shared.managedSessionID)
        return true
    }

    private func consumeNextModel() {
        guard !call.active, let selected = Self.nextModel else { return }
        Self.nextModel = nil
        guard selected.managed == useManagedGateway, selected.owner == WuMindWorksStore.shared.currentOwnerID,
              selected.session == wmStore.managedSessionID else { return }
        model = availableModels.first { $0.id == selected.id }
    }

    var autoConnectOnAppear: Bool = false
    var isTemporaryChat: Bool = false
    var onDismiss: (() -> Void)? = nil

    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var wmStore = WuMindStore.shared
    @StateObject private var call = AILiveCallController()
    @State private var model: AILiveProtocol.Model? = AILiveProtocol.models.first(where: { $0.id == "gpt-realtime" }) ?? AILiveProtocol.models.first
    @State private var confirmation = false
    @State private var showingKey = false
    @State private var keyAvailable = false
    @State private var didAttemptAutoConnect = false
    @State private var showPipelineTrace = false
    @AppStorage("wumind.live.voicePersona") private var selectedVoiceID = "alloy"
    @AppStorage("wumind.live.carryChatContext") private var carryChatContext = true
    @AppStorage("wumind.live.saveTranscriptToChat") private var saveTranscriptToChat = true
    @State private var transcriptSessionID: UUID?
    @State private var transcriptConversationID: UUID?
    @State private var transcriptModel = ""
    @State private var transcriptVoice = ""
    @State private var transcriptRoute = ""

    private var phaseColor: Color {
        switch call.callPhase {
        case .speaking: return DS.Palette.accent
        case .listening: return DS.Palette.success
        case .disconnected: return DS.Palette.warning
        case .idle, .connecting: return DS.Palette.info
        }
    }

    private var useManagedGateway: Bool {
        wmStore.channel == .managed
    }

    private var activeRouteLabel: String {
        if useManagedGateway {
            return wmStore.isBillingExempt ? "WUMIND 内置网关（管理员免扣）" : "WUMIND 内置网关实时通道"
        }
        if (try? AILiveProtocol.usesOfficialHandshake(baseURL: AIProviderEndpoints.baseURL(for: .openAI))) == false,
           let relayHost = AIProviderEndpoints.displayHost(for: .openAI) {
            return "\(relayHost) 直连 Bearer WebSocket"
        }
        return "OpenAI 官方 Realtime 临时令牌通道"
    }

    private var availableModels: [AILiveProtocol.Model] {
        AILiveProtocol.voiceModels(managed: useManagedGateway, config: wmStore.managedConfig,
                                   catalog: wmStore.callableCatalogModels)
    }

    private var isReadyToCall: Bool {
        useManagedGateway ? wmStore.hasGatewayURL && !availableModels.isEmpty : keyAvailable
    }

    private func validateCurrentModel() {
        guard !call.active else { return }
        let candidate = availableModels.first { $0.id == model?.id }
        if model != candidate {
            confirmation = false
            model = candidate
        }
    }

    private var callPricing: String {
        guard useManagedGateway else { return "自有通道由服务商计费，本机暂时无法估价。" }
        if wmStore.isBillingExempt { return "当前账号免扣费。" }
        guard let item = wmStore.callableCatalogModels.first(where: { $0.id == model?.id && $0.supportsRealtimeVoice }),
              item.unitPriceYuan > 0 else { return "暂时无法核实单价。" }
        switch item.pricingMode {
        case "per_minute": return String(format: "每分钟 ¥%.3f。", item.unitPriceYuan)
        case "per_second": return String(format: "每秒 ¥%.4f。", item.unitPriceYuan)
        default: return "按服务端实际用量结算。"
        }
    }

    private var activeContextSummary: String? {
        guard !isTemporaryChat else { return nil }
        // Rendering a transcript delta must never encode the entire attachment set.
        let count = min(3, wmStore.recentVoiceTurns.count)
        let files = wmStore.pendingAttachments.count
        var parts: [String] = []
        if count > 0 { parts.append("最近 \(count) 轮历史") }
        if files > 0 { parts.append("\(files) 个附件") }
        return parts.isEmpty ? nil : "当前对话含 \(parts.joined(separator: " · "))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                VStack(spacing: DS.Space.s) {
                    ZStack {
                        Circle().fill(phaseColor.opacity(0.12))
                        if call.callPhase == .connecting {
                            ProgressView().controlSize(.large).tint(phaseColor)
                        } else {
                            Image(systemName: orbIconName)
                                .font(.largeTitle.weight(.medium))
                                .foregroundStyle(phaseColor)
                        }
                    }
                    .frame(width: 76, height: 76)
                    .accessibilityHidden(true)

                    Text(call.callPhase.title)
                        .font(DS.Font.display)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("ai.live.phaseTitle")
                    Text(call.status)
                        .font(DS.Font.body)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ai.live.status")

                    if let start = call.connectedAt {
                        HStack(spacing: 8) {
                            if call.connected {
                                Text(start, style: .timer).monospacedDigit().fixedSize()
                            } else {
                                Text("上次通话 \(call.lastDurationSeconds) 秒")
                            }
                            Text("·")
                            Text(model?.id ?? "").lineLimit(2)
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("ai.live.elapsed")
                    }
                    if call.connected {
                        Menu {
                            ForEach(call.routeOptions) { item in
                                Button(item.title) { call.selectRoute(item.id) }
                            }
                        } label: {
                            Label(call.telemetry.outputRoute, systemImage: "speaker.wave.2")
                                .font(.subheadline)
                                .frame(minHeight: 44)
                        }
                        .disabled(call.routeOptions.isEmpty)
                        .accessibilityLabel("通话设备")
                        .accessibilityValue(call.telemetry.outputRoute)
                        .accessibilityIdentifier("ai.live.currentRoute")
                        Text("对话 \(call.telemetry.speechTurns) 轮 · 打断 \(call.telemetry.interruptions) 次")
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        Button(action: { call.toggleMute() }) {
                            Label(call.muted ? "取消静音" : "麦克风静音",
                                  systemImage: call.muted ? "mic.slash.fill" : "mic.fill")
                                .frame(minHeight: 44)
                        }
                        .accessibilityValue(call.muted ? "麦克风已关闭" : "麦克风已开启")
                        .accessibilityIdentifier("ai.live.mute")
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DS.Space.m)

                if call.callPhase == .disconnected, !call.active {
                    Label("已释放麦克风 · 新通话需重新确认", systemImage: "mic.slash")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if call.needsMicrophoneSettings {
                    Button("打开系统设置，允许麦克风") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.bordered)
                } else if !isReadyToCall {
                    if useManagedGateway {
                        Text("内置实时语音尚未配置，请联系管理员。")
                            .font(DS.Font.body)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .accessibilityIdentifier("ai.live.unconfiguredBanner")
                    } else {
                        Button("配置 OpenAI 语音凭据") { showingKey = true }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("ai.live.configureKey")
                    }
                }
                if !call.liveTranscript.isEmpty || !call.fullTranscriptEntries.isEmpty {
                    AppSectionCard(title: "实时字幕") {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            Text(call.liveTranscript.isEmpty
                                 ? call.fullTranscriptEntries.map { "\($0.role == "user" ? "我" : "AI")：\($0.text)" }.joined(separator: "\n")
                                 : call.liveTranscript)
                                .font(DS.Font.body)
                                .textSelection(.enabled)
                            HStack {
                                if call.hasSavedCurrentCall {
                                    Label("已写入当前对话", systemImage: "checkmark.circle.fill")
                                        .font(DS.Font.caption.weight(.semibold))
                                        .foregroundStyle(DS.Palette.success)
                                }
                                Spacer()
                                if !isTemporaryChat, !call.active, !call.fullTranscriptEntries.isEmpty, !call.hasSavedCurrentCall {
                                    Button {
                                        persistTranscriptEntries(call.fullTranscriptEntries)
                                    } label: {
                                        Label("存入对话", systemImage: "text.badge.plus")
                                            .font(DS.Font.caption.weight(.semibold))
                                            .frame(minHeight: 36)
                                    }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("ai.live.saveTranscript")
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("ai.live.transcript")
                }
                AppSectionCard {
                    LabeledContent("调用通道", value: activeRouteLabel)
                    Divider()
                    if !call.connected {
                        LabeledContent("音频输出", value: call.callPhase == .disconnected ? call.telemetry.outputRoute : "系统当前设备")
                        Divider()
                    }
                    LabeledContent("语音模型") {
                        Picker("语音模型", selection: $model) {
                            if model == nil { Text("请选择语音模型").tag(nil as AILiveProtocol.Model?) }
                            ForEach(availableModels) { item in
                                Text(item.displayName).tag(Optional(item))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .disabled(call.active)
                    }
                    if model != nil {
                        Text(callPricing).font(.footnote).foregroundStyle(.secondary)
                    } else if !availableModels.isEmpty {
                        Text("请重新选择通话型号，未自动切换。").font(.footnote).foregroundStyle(.orange)
                    }
                    Divider()
                    LabeledContent("音色风格") {
                        Picker("音色风格", selection: $selectedVoiceID) {
                            ForEach(AILiveProtocol.VoicePersona.all) { persona in
                                Text("\(persona.displayName) · \(persona.subtitle)").tag(persona.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .disabled(call.active)
                        .accessibilityIdentifier("ai.live.voicePersona")
                    }
                    Divider()
                    if isTemporaryChat {
                        Text("临时通话不读取已有对话，也不会保存字幕。")
                            .font(DS.Font.caption)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("携带当前对话上下文", isOn: $carryChatContext)
                                .disabled(call.active)
                                .accessibilityIdentifier("ai.live.carryContext")
                            if let activeContextSummary {
                                Text(activeContextSummary)
                                    .font(DS.Font.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                        Toggle("挂断自动写入当前对话", isOn: $saveTranscriptToChat)
                            .accessibilityIdentifier("ai.live.autoSaveTranscript")
                    }
                    Divider()
                    DisclosureGroup(isExpanded: $showPipelineTrace) {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            stageDot("已采集麦克风音频", ok: call.telemetry.micCaptured)
                                .accessibilityIdentifier("ai.live.micEvidence")
                            stageDot("已发送音频", ok: call.telemetry.audioSent)
                            stageDot("服务端检测到停顿", ok: call.telemetry.serverVADStopped)
                            stageDot("已收到回复音频", ok: call.telemetry.firstAudioReceived)
                            stageDot("已启动播放", ok: call.telemetry.speakerPlaying)
                            Text("已检测到 \(call.telemetry.speechTurns) 次发言，打断 \(call.telemetry.interruptions) 次")
                            if let ms = call.telemetry.firstPlaybackMS {
                                Text("连接到首次启动播放  \(ms) ms")
                            }
                        }
                        .font(DS.Font.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("通话诊断").accessibilityIdentifier("ai.live.pipelineTrace")
                    }
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let onDismiss {
                HStack {
                    Text("实时语音通话").font(DS.Font.headline)
                    Spacer()
                    Button("关闭") {
                        call.hangUp()
                        onDismiss()
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("ai.live.close")
                }
                .padding(.horizontal, DS.Space.m)
                .frame(maxWidth: DS.readableWidth)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
        }
        .safeAreaInset(edge: .bottom) {
            AppPrimaryCTA(
                title: call.active ? "挂断" : (call.callPhase == .disconnected ? "重新拨打" : "开始实时语音"),
                icon: call.active ? "phone.down.fill" : "phone.fill",
                tint: call.active ? DS.Palette.danger : DS.Palette.accent,
                isDisabled: !call.active && (!isReadyToCall || model == nil)
            ) {
                if call.active { call.hangUp(reason: "已挂断实时语音") }
                else { confirmation = true }
            }
            .accessibilityIdentifier(call.active ? "ai.live.end" : (call.callPhase == .disconnected ? "ai.live.retry" : "ai.live.start"))
            .padding(DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
        }
        .appBackground()
        .navigationTitle("实时语音通话")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            consumeNextModel()
            validateCurrentModel()
            keyAvailable = !useManagedGateway && Keychain.providerChatAPIKey(.openAI) != nil
            call.setForeground(phase == .active)
            if autoConnectOnAppear && !didAttemptAutoConnect && isReadyToCall && phase == .active && model != nil {
                didAttemptAutoConnect = true
                confirmation = true
            }
        }
        .onDisappear { call.hangUp() }
        .onChange(of: availableModels) { _ in validateCurrentModel() }
        .onChange(of: call.active) { active in if !active { validateCurrentModel() } }
        .onChange(of: wmStore.activeDataDestinationLabel) { _ in
            confirmation = false
            keyAvailable = !useManagedGateway && Keychain.providerChatAPIKey(.openAI) != nil
            if call.active { call.hangUp(reason: "调用通道已改变，请重新连接。", isFailure: true) }
            validateCurrentModel()
        }
        .onChange(of: wmStore.managedSessionID) { _ in
            confirmation = false
            call.discardForContextChange()
        }
        .onChange(of: wmStore.activeConversationID) { _ in
            guard !isTemporaryChat, !call.hasSavedCurrentCall else { return }
            confirmation = false
            call.discardForContextChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: DispatchQueue.main)) { _ in
            if call.active { call.hangUp(reason: "系统音频服务已重置，请重新连接。", isFailure: true) }
        }
        .onChange(of: phase) { newPhase in
            call.setForeground(newPhase == .active)
            if newPhase == .background || (newPhase != .active && call.connected) {
                call.hangUp(reason: "已在离开前台时挂断。")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { notification in
            guard let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: value) == .began, call.active else { return }
            call.hangUp(reason: "系统中断了音频，通话已结束。", isFailure: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { notification in
            guard let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  call.connected else { return }
            let reason = AVAudioSession.RouteChangeReason(rawValue: value)
            if reason == .oldDeviceUnavailable || reason == .newDeviceAvailable || reason == .override || reason == .routeConfigurationChange {
                call.handleAudioRouteRecovery()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: DispatchQueue.main)) { notification in
            call.audioConfigurationChanged(notification.object)
        }
        .sheet(isPresented: $showingKey) {
            ProviderKeyView(provider: .openAI) { keyAvailable = $0 }
        }
        .alert(call.callPhase == .disconnected ? "新通话将单独结算，确认重拨？" : "开始实时语音通话？", isPresented: $confirmation) {
            Button("开始通话") {
                startSelectedCall()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("\(activeRouteLabel) · \(model?.id ?? "") · \(AILiveProtocol.VoicePersona.displayLabel(for: selectedVoiceID))。\(callPricing)单次最多 10 分钟。断线后无法续接原会话，重新连接会新开通话，可能单独计费。声音将加密传输，离开页面自动断开。")
        }
    }

    private var orbIconName: String {
        switch call.callPhase {
        case .speaking: return "speaker.wave.2.fill"
        case .listening: return call.muted ? "mic.slash.fill" : "waveform"
        case .disconnected: return "exclamationmark.triangle.fill"
        case .idle, .connecting: return "phone.fill"
        }
    }

    private func stageDot(_ label: String, ok: Bool) -> some View {
        Label(label, systemImage: ok ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(ok ? DS.Palette.success : Color.secondary)
            .accessibilityValue(ok ? "已完成" : "未完成")
    }

    private func buildVoiceContextInstructions() -> String? {
        guard !isTemporaryChat, carryChatContext else { return nil }
        let seed = wmStore.voiceSeedContext(includeImages: false)
        var sections: [String] = []
        if let summary = seed.attachmentSummary, !summary.isEmpty {
            sections.append(String(summary.prefix(600)))
        }
        let tail = Array(seed.recentMessages.suffix(6))
        if !tail.isEmpty {
            let lines = tail.map { msg -> String in
                let prefix = msg.role == .user ? "用户" : "助手"
                return "\(prefix)：\(msg.text.prefix(240))"
            }
            sections.append(lines.joined(separator: "\n"))
        }
        guard !sections.isEmpty else { return nil }
        return "以下是用户当前正在进行的文字对话背景，请自然承接上下文回答：\n" + String(sections.joined(separator: "\n\n").prefix(1_600))
    }

    private func persistTranscriptEntries(_ entries: [AILiveTranscriptEntry]) {
        guard !isTemporaryChat, !entries.isEmpty, !call.hasSavedCurrentCall,
              transcriptSessionID == wmStore.managedSessionID,
              transcriptConversationID == wmStore.activeConversationID else { return }
        let voiceName = transcriptVoice
        let modelName = transcriptModel
        let userLines = entries.filter { $0.role == "user" }.map(\.text)
        let assistantLines = entries.filter { $0.role == "assistant" }.map(\.text)
        let question: String
        let answer: String
        if !userLines.isEmpty && !assistantLines.isEmpty {
            question = "🎙️ 实时语音通话（\(voiceName)）\n" + userLines.joined(separator: "\n")
            answer = entries.map { "\($0.role == "user" ? "我" : "AI")：\($0.text)" }.joined(separator: "\n\n")
        } else {
            question = "🎙️ 实时语音通话记录（\(modelName) · \(voiceName)）"
            answer = (assistantLines.isEmpty ? userLines : assistantLines).joined(separator: "\n\n")
        }
        wmStore.appendCompletedVoiceExchange(question: question, answer: answer, realtimeModel: modelName,
                                             realtimeRoute: transcriptRoute)
        call.markCurrentCallSaved()
    }

    private func startSelectedCall() {
        guard phase == .active, !call.active, isReadyToCall, let model, availableModels.contains(model) else {
            validateCurrentModel()
            return
        }
        transcriptSessionID = wmStore.managedSessionID
        transcriptConversationID = wmStore.activeConversationID
        transcriptModel = model.displayName
        transcriptVoice = AILiveProtocol.VoicePersona.displayLabel(for: selectedVoiceID)
        transcriptRoute = activeRouteLabel
        let instructions = buildVoiceContextInstructions()
        call.onTranscriptReadyToSave = { entries in
            guard saveTranscriptToChat else { return }
            persistTranscriptEntries(entries)
        }
        if useManagedGateway {
            call.beginManaged(model: model, store: wmStore, voice: selectedVoiceID, instructions: instructions)
        } else {
            let baseURL = AIProviderEndpoints.baseURL(for: .openAI)
            guard let key = Keychain.providerChatAPIKey(.openAI, baseURL: baseURL) else {
                call.onTranscriptReadyToSave = nil
                keyAvailable = false
                showingKey = true
                return
            }
            call.beginOwnAPI(model: model, apiKey: key, customBaseURL: baseURL, voice: selectedVoiceID, instructions: instructions)
        }
    }
}

private struct LiveCaptureFrame: Sendable {
    let bytes: Data
    let epoch: UInt64
}

private final class LiveCaptureGate: @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = true
    private var epoch: UInt64 = 0

    func set(_ active: Bool) {
        lock.lock()
        allowed = active
        epoch &+= 1
        lock.unlock()
    }

    func isCurrent(_ candidate: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return allowed && candidate == epoch
    }

    func enqueue(_ frame: Data, to sink: AsyncStream<LiveCaptureFrame>.Continuation) {
        lock.lock()
        defer { lock.unlock() }
        guard allowed else { return }
        if case .dropped = sink.yield(.init(bytes: frame, epoch: epoch)) { sink.finish() }
    }
}

private final class LiveSocketPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
protocol AILiveConnection: AnyObject {
    func read() async throws -> URLSessionWebSocketTask.Message
    func write(_ data: Data) async throws
    func close()
}

@MainActor
private final class LiveNetworkConnection: AILiveConnection {
    let session: URLSession
    let socket: URLSessionWebSocketTask
    private let monitor = NWPathMonitor()
    private var heartbeat: Task<Void, Never>?
    private var waitingForPong = false
    private var transportFailure: URLError?

    init(request: URLRequest, protocols: [String]?) throws {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 660
        let session = URLSession(configuration: config, delegate: LiveSocketPolicy(), delegateQueue: nil)
        self.session = session
        if let protocols, let url = request.url {
            socket = session.webSocketTask(with: url, protocols: protocols)
        } else {
            socket = session.webSocketTask(with: request)
        }
        socket.maximumMessageSize = AILiveProtocol.maximumServerEventBytes
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .unsatisfied else { return }
            Task { @MainActor [weak self] in self?.disconnect(.notConnectedToInternet) }
        }
        monitor.start(queue: DispatchQueue(label: "wumind.voice.network"))
        socket.resume()
        // Detect a silent half-open connection, including when the mic is muted.
        // A ping never creates a replacement socket or submits another model turn.
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                guard let self, self.socket.state == .running else { return }
                guard !self.waitingForPong else { self.disconnect(.timedOut); return }
                self.waitingForPong = true
                self.socket.sendPing { [weak self] error in
                    Task { @MainActor [weak self] in
                        self?.waitingForPong = false
                        if error != nil { self?.disconnect(.networkConnectionLost) }
                    }
                }
            }
        }
    }

    private func disconnect(_ code: URLError.Code) {
        guard heartbeat != nil, transportFailure == nil else { return }
        transportFailure = URLError(code)
        socket.cancel(with: .goingAway, reason: nil)
    }

    func read() async throws -> URLSessionWebSocketTask.Message {
        do { return try await socket.receive() }
        catch {
            if let transportFailure { throw transportFailure }
            switch (socket.response as? HTTPURLResponse)?.statusCode {
            case 401: throw AILiveProtocolError.unauthorized
            case 403: throw AILiveProtocolError.unpermitted
            case 429: throw AILiveProtocolError.rateLimited
            default: throw error
            }
        }
    }
    func write(_ data: Data) async throws { try await socket.send(.string(String(decoding: data, as: UTF8.self))) }
    func close() {
        heartbeat?.cancel()
        heartbeat = nil
        monitor.pathUpdateHandler = nil
        monitor.cancel()
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

struct AILiveTranscriptEntry: Identifiable, Equatable {
    let id = UUID()
    let role: String
    let text: String
}

@MainActor
final class AILiveCallController: ObservableObject {
    @Published private(set) var callPhase: AILiveCallPhase = .idle
    @Published private(set) var status = "麦克风尚未连接"
    @Published private(set) var liveTranscript = ""
    @Published private(set) var fullTranscriptEntries: [AILiveTranscriptEntry] = []
    @Published private(set) var hasSavedCurrentCall = false
    @Published private(set) var connectedAt: Date?
    @Published private(set) var lastDurationSeconds = 0
    @Published private(set) var active = false
    @Published private(set) var connected = false
    @Published private(set) var muted = false
    @Published private(set) var telemetry = AILiveVoiceTelemetry()
    var onTranscriptReadyToSave: (([AILiveTranscriptEntry]) -> Void)?

    private struct Output {
        let item: String
        let contentIndex: Int
        var sentSamples: Int
        var finishedStreaming = false
    }

    private var id: UUID?
    private var socket: AILiveConnection?
    private var startupOrReader: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var connectDeadline: Task<Void, Never>?
    private var callDeadline: Task<Void, Never>?
    private var audioRecoveryTask: Task<Void, Never>?
    private var capture: AsyncStream<LiveCaptureFrame>.Continuation?
    private var captureGate: LiveCaptureGate?
    private let audio: AILiveAudioIO
    private let permission: @MainActor () async -> Bool
    private let connect: @MainActor (URLRequest, [String]?) throws -> AILiveConnection
    private let replyTimeout: UInt64
    private let captureIdleTimeout: UInt64
    private var lastTransmittedAt: UInt64 = 0
    private var replyDeadline: Task<Void, Never>?
    private var captureDeadline: Task<Void, Never>?
    private var startedAt: UInt64 = 0
    @Published private(set) var needsMicrophoneSettings = false

    init(audio: AILiveAudioIO? = nil,
         permission: @escaping @MainActor () async -> Bool = { await AILiveAudio.requestMicrophonePermission() },
         replyTimeout: UInt64 = 20_000_000_000,
         captureIdleTimeout: UInt64 = 8_000_000_000,
         connect: @escaping @MainActor (URLRequest, [String]?) throws -> AILiveConnection = {
             try LiveNetworkConnection(request: $0, protocols: $1)
         }) {
        self.audio = audio ?? AILiveAudio()
        self.permission = permission
        self.replyTimeout = replyTimeout
        self.captureIdleTimeout = max(100_000_000, captureIdleTimeout)
        self.connect = connect
    }
    private var output: Output?
    private var cutItems = Set<String>()
    private var foreground = false
    private var userSpeaking = false
    private var omitNoiseReduction = false
    private var sentSessionUpdate = false
    private var managedCall = false
    private weak var reportStore: WuMindStore?
    private var reportTarget: (session: UUID, model: String)?
    private func recordDuplexIfReady() {
        guard managedCall, let target = reportTarget, let id, connected, telemetry.audioSent,
              telemetry.firstPlaybackMS != nil, telemetry.speechTurns > 0 else { return }
        reportStore?.observeManaged(.init(key: id.uuidString, model: target.model, capability: .voice, outcome: .delivered),
                                    session: target.session)
        reportTarget = nil
    }

    private var selectedVoice = "alloy"
    private var sessionInstructions: String? = nil
    private var currentAssistantBuffer = ""

    func setForeground(_ value: Bool) { foreground = value }

    func discardForContextChange() {
        onTranscriptReadyToSave = nil
        if active { hangUp(reason: "账号或对话已改变，请重新连接。", isFailure: true) }
        resetTranscriptState()
    }

    func markCurrentCallSaved() {
        hasSavedCurrentCall = true
    }

    private func resetTranscriptState() {
        connectedAt = nil
        lastDurationSeconds = 0
        liveTranscript = ""
        fullTranscriptEntries = []
        currentAssistantBuffer = ""
        hasSavedCurrentCall = false
    }

    private func flushAssistantBuffer() {
        let trimmed = currentAssistantBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        currentAssistantBuffer = ""
        guard !trimmed.isEmpty else { return }
        fullTranscriptEntries.append(AILiveTranscriptEntry(role: "assistant", text: trimmed))
    }

    /// Connects through WUMIND Managed Billing Gateway (`wss://<gateway>/v1/realtime?model=...`).
    func beginManaged(model: AILiveProtocol.Model, store: WuMindStore, voice: String = "alloy", instructions: String? = nil) {
        guard !active else { return }
        let generation = UUID()
        id = generation
        active = true
        connected = false
        sentSessionUpdate = false
        selectedVoice = AILiveProtocol.VoicePersona.validatedID(voice)
        sessionInstructions = instructions
        resetTranscriptState()
        telemetry = AILiveVoiceTelemetry()
        needsMicrophoneSettings = false
        omitNoiseReduction = true
        managedCall = true
        let sessionID = store.managedSessionID
        reportStore = store
        reportTarget = (sessionID, model.id)
        callPhase = .connecting
        status = "等待麦克风授权…"

        startupOrReader = Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.permission()
            guard self.id == generation, !Task.isCancelled else { return }
            guard granted else {
                self.needsMicrophoneSettings = true
                self.fail(generation, "未开启麦克风权限。请在系统设置中允许访问麦克风。")
                return
            }
            self.status = "正在连接 WUMIND 实时语音网关…"
            self.startConnectTimer(generation)
            do {
                guard store.managedSessionID == sessionID, store.channel == .managed else { throw CancellationError() }
                let request = try await store.managedRequest()
                guard self.id == generation, !Task.isCancelled else { return }
                guard request.sessionID == sessionID, store.channel == .managed else { self.discardForContextChange(); return }
                guard AILiveProtocol.voiceModels(managed: true, config: store.managedConfig,
                                                   catalog: store.callableCatalogModels).contains(where: { $0.id == model.id }) else {
                    self.fail(generation, "该语音模型已不可用。请手动选择其他模型。")
                    return
                }
                let gwURL = try WuMindGatewayClient.normalizedGatewayURL(request.gateway)
                let req = try AILiveProtocol.directWebSocketRequest(
                    model: model,
                    baseURL: gwURL.absoluteString,
                    bearerToken: request.token
                )
                try await self.runSocket(req, generation: generation)
            } catch is CancellationError {
                self.fail(generation, "连接已取消")
            } catch let error as AILiveProtocolError {
                self.fail(generation, self.protocolMessage(error))
            } catch let error as WuMindGatewayClient.GatewayError {
                self.fail(generation, error.errorDescription ?? "内置语音连接失败。")
            } catch {
                self.fail(generation, self.transportMessage(error))
            }
        }
    }

    /// Connects directly using user's Own API Key (AIHubMix Bearer WS or OpenAI ephemeral client_secret).
    func beginOwnAPI(model: AILiveProtocol.Model, apiKey: String, customBaseURL: String?, voice: String = "alloy", instructions: String? = nil) {
        guard !active else { return }
        let generation = UUID()
        id = generation
        active = true
        connected = false
        sentSessionUpdate = false
        selectedVoice = AILiveProtocol.VoicePersona.validatedID(voice)
        sessionInstructions = instructions
        resetTranscriptState()
        telemetry = AILiveVoiceTelemetry()
        needsMicrophoneSettings = false
        managedCall = false
        let cleanCustomBase = customBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useDirectRelay: Bool
        do { useDirectRelay = try !AILiveProtocol.usesOfficialHandshake(baseURL: cleanCustomBase) }
        catch { fail(generation, "实时语音地址无效，请检查所选服务商的高级设置。"); return }
        omitNoiseReduction = useDirectRelay
        callPhase = .connecting
        status = "等待麦克风授权…"

        startupOrReader = Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.permission()
            guard self.id == generation, !Task.isCancelled else { return }
            guard granted else {
                self.needsMicrophoneSettings = true
                self.fail(generation, "未开启麦克风权限。请在系统设置中允许访问麦克风。")
                return
            }
            self.status = useDirectRelay ? "正在连接中转实时语音（Bearer WS）…" : "正在连接 OpenAI Realtime…"
            self.startConnectTimer(generation)
            do {
                if useDirectRelay, let baseStr = cleanCustomBase {
                    let directReq = try AILiveProtocol.directWebSocketRequest(
                        model: model,
                        baseURL: baseStr,
                        bearerToken: apiKey
                    )
                    try await self.runSocket(directReq, generation: generation)
                } else {
                    let mint = try AILiveProtocol.tokenRequest(model: model, apiKey: apiKey, voice: self.selectedVoice, instructions: self.sessionInstructions)
                    let (bytes, _) = try await AIProviderToolHTTP.dataWithDiagnostics(
                        for: mint,
                        provider: .openAI,
                        maxBytes: 32_768
                    )
                    guard self.id == generation, !Task.isCancelled else { return }
                    let token = try AILiveProtocol.parseToken(bytes)
                    let handshake = try AILiveProtocol.webSocketRequest(model: model, token: token)
                    try await self.runSocket(handshake, protocols: AILiveProtocol.webSocketProtocols(token: token),
                                                     generation: generation)
                }
            } catch is CancellationError {
                self.fail(generation, "连接已取消")
            } catch let error as AILiveProtocolError {
                self.fail(generation, error.errorDescription ?? "实时语音协议出错。")
            } catch let error as AIProviderToolDiagnosticError {
                self.fail(generation, error.errorDescription ?? "实时语音接口返回错误。")
            } catch let error as MultiProviderAIError {
                self.fail(generation, error.errorDescription ?? "未能连接实时语音服务。")
            } catch {
                self.fail(generation, self.transportMessage(error))
            }
        }
    }

    private func protocolMessage(_ error: AILiveProtocolError) -> String {
        if managedCall && error == .unauthorized { return "内置语音授权失败，请重新登录或联系管理员。" }
        return error.errorDescription ?? "实时语音服务端结束了通话。"
    }

    private func transportMessage(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "网络已断开，麦克风已关闭。原通话无法续接，网络恢复后可手动开始新通话。"
        case .timedOut:
            return "实时语音连接超时。请检查网络后重新连接。"
        default:
            return "实时语音连接中断。请检查网络与模型权限后重新连接。"
        }
    }

    private func runSocket(_ request: URLRequest, protocols: [String]? = nil, generation: UUID) async throws {
        guard id == generation, !Task.isCancelled else { return }
        let socket = try connect(request, protocols)
        self.socket = socket
        while !Task.isCancelled, id == generation {
            let packet = try await socket.read()
            guard !Task.isCancelled, id == generation else { break }
            let bytes: Data
            switch packet {
            case .string(let string): bytes = Data(string.utf8)
            case .data(let data): bytes = data
            @unknown default: continue
            }
            try await handle(AILiveProtocol.parse(bytes), socket: socket, generation: generation)
        }
    }

    private func handle(_ event: AILiveProtocol.ServerEvent, socket: AILiveConnection, generation: UUID) async throws {
        switch event {
        case .sessionCreated:
            if !sentSessionUpdate {
                sentSessionUpdate = true
                status = "会话已创建，正在协商 24kHz PCM 音频与 VAD…"
                try await send(
                    AILiveProtocol.sessionUpdate(
                        omitNoiseReduction: omitNoiseReduction,
                        voice: selectedVoice,
                        instructions: sessionInstructions
                    ),
                    to: socket
                )
            }
        case .sessionReady:
            guard sentSessionUpdate else { throw AILiveProtocolError.invalidSession }
            guard !connected else { return }
            guard foreground else {
                fail(generation, "通话必须在前台开始，请回到页面重试。")
                return
            }
            connectDeadline?.cancel()
            connectDeadline = nil
            do { try startAudio(socket, generation: generation) }
            catch { fail(generation, "无法打开通话音频。请检查麦克风或蓝牙/扬声器设备后再试。"); return }
            connected = true
            connectedAt = Date()
            telemetry.outputRoute = audio.activeOutputRouteDescription
            callPhase = .listening
            status = "已连接，可以开口说话"

            // Strictly AFTER server session.updated AND local AVAudioEngine playback readiness:
            // trigger ONE active greeting ("你好，今天想聊什么？") without repeating on route recovery.
            awaitReply(generation)
            do { try await send(AILiveProtocol.responseCreateGreeting(), to: socket) }
            catch { fail(generation, "问候请求发送失败，请检查连接后重试。"); return }
            guard id == generation else { return }

            callDeadline = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 600_000_000_000) } catch { return }
                self?.fail(generation, "已达到本次 10 分钟上限。")
            }
        case .audioChunk(let frame, let item, let index):
            guard connected, !cutItems.contains(item) else { return }
            guard !userSpeaking else { rememberCutItem(item); return }
            if audio.isReconfiguring { return }
            if !telemetry.firstAudioReceived {
                telemetry.firstAudioReceived = true
            }
            if output?.item != item || output?.contentIndex != index {
                audio.resetPlayback()
                output = Output(item: item, contentIndex: index, sentSamples: 0)
            }
            do { try audio.play(frame) }
            catch AILiveAudio.Issue.unavailable {
                if let currentID = id {
                    scheduleAudioRecovery(generation: currentID)
                }
                return
            } catch {
                fail(generation, (error as? LocalizedError)?.errorDescription ?? "通话音频播放中断，请重新连接。")
                return
            }
            output?.sentSamples += frame.count / 2
            replyDeadline?.cancel()
            replyDeadline = nil
            if callPhase != .speaking {
                callPhase = .speaking
                status = "正在回复，可以开口打断。"
            }
        case .userTranscriptCompleted(let text):
            fullTranscriptEntries.append(AILiveTranscriptEntry(role: "user", text: text))
            if liveTranscript.count > 600 {
                liveTranscript = String(liveTranscript.suffix(400))
            }
            if !liveTranscript.isEmpty && !liveTranscript.hasSuffix("\n") {
                liveTranscript += "\n"
            }
            liveTranscript += "我：\(text)\n"
        case .transcriptDelta(let delta):
            if liveTranscript.count > 600 {
                liveTranscript = String(liveTranscript.suffix(400))
            }
            liveTranscript += delta
            currentAssistantBuffer += delta
        case .transcriptDone:
            if !liveTranscript.isEmpty && !liveTranscript.hasSuffix("\n") {
                liveTranscript += "\n"
            }
            flushAssistantBuffer()
        case .userSpeechStarted:
            userSpeaking = true
            replyDeadline?.cancel()
            replyDeadline = nil
            let current = output
            let played = audio.playedMilliseconds()
            audio.resetPlayback()
            output = nil
            callPhase = .listening
            status = muted ? "麦克风已静音" : "检测到你正在说话…"
            if let current {
                rememberCutItem(current.item)
                let queuedDuration = current.sentSamples / 24
                if !current.finishedStreaming || played < queuedDuration {
                    telemetry.interruptions += 1
                    try await send(AILiveProtocol.truncate(itemID: current.item, contentIndex: current.contentIndex,
                                                           audioEndMS: max(0, played)), to: socket)
                }
            }
        case .userSpeechStopped:
            if userSpeaking { telemetry.speechTurns += 1 }
            recordDuplexIfReady()
            userSpeaking = false
            awaitReply(generation)
            telemetry.serverVADStopped = true
            callPhase = .listening
            status = muted ? "麦克风已静音" : "正在等待语音回复…"
        case .audioDone(let item, let index):
            if output?.item == item, output?.contentIndex == index {
                output?.finishedStreaming = true
            }
        case .responseDone:
            output?.finishedStreaming = true
            flushAssistantBuffer()
            if !userSpeaking && !audio.hasPendingPlayback && replyDeadline == nil {
                callPhase = .listening
                status = muted ? "麦克风已静音" : "请继续说话"
            }
        case .failure(let error):
            fail(generation, protocolMessage(error))
        case .unhandled:
            break
        }
    }

    private func rememberCutItem(_ item: String) {
        if cutItems.count >= 64 { cutItems.removeAll(keepingCapacity: true) }
        cutItems.insert(item)
    }

    private func startAudio(_ socket: AILiveConnection, generation: UUID) throws {
        var continuation: AsyncStream<LiveCaptureFrame>.Continuation?
        let stream = AsyncStream<LiveCaptureFrame>(bufferingPolicy: .bufferingNewest(12)) { continuation = $0 }
        guard let sink = continuation else { return }
        let gate = LiveCaptureGate()
        capture = sink
        captureGate = gate
        audio.onPlaybackStarted = { [weak self] in
            guard let self, self.id == generation else { return }
            if self.telemetry.firstPlaybackMS == nil {
                self.telemetry.firstPlaybackMS = Int((DispatchTime.now().uptimeNanoseconds - self.startedAt) / 1_000_000)
            }
            self.telemetry.speakerPlaying = true
            self.recordDuplexIfReady()
            self.telemetry.outputRoute = self.audio.activeOutputRouteDescription
        }
        audio.onPlaybackDrained = { [weak self] in
            guard let self, self.id == generation, self.callPhase == .speaking,
                  self.output?.finishedStreaming == true else { return }
            self.callPhase = .listening
            self.status = self.muted ? "麦克风已静音" : "请继续说话"
        }
        try audio.start { bytes in gate.enqueue(bytes, to: sink) }
        awaitCapture(generation)
        sender = Task { @MainActor [weak self] in
            do {
                for await frame in stream {
                    guard let self, !Task.isCancelled, self.id == generation else { return }
                    guard self.foreground, !self.muted, !frame.bytes.isEmpty, gate.isCurrent(frame.epoch) else { continue }
                    if !self.telemetry.micCaptured { self.telemetry.micCaptured = true }
                    try await self.send(AILiveProtocol.appendPCM(frame.bytes), to: socket)
                    guard self.id == generation, !Task.isCancelled else { return }
                    guard gate.isCurrent(frame.epoch) else { continue }
                    self.lastTransmittedAt = DispatchTime.now().uptimeNanoseconds
                    if !self.telemetry.audioSent {
                        self.telemetry.audioSent = true
                        self.recordDuplexIfReady()
                    }
                }
                guard !Task.isCancelled else { return }
                self?.fail(generation, "网络太慢，通话已结束，避免积压麦克风音频。")
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(generation, "无法继续传送语音，连接已中断。")
            }
        }
    }

    private func send(_ bytes: Data, to socket: AILiveConnection) async throws {
        try await socket.write(bytes)
    }

    func audioConfigurationChanged(_ engine: Any?) {
        guard connected, let generation = id, audio.ownsEngine(engine), !audio.isReconfiguring else { return }
        scheduleAudioRecovery(generation: generation)
    }

    var routeOptions: [AILiveRouteOption] { connected ? audio.routeOptions : [] }

    func selectRoute(_ route: AILiveRouteOption.ID) {
        guard connected, let generation = id, !audio.isReconfiguring else { return }
        do {
            try audio.selectRoute(route)
            status = "正在切换通话设备…"
            scheduleAudioRecovery(generation: generation)
        } catch {
            telemetry.outputRoute = audio.activeOutputRouteDescription
            status = "未能切换设备，请先连接支持通话的蓝牙耳机，或选择跟随系统。"
        }
    }

    func handleAudioRouteRecovery() {
        guard connected, let generation = id, !audio.isReconfiguring else { return }
        scheduleAudioRecovery(generation: generation)
    }

    private func scheduleAudioRecovery(generation: UUID) {
        audioRecoveryTask?.cancel()
        audioRecoveryTask = Task { @MainActor [weak self] in
            guard let self, self.id == generation, self.connected else { return }
            self.captureGate?.set(false)
            self.captureDeadline?.cancel()
            let recovered = await self.audio.reconfigureForRouteChange()
            guard !Task.isCancelled, self.id == generation, self.connected else { return }
            if recovered {
                self.captureGate?.set(!self.muted)
                self.telemetry.outputRoute = self.audio.activeOutputRouteDescription
                self.telemetry.micCaptured = false
                self.telemetry.audioSent = false
                self.awaitCapture(generation)
                self.callPhase = self.audio.hasPendingPlayback ? .speaking : .listening
                self.status = self.muted ? "麦克风已静音（音频路由已恢复）" : "音频设备已切换（\(self.telemetry.outputRoute)）· 请继续说话"
            } else {
                self.fail(generation, "音频设备切换后未能恢复麦克风，请点击重新连接。")
            }
        }
    }

    func toggleMute() {
        guard connected else { return }
        muted = !muted
        if muted { captureDeadline?.cancel() }
        else if let generation = id { telemetry.micCaptured = false; awaitCapture(generation) }
        captureGate?.set(!muted && !audio.isReconfiguring)
        status = muted ? "麦克风已静音" : "请继续说话"
    }

    private func awaitReply(_ generation: UUID) {
        replyDeadline?.cancel()
        let timeout = replyTimeout
        replyDeadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: timeout) } catch { return }
            self?.fail(generation, "等待语音回复超时。请检查网络和当前输出设备，重新连接。")
        }
    }

    private func awaitCapture(_ generation: UUID) {
        captureDeadline?.cancel()
        guard !muted else { return }
        // A valid first packet is not proof the stream is still flowing. Detect an
        // engine stall even when the WebSocket is healthy. Silence still sends PCM.
        lastTransmittedAt = DispatchTime.now().uptimeNanoseconds
        let timeout = captureIdleTimeout
        captureDeadline = Task { @MainActor [weak self] in
            var delay = timeout
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
                guard let self, !Task.isCancelled, self.id == generation, !self.muted else { return }
                let elapsed = DispatchTime.now().uptimeNanoseconds - self.lastTransmittedAt
                if elapsed >= timeout {
                    self.fail(generation, self.telemetry.micCaptured
                              ? "麦克风音频传输中断。请检查网络及音频设备后重新连接。"
                              : "未收到麦克风输入。请检查麦克风或蓝牙设备后重新连接。")
                    return
                }
                delay = timeout - elapsed
            }
        }
    }

    private func startConnectTimer(_ generation: UUID) {
        startedAt = DispatchTime.now().uptimeNanoseconds
        connectDeadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
            self?.fail(generation, "连接超时。请检查网络、实时语音模型及上游通道配置后重试。")
        }
    }

    private func fail(_ generation: UUID, _ reason: String) {
        guard id == generation else { return }
        hangUp(reason: reason, isFailure: true)
    }

    func hangUp(reason: String = "通话已结束", isFailure: Bool = false) {
        guard active || isFailure else { return }
        flushAssistantBuffer()
        if let connectedAt { lastDurationSeconds = min(600, max(0, Int(-connectedAt.timeIntervalSinceNow))) }
        id = nil
        reportTarget = nil
        reportStore = nil
        audioRecoveryTask?.cancel()
        audioRecoveryTask = nil
        captureGate?.set(false)
        captureGate = nil
        sender?.cancel()
        sender = nil
        capture?.finish()
        capture = nil
        audio.onPlaybackStarted = nil
        audio.onPlaybackDrained = nil
        audio.stop()
        socket?.close()
        socket = nil
        replyDeadline?.cancel()
        replyDeadline = nil
        captureDeadline?.cancel()
        captureDeadline = nil
        startupOrReader?.cancel()
        startupOrReader = nil
        connectDeadline?.cancel()
        connectDeadline = nil
        callDeadline?.cancel()
        callDeadline = nil
        output = nil
        cutItems.removeAll()
        userSpeaking = false
        connected = false
        muted = false
        active = false
        callPhase = isFailure ? .disconnected : .idle
        status = reason
        sessionInstructions = nil
        let save = onTranscriptReadyToSave
        onTranscriptReadyToSave = nil
        if !hasSavedCurrentCall && !fullTranscriptEntries.isEmpty {
            save?(fullTranscriptEntries)
        }
    }
}
