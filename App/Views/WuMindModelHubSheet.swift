// Extracted from WuMindView.swift (G3: split the 5.6k-line chat view file for faster incremental builds & review).
import Combine
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Flagship Multi-Provider Model, Verification & Capability Center

@MainActor
struct WuMindModelHubSheet: View {
    enum CapabilityTab: String, CaseIterable, Identifiable {
        case chat
        case image
        case video
        case voice

        var id: String { rawValue }
        var title: String {
            switch self {
            case .chat: return "对话"
            case .image: return "生图"
            case .video: return "视频"
            case .voice: return "语音"
            }
        }
        var icon: String {
            switch self {
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .image: return "photo.on.rectangle.angled"
            case .video: return "film.stack.fill"
            case .voice: return "phone.waveform.fill"
            }
        }
    }

    private enum ManagedQuickFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case thinking = "深度思考"
        case favorites = "收藏"
        case tested = "实测"
        var id: String { rawValue }
    }

    @ObservedObject var store: WuMindStore
    let onEditKey: (WuMindProvider, AICompatibleChatService?) -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onOpenWallet: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("wumind.favoriteManagedModels") private var favoriteManagedRaw = ""
    @State private var viewingProvider: WuMindProvider
    @State private var capabilityTab: CapabilityTab = .chat
    @State private var query = ""
    @State private var manualModelID = ""
    @State private var refreshing = false
    @State private var refreshError: String?
    @Environment(\.dynamicTypeSize) private var catalogTypeSize
    @Environment(\.verticalSizeClass) private var catalogHeight
    @State private var smokeRequest: WuMindModelOption?
    @State private var testingModelID: String?
    @State private var smokeDiagnosticBanner: String?
    @State private var showNonChatCatalog = false
    @State private var managedQuery = ""
    @State private var managedVendorFilter = "全部"
    @State private var managedQuickFilter: ManagedQuickFilter = .all
    @State private var order: YongModelHealth.Order = .standard
    @State private var checkingAccount = false
    @State private var checkMessage: String?
    @State private var cachedManagedList: [WuMindPricingItem] = []
    @State private var showAllManagedModels = false

    init(
        store: WuMindStore,
        onEditKey: @escaping (WuMindProvider, AICompatibleChatService?) -> Void,
        onOpenTool: @escaping (WuMindWorkspaceView.ToolboxDestination) -> Void,
        onOpenWallet: @escaping () -> Void
    ) {
        self.store = store
        self.onEditKey = onEditKey
        self.onOpenTool = onOpenTool
        self.onOpenWallet = onOpenWallet
        _viewingProvider = State(initialValue: store.selectedProvider)
    }

    @State private var showKlingSetup = false
    @State private var managedRefreshing = false
    @State private var managedRefreshError: String? = nil

    private var isDark: Bool { colorScheme == .dark }
    private var pageBg: Color { DS.Palette.background }
    private var cardBg: Color { DS.Palette.cardSurface }
    private var cardBorder: Color { DS.Palette.hairline }
    private var rimStroke: LinearGradient {
        LinearGradient(colors: [DS.Palette.rimTop, DS.Palette.rimBottom], startPoint: .top, endPoint: .bottom)
    }

    private var allProviderModels: [WuMindModelOption] {
        store.models(for: viewingProvider)
    }

    private var availableTextModels: [WuMindModelOption] {
        let base = allProviderModels.filter(\.supportsTextChat)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = q.isEmpty ? base : base.filter {
            $0.displayName.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q)
        }
        let activeProvider = store.selectedProvider
        let activeID = store.selectedModelID
        let passedIDs = Set(filtered.compactMap { m in
            store.smokeRecord(for: m.provider, modelID: m.id)?.status == .passed ? "\(m.provider.rawValue):\(m.id)" : nil
        })
        return filtered.sorted { lhs, rhs in
            let lActive = (activeProvider == lhs.provider && activeID == lhs.id)
            let rActive = (activeProvider == rhs.provider && activeID == rhs.id)
            if lActive != rActive { return lActive }
            let lPassed = passedIDs.contains("\(lhs.provider.rawValue):\(lhs.id)")
            let rPassed = passedIDs.contains("\(rhs.provider.rawValue):\(rhs.id)")
            if lPassed != rPassed { return lPassed }
            return false
        }
    }

    private var modelMetadataLayout: AnyLayout {
        catalogTypeSize > .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))
    }

    private var nonChatCatalogModels: [WuMindModelOption] {
        allProviderModels.filter { !$0.supportsTextChat }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Sleek Obsidian Segmented Capability & Channel Header
                VStack(spacing: 10) {
                    let columns = catalogTypeSize > .xLarge && catalogHeight != .compact ? 2 : 4
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
                        ForEach(CapabilityTab.allCases) { tab in
                            let active = capabilityTab == tab
                            Button {
                                Haptics.select()
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    capabilityTab = tab
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if catalogTypeSize <= .large {
                                        Image(systemName: tab.icon)
                                            .font(.caption.weight(.semibold))
                                            .accessibilityHidden(true)
                                    }
                                    Text(tab.title)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                }
                                .foregroundStyle(active ? (isDark ? Color.black : Color.white) : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(
                                    active
                                        ? (isDark ? Color(red: 0.94, green: 0.95, blue: 0.98) : Color.black)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .accessibilityIdentifier("wumind.models.tab.\(tab.rawValue)")
                        }
                    }
                    .padding(4)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(rimStroke, lineWidth: 0.85))

                    Group {
                        HStack(spacing: 4) {
                            ForEach(WuMindChannel.allCases) { ch in
                                let active = store.channel == ch
                                let accentColor: Color = ch == .managed ? DS.Palette.accent : viewingProvider.brandColor
                                Button {
                                    Haptics.select()
                                    store.setChannel(ch)
                                } label: {
                                    HStack(spacing: 5) {
                                        if !catalogTypeSize.isAccessibilitySize {
                                            Image(systemName: ch == .managed ? "bolt.shield.fill" : "key.fill")
                                                .font(.caption.weight(.semibold))
                                                .accessibilityHidden(true)
                                        }
                                        Text(ch == .managed ? "Yong 内置" : "自有通道")
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                    }
                                    .foregroundStyle(active ? .white : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(
                                        active
                                            ? AnyShapeStyle(LinearGradient(
                                                colors: [accentColor.blended(with: .white, 0.08), accentColor.blended(with: .black, 0.14)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ))
                                            : AnyShapeStyle(Color.clear),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .accessibilityIdentifier("wumind.channel.\(ch.rawValue)")
                            }
                        }
                        .padding(4)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(rimStroke, lineWidth: 0.85))

                        if store.channel == .ownAPI && capabilityTab == .chat {
                            HStack {
                                Text("服务商")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    ForEach(WuMindProvider.allCases) { provider in
                                        if provider == .openAI {
                                            ForEach(AICompatibleChatService.allCases) { service in
                                                Button(service.displayName) { chooseProvider(provider, service: service) }
                                            }
                                        } else {
                                            Button(provider.displayName) { chooseProvider(provider) }
                                        }
                                    }
                                } label: {
                                    let service = viewingProvider == .openAI
                                        ? AICompatibleChatService.matching(AIProviderEndpoints.baseURL(for: .openAI)) : nil
                                    Label(service?.displayName ?? viewingProvider.displayName, systemImage: "chevron.up.chevron.down")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(DS.Palette.cardElevated, in: Capsule())
                                        .overlay(Capsule().strokeBorder(rimStroke, lineWidth: 0.85))
                                }
                                .accessibilityIdentifier("wumind.provider.menu")
                            }
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, catalogHeight == .compact ? 2 : 10)
                .padding(.bottom, catalogHeight == .compact ? 4 : 12)
                .background(pageBg)

                Rectangle()
                    .fill(DS.Palette.hairline)
                    .frame(height: 0.6)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if store.channel == .managed && capabilityTab != .chat {
                            directoryHeader
                        }
                        switch capabilityTab {
                        case .chat:
                            if store.channel == .managed {
                                managedChatSection
                            } else {
                                ownAPIChatSection
                            }
                        case .image:
                            imageCapabilitySection
                        case .video:
                            videoCapabilitySection
                        case .voice:
                            voiceCapabilitySection
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .appBackground()
            }
            .alert(item: $smokeRequest) { candidate in
                Alert(title: Text("试跑 \(candidate.displayName)？"),
                      message: Text("将向 \(candidate.provider.displayName) 发送一次短测试请求。服务商可能按实际用量计费。"),
                      primaryButton: .default(Text("确认试跑")) {
                          guard candidate.provider == viewingProvider, testingModelID == nil else { return }
                          smokeTestModel(candidate)
                      },
                      secondaryButton: .cancel(Text("取消")))
            }
            .onChange(of: store.currentStorageOwnerID) { _ in
                smokeRequest = nil
                smokeDiagnosticBanner = nil
                refreshError = nil
            }
            .navigationTitle("Yong 模型与能力中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .sheet(isPresented: $showKlingSetup) {
                WuMindShortDramaAPISheet(focusedEngine: .kling, singleClip: true)
            }
            .task {
                recomputeManagedList()
                if store.channel == .managed { await refreshManagedModels(silent: true) }
            }
            .onChange(of: store.channel) { channel in
                if channel == .managed { Task { await refreshManagedModels(silent: true) } }
            }
            .onAppear {
                recomputeManagedList()
            }
            .onChange(of: managedQuery) { _ in recomputeManagedList() }
            .onChange(of: managedVendorFilter) { _ in recomputeManagedList() }
            .onChange(of: managedQuickFilter) { _ in recomputeManagedList() }
            .onChange(of: store.modelHealth) { _ in recomputeManagedList() }
            .onChange(of: store.managedSessionID) { _ in checkMessage = nil }
            .onChange(of: order) { _ in recomputeManagedList() }
            .onChange(of: favoriteManagedRaw) { _ in recomputeManagedList() }
            .onChange(of: store.managedCatalogModels) { _ in recomputeManagedList() }
            .onChange(of: store.managedSelectedModelID) { _ in recomputeManagedList() }
        }
    }

    private func directoryStatus(_ count: Int) -> some View {
        Text("本次登录已实测 \(count) 个对话型号")
            .font(.subheadline.weight(.semibold)).fixedSize(horizontal: true, vertical: false)
    }

    private var sortExplanation: String {
        switch order {
        case .standard: return "检查仅核对目录和账号。按本次登录的实际请求记录标记型号。"
        case .price: return "按输入 1,000、输出 500 个 Token 估价排序。实际费用取决于上下文和用量。"
        case .speed: return "按实测成功请求的首字耗时中位数排序，无样本的型号排后。"
        case .reliability: return "仅统计本次登录最近的请求。未核实型号的回复不记为通过。"
        }
    }

    private var checkButton: some View {
        Button {
            Task { await checkDirectoryAndWallet() }
        } label: {
            Label(checkingAccount ? "核对中" : "免费检查", systemImage: "checkmark.shield")
                .font(.subheadline).frame(minHeight: 44)
        }
        .disabled(checkingAccount || managedRefreshing || !store.hasGatewayURL)
        .accessibilityHint("只核对当前账号和各类目录，不发送生成请求")
    }

    private func isFeaturedFlagshipModel(_ item: WuMindPricingItem) -> Bool {
        let lower = item.id.lowercased()
        let keys = ["gpt-5", "gpt-4.1", "o3", "claude-4", "claude-sonnet-4", "claude-opus-4", "gemini-2.5", "deepseek-r1", "deepseek-v3", "deepseek-chat", "deepseek-reasoner", "grok-4", "qwen3"]
        return keys.contains(where: { lower.contains($0) })
    }

    private func recomputeManagedList() {
        let allManaged = store.enabledManagedModels
        let favs = favoriteManagedIDs
        let activeID = store.activeManagedModel?.id
        let trimmedQuery = managedQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let records = store.modelHealth.results(.chat)
        var filtered = allManaged.filter { item in
            if managedVendorFilter != "全部" && managedVendorLabel(item) != managedVendorFilter {
                return false
            }
            switch managedQuickFilter {
            case .all: break
            case .tested: if records[item.id]?.last.outcome != .delivered { return false }
            case .thinking: if !item.supportsThinking { return false }
            case .favorites: if !favs.contains(item.id) { return false }
            }
            if !trimmedQuery.isEmpty {
                return item.displayName.lowercased().contains(trimmedQuery)
                    || item.id.lowercased().contains(trimmedQuery)
                    || item.provider.lowercased().contains(trimmedQuery)
            }
            return true
        }
        filtered.sort { lhs, rhs in
            let a = YongModelHealth.rank(lhs, order: order, result: records[lhs.id])
            let b = YongModelHealth.rank(rhs, order: order, result: records[rhs.id])
            if a != b { return a < b }
            let lAct = (activeID == lhs.id)
            let rAct = (activeID == rhs.id)
            if lAct != rAct { return lAct }
            let lFav = favs.contains(lhs.id)
            let rFav = favs.contains(rhs.id)
            if lFav != rFav { return lFav }
            let lFeat = isFeaturedFlagshipModel(lhs)
            let rFeat = isFeaturedFlagshipModel(rhs)
            if lFeat != rFeat { return lFeat }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
        cachedManagedList = filtered
    }

    private func checkDirectoryAndWallet() async {
        guard !checkingAccount, !managedRefreshing else { return }
        let session = store.managedSessionID
        checkingAccount = true
        checkMessage = nil
        defer { checkingAccount = false }
        await refreshManagedModels(silent: false)
        guard session == store.managedSessionID, !Task.isCancelled else { return }
        do {
            try await store.verifyExistingWallet()
            guard session == store.managedSessionID, !Task.isCancelled else { return }
            checkMessage = "账号已核对 · " + directorySummary
        } catch {
            guard session == store.managedSessionID, !Task.isCancelled else { return }
            checkMessage = "账号未确认，请在「账号与数据」核验原账号。未新建账号。"
        }
    }

    private var directorySummary: String {
        let models = store.callableCatalogModels
        let pictures = models.filter { $0.capabilities.contains("text_to_image") }.count
        let videos = models.filter { $0.capabilities.contains("video") }.count
        let voice = models.filter { $0.capabilities.contains("realtime_voice") }.count
        let origin = managedRefreshError == nil ? "目录" : "缓存"
        return "\(origin) · 对话 \(store.enabledManagedModels.count) · 生图 \(pictures) · 视频 \(videos) · 语音 \(voice)"
    }

    private func refreshManagedModels(silent: Bool) async {
        guard !managedRefreshing, store.hasGatewayURL else { return }
        managedRefreshing = true
        if !silent { managedRefreshError = nil }
        defer { managedRefreshing = false; recomputeManagedList() }
        do {
            try await store.syncManagedGatewayConfig()
            managedRefreshError = nil
        } catch is CancellationError {
            return
        } catch {
            managedRefreshError = store.callableCatalogModels.isEmpty
                ? "目录加载失败，请检查网络后重试。"
                : "目录刷新失败，正在显示上次同步的型号和价格。"
        }
    }

    private var catalogNotice: String? {
        if let managedRefreshError { return managedRefreshError }
        if !store.hasGatewayURL { return "内置服务尚未配置，请联系管理员。" }
        if managedRefreshing { return nil }
        switch store.managedConfig.testingCatalogStatus {
        case "denied": return "服务商拒绝了模型目录请求，请联系管理员检查授权。"
        case "unreachable", "unavailable", "invalid", "empty":
            return "上游目录暂时不可读，请稍后刷新。"
        case "limited": return "服务商只返回了有限的型号，请联系管理员核对权限。"
        default: return nil
        }
    }

    private var directoryHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("内置模型目录").font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    Task { await refreshManagedModels(silent: false) }
                } label: {
                    Label(managedRefreshing ? "同步中" : "刷新目录", systemImage: "arrow.clockwise")
                        .font(.subheadline).frame(minHeight: 44)
                }
                .disabled(managedRefreshing || !store.hasGatewayURL)
            }
            if let catalogNotice {
                Text(catalogNotice).foregroundStyle(DS.Palette.danger)
            } else {
                Text("价格按所选型号显示，目录上架不代表已完成付费实测。")
                    .foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    private var favoriteManagedIDs: Set<String> {
        Set(favoriteManagedRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private func toggleFavoriteManaged(_ id: String) {
        var set = favoriteManagedIDs
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        favoriteManagedRaw = set.sorted().joined(separator: ",")
        Haptics.select()
    }

    private func managedVendorLabel(_ item: WuMindPricingItem) -> String {
        let raw = "\(item.provider) \(item.id)".lowercased()
        if raw.contains("openai") || raw.contains("gpt") || raw.hasPrefix("o3") || raw.hasPrefix("o4") { return "OpenAI" }
        if raw.contains("anthropic") || raw.contains("claude") { return "Claude" }
        if raw.contains("google") || raw.contains("gemini") { return "Gemini" }
        if raw.contains("deepseek") { return "DeepSeek" }
        if raw.contains("qwen") { return "Qwen" }
        if raw.contains("kimi") || raw.contains("moonshot") { return "Kimi" }
        if raw.contains("grok") || raw.contains("xai") { return "Grok" }
        return "其他"
    }

    // MARK: - Managed Channel Models

    private var managedChatSection: some View {
        let allManaged = store.enabledManagedModels
        let favs = favoriteManagedIDs
        let activeID = store.activeManagedModel?.id
        let vendorChoices = ["全部", "OpenAI", "Claude", "Gemini", "DeepSeek", "Qwen", "Kimi", "Grok", "其他"]
        let trimmedQuery = managedQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isDefaultUnfiltered = trimmedQuery.isEmpty && managedVendorFilter == "全部" && managedQuickFilter == .all
        let managedList = cachedManagedList
        let reports = store.modelHealth.results(.chat)
        let verified = allManaged.filter { reports[$0.id]?.last.outcome == .delivered }.count
        let visibleList: [WuMindPricingItem] = (isDefaultUnfiltered && !showAllManagedModels && managedList.count > 24)
            ? Array(managedList.prefix(24))
            : managedList
        let hiddenCount = max(0, managedList.count - visibleList.count)

        return LazyVStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.tap()
                onOpenWallet()
            } label: {
                HStack(spacing: 12) {
                    IconBadge(icon: "creditcard.fill", color: DS.Palette.accent, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("钱包与用量")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(YongModelHealth.wallet(verified: store.managedAccountStatus != nil, exempt: store.isBillingExempt, balance: store.managedBalanceYuan))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(store.managedAccountStatus == nil ? "待核对" : (store.managedBalanceYuan.map { String(format: "¥%.2f", $0) } ?? "余额未知"))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .card(padding: 13)
            }
            .buttonStyle(PressableStyle())

            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack { directoryStatus(verified); Spacer(); checkButton }
                    VStack(alignment: .leading) {
                        Text("本次登录已实测 \(verified) 个对话型号").font(.subheadline)
                        checkButton
                    }
                }
                if let checkMessage {
                    Text(checkMessage).font(.caption).foregroundStyle(.secondary)
                }
                if let updated = store.directoryUpdatedAt {
                    Text("目录同步于 " + updated.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if allManaged.count > 4 || !isDefaultUnfiltered {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索模型或服务商", text: $managedQuery)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("wumind.managed.search")
                    if !managedQuery.isEmpty {
                        Button {
                            managedQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(cardBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(rimStroke, lineWidth: 0.75))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(vendorChoices, id: \.self) { vendor in
                            let selected = managedVendorFilter == vendor
                            Button {
                                Haptics.select()
                                managedVendorFilter = vendor
                            } label: {
                                Text(vendor)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? DS.Palette.accent : cardBg, in: Capsule())
                                    .overlay(Capsule().strokeBorder(selected ? Color.clear : DS.Palette.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ManagedQuickFilter.allCases) { f in
                        let active = managedQuickFilter == f
                        Button {
                            Haptics.select()
                            managedQuickFilter = f
                        } label: {
                            Text(f.rawValue)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(active ? DS.Palette.accent : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? DS.Palette.accent.opacity(0.14) : cardBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Menu {
                        Picker("排序方式", selection: $order) {
                            ForEach(YongModelHealth.Order.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } label: {
                        Label(order.rawValue, systemImage: "arrow.up.arrow.down")
                            .font(.subheadline).frame(minHeight: 44)
                    }
                }
                }
            }

            HStack {
                Text(hiddenCount > 0
                     ? "精选推荐 \(visibleList.count) 个（共 \(managedList.count) 个上架）"
                     : "对话目录（\(managedList.count) / \(allManaged.count)）")
                    .font(DS.Font.overline)
                    .foregroundStyle(.secondary)
                Spacer()
                if store.hasGatewayURL {
                    Button {
                        Haptics.tap()
                        Task {
                            await refreshManagedModels(silent: false)
                            recomputeManagedList()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if managedRefreshing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            Text(managedRefreshing ? "同步中" : "刷新目录")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(DS.Palette.cardElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(cardBorder, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .disabled(managedRefreshing)
                    .accessibilityIdentifier("wumind.managed.refreshCatalog")
                }
            }
            .padding(.horizontal, 4)

            if let catalogNotice {
                Text(catalogNotice)
                    .font(.caption)
                    .foregroundStyle(DS.Palette.danger)
                    .padding(.horizontal, 4)
            }

            if !store.managedSelectedModelID.isEmpty && store.activeManagedModel == nil && !managedRefreshing {
                Label("上次选择的型号已不在目录中，请重新选择。", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            Text(sortExplanation).font(.caption).foregroundStyle(.secondary)
            ForEach(visibleList) { item in
                let active = activeID == item.id
                let isFav = favs.contains(item.id)
                HStack(spacing: 8) {
                    Button {
                        toggleFavoriteManaged(item.id)
                    } label: {
                        Image(systemName: isFav ? "star.fill" : "star")
                            .font(.subheadline)
                            .foregroundStyle(isFav ? DS.Palette.warning : Color.secondary.opacity(0.45))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isFav ? "取消收藏" : "收藏模型")

                    Button {
                        Haptics.select()
                        guard store.enabledManagedModels.contains(item) else {
                            recomputeManagedList()
                            managedRefreshError = "目录或价格已更新，请核对后重新选择。"
                            return
                        }
                        store.selectManagedModel(item)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                modelMetadataLayout {
                                    Text(item.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                    Text(managedVendorLabel(item))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(DS.Palette.surfaceSunken, in: Capsule())
                                    if item.supportsThinking {
                                        Text("推理")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(DS.Palette.info)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(DS.Palette.info.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(reports[item.id]?.text ?? "待实测")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(reports[item.id]?.last.outcome == .delivered ? Color.green : Color.secondary)
                                if order == .price, let fee = YongModelHealth.estimate(item) {
                                    Text(String(format: "示例 ¥%.4f", fee)).font(.caption.monospacedDigit())
                                }
                                if item.displayName != item.id {
                                    Text(item.id)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                }
                                Text("输入 ¥\(String(format: "%.2f", item.inputPricePerMillion)) · 输出 ¥\(String(format: "%.2f", item.outputPricePerMillion)) / 百万 Token")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(active ? DS.Palette.accent : Color.secondary.opacity(0.42))
                                .font(.title3)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 11)
                .background(active ? DS.Palette.cardElevated : cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(active ? DS.Palette.accent.opacity(0.68) : cardBorder, lineWidth: active ? 1.3 : 0.8)
                )
            }

            if hiddenCount > 0 {
                Button {
                    Haptics.tap()
                    showAllManagedModels = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down.circle")
                        Text("展开全部 \(managedList.count) 个模型（还有 \(hiddenCount) 个）")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(DS.Palette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.Palette.accent.opacity(0.32), lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else if isDefaultUnfiltered && showAllManagedModels && managedList.count > 24 {
                Button {
                    Haptics.tap()
                    showAllManagedModels = false
                } label: {
                    Text("仅显示精选推荐（收起列表）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }

            if managedList.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(trimmedQuery.isEmpty && managedVendorFilter == "全部" && managedQuickFilter == .all ? (managedRefreshing ? "正在同步目录…" : "当前暂无对话模型") : "未找到匹配的模型")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if trimmedQuery.isEmpty && managedVendorFilter == "全部" && managedQuickFilter == .all && store.hasGatewayURL {
                        Button {
                            Haptics.tap()
                            Task {
                                await refreshManagedModels(silent: false)
                                recomputeManagedList()
                            }
                        } label: {
                            Label("刷新目录", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(DS.Palette.cardElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(cardBorder, lineWidth: 0.85))
                        }
                        .buttonStyle(.plain)
                        .disabled(managedRefreshing)
                    }
                }
                .card(padding: 14)
            }
        }
    }

    private func chooseProvider(_ provider: WuMindProvider, service: AICompatibleChatService? = nil) {
        Haptics.select()
        refreshError = nil
        smokeDiagnosticBanner = nil
        query = ""
        manualModelID = ""
        if let service, Keychain.providerChatAPIKey(.openAI, baseURL: service.baseURL) != nil {
            store.activateOwnEndpoint(service.baseURL, for: .openAI)
        } else if service != nil || !provider.hasKey {
            onEditKey(provider, service)
            return
        }
        store.selectProvider(provider)
        viewingProvider = provider
    }

    // MARK: - Own-API Full Searchable Chat Models + Live Smoke Test

    private var ownAPIChatSection: some View {
        let ver = store.verification(for: viewingProvider)
        let currentHost = store.resolvedHost(for: viewingProvider)
        let verifiedCount = store.verifiedModelCount(for: viewingProvider)
        let totalChatCount = allProviderModels.filter(\.supportsTextChat).count

        return LazyVStack(alignment: .leading, spacing: 12) {
            // Provider Status & Honest Separation Card (Catalog Readable vs Smoke Verified)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    WuMindIconBadge(icon: viewingProvider.iconName, color: viewingProvider.brandColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(viewingProvider.displayName)
                                .font(.headline)
                            Text(ver?.badgeText ?? "未配置")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(ver?.dotColor ?? .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background((ver?.dotColor ?? Color.secondary).opacity(0.14), in: Capsule())
                        }
                        Text("请求域名：\(currentHost)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(viewingProvider.brandColor)
                    }
                    Spacer(minLength: 4)
                    Button(viewingProvider.hasKey ? "配置 Key" : "填写 Key") {
                        store.selectProvider(viewingProvider)
                        onEditKey(viewingProvider, nil)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(viewingProvider.brandColor, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wumind.models.editKey")
                }

                Text("当前模型 · \(store.selectedModelName)")
                    .font(.footnote.weight(.medium))
                if verifiedCount > 0 {
                    Text("已试跑 \(verifiedCount) 个模型").font(.caption).foregroundStyle(.secondary)
                }

                if viewingProvider != .deepSeek && viewingProvider.hasKey {
                    HStack(spacing: 8) {
                        Button {
                            fetchModels(for: viewingProvider)
                        } label: {
                            HStack(spacing: 6) {
                                if refreshing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption.weight(.bold))
                                }
                                Text(totalChatCount == 0 ? "拉取全部模型目录" : "刷新全部目录")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(viewingProvider.brandColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(viewingProvider.brandColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(refreshing)

                        Spacer()

                        if !nonChatCatalogModels.isEmpty {
                            Text("另含 \(nonChatCatalogModels.count) 个非聊天模型")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    DisclosureGroup("高级设置") {
                        HStack(spacing: 8) {
                            TextField("自定义模型 ID", text: $manualModelID)
                                .font(.footnote)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Button("使用") {
                                let trimmed = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                Haptics.select()
                                store.addManualModel(trimmed, for: viewingProvider)
                                manualModelID = ""
                                dismiss()
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.secondary.opacity(0.35) : viewingProvider.brandColor,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .buttonStyle(.plain)
                            .disabled(manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }

                if let refreshError {
                    Text(refreshError)
                        .font(.caption)
                        .foregroundStyle(DS.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let smokeDiagnosticBanner {
                    Text(smokeDiagnosticBanner)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))

            // Instant Full-Catalog Search Box (No truncation!)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("搜索全部 \(totalChatCount) 个聊天模型（完整显示不截断）", text: $query)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("wumind.models.search")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(cardBg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))

            // Full Un-Truncated Chat Model List
            if !viewingProvider.hasKey && viewingProvider != .deepSeek {
                Text("点击「填写 Key」保存服务商密钥，即可用预设模型开始对话。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            } else if availableTextModels.isEmpty {
                Text(query.isEmpty
                     ? "点击上方「拉取全部模型目录」查看全部模型，或直接手动输入模型编号。"
                     : "未找到包含「\(query)」的聊天模型。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            } else {
                Text("全部聊天模型（共显示 \(availableTextModels.count) / \(totalChatCount) 个）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                ForEach(availableTextModels) { model in
                    chatModelRow(model)
                }
            }

            // Expandable Non-Chat Catalog Visibility (so nothing is ever mysteriously hidden!)
            if !nonChatCatalogModels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showNonChatCatalog.toggle()
                        }
                    } label: {
                        HStack {
                            Label("目录中另有 \(nonChatCatalogModels.count) 个非聊天模型（出图 / 语音 / 向量）", systemImage: "info.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: showNonChatCatalog ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    if showNonChatCatalog {
                        Text("出图与实时语音模型使用独立协议，不在普通文字聊天接口调用；请切换到顶部「图像生成」或「实时语音」标签进入专用工坊。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(nonChatCatalogModels) { item in
                            HStack(spacing: 8) {
                                Text(item.id)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                Spacer()
                                Text(capabilityBadgeTitle(item.capability))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.12), in: Capsule())
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(12)
                .background(cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))
            }
        }
    }

    private func chatModelRow(_ model: WuMindModelOption) -> some View {
        let isActive = store.selectedProvider == model.provider && store.selectedModelID == model.id
        let smoke = store.smokeRecord(for: model.provider, modelID: model.id)
        let isTesting = testingModelID == model.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    Haptics.select()
                    store.selectModel(model)
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(smoke?.dotColor ?? Color.blue.opacity(0.65))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            modelMetadataLayout {
                                Text(model.displayName)
                                    .font(.subheadline.weight(isActive ? .bold : .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                if isActive {
                                    Text("当前")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(viewingProvider.brandColor, in: Capsule())
                                }
                            }
                            modelMetadataLayout {
                                if model.displayName != model.id {
                                    Text(model.id)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(catalogTypeSize.isAccessibilitySize ? nil : 2)
                                }
                                Text(smoke?.badgeText ?? "待试跑")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(smoke?.dotColor ?? .blue)
                            }
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if viewingProvider.hasKey {
                    Button {
                        Haptics.tap()
                        smokeRequest = model
                    } label: {
                        HStack(spacing: 4) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: smoke?.status == .passed ? "checkmark.seal.fill" : "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            Text(isTesting ? "测中" : "试跑")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(smoke?.status == .passed ? Color.green : viewingProvider.brandColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            (smoke?.status == .passed ? Color.green : viewingProvider.brandColor).opacity(0.13),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(testingModelID != nil)
                }
            }

            if let smoke, smoke.status == .failed {
                Text("上次失败：\(smoke.errorCode.map { "\($0) · " } ?? "")\(smoke.detail)")
                    .font(.caption2)
                    .foregroundStyle(DS.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isActive ? DS.Palette.cardElevated : cardBg, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    isActive
                        ? LinearGradient(colors: [viewingProvider.brandColor.opacity(0.75), viewingProvider.brandColor.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                        : rimStroke,
                    lineWidth: isActive ? 1.35 : 0.85
                )
        )
    }

    // MARK: - Dedicated Image Generation Entrance

    private var imageCapabilitySection: some View {
        let snapshot = AIProviderEndpoints.currentImageCredentialSnapshot(store: store)
        let routeLabel: String = {
            if snapshot.useManagedGateway {
                return AIImageRouteKind.managedGateway.badgeText
            }
            if snapshot.ownPreference != .directVendor, snapshot.aihubmixConnection != nil {
                return AIImageRouteKind.ownAIHubMix.badgeText
            }
            return AIImageRouteKind.ownDirectVendor.badgeText
        }()
        let managedImages = store.enabledManagedImageModels
        let readyCount = snapshot.useManagedGateway ? managedImages.count : AIImageTool.models.filter {
            AIImageStudioAvailability.evaluate(model: $0, hasReferenceImage: false, snapshot: snapshot).isReady
        }.count
        let totalCount = snapshot.useManagedGateway ? managedImages.count : AIImageTool.models.count

        return VStack(alignment: .leading, spacing: 12) {
            LabeledContent(routeLabel) {
                Text("可用 \(readyCount) / \(totalCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .font(DS.Font.callout)
            .card(padding: DS.Space.m)

            if snapshot.useManagedGateway {
                ForEach(managedImages) { item in
                    Button {
                        Haptics.tap()
                        UserDefaults.standard.set(item.id, forKey: "wumind.imageStudio.modelID")
                        onOpenTool(.image)
                    } label: {
                        HStack(spacing: 12) {
                            IconBadge(icon: "wand.and.stars", color: .purple, size: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.displayName)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                Text(store.modelHealth.results(.image)[item.id]?.text ?? "待实测")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text("\(item.id) · ¥\(String(format: "%.3f", item.unitPriceYuan))/张")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Text("进入画室")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.purple, in: Capsule())
                        }
                        .card(padding: 13)
                    }
                    .buttonStyle(PressableStyle())
                }
            }

            ForEach(snapshot.useManagedGateway ? [] : AIImageTool.models) { item in
                let availability = AIImageStudioAvailability.evaluate(
                    model: item,
                    hasReferenceImage: false,
                    snapshot: snapshot
                )
                let isReady = availability.isReady
                let isGatewayConfigInvalid: Bool = {
                    if case .managedGatewayConfigInvalid = availability { return true }
                    return false
                }()
                let subtitleText: String = {
                    if case .ready(_, _, let detail, _, _) = availability {
                        return "\(item.id) · \(detail)"
                    }
                    if case .managedGatewayConfigInvalid = availability {
                        return "\(item.id) · Yong 网关地址无效或未配置（不读本机 Key）"
                    }
                    if case .managedModelNotEnabled = availability {
                        return "\(item.id) · Yong 内置暂未开通"
                    }
                    return "\(item.provider.displayName) · \(item.id)"
                }()

                Button {
                    Haptics.tap()
                    UserDefaults.standard.set(item.id, forKey: "wumind.imageStudio.modelID")
                    onOpenTool(.image)
                } label: {
                    HStack(spacing: 12) {
                        IconBadge(icon: "wand.and.stars", color: isReady ? .purple : (isGatewayConfigInvalid ? .orange : .secondary), size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.displayName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(subtitleText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Text(availability.modelCenterPillTitle)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(isReady ? Color.white : (isGatewayConfigInvalid ? Color.orange : (snapshot.useManagedGateway ? Color.secondary : Color.orange)))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isReady
                                    ? Color.purple
                                    : (isGatewayConfigInvalid ? Color.orange.opacity(0.14) : (snapshot.useManagedGateway ? Color.secondary.opacity(0.14) : Color.orange.opacity(0.14))),
                                in: Capsule()
                            )
                    }
                    .card(padding: 13)
                }
                .buttonStyle(PressableStyle())
            }

            if snapshot.useManagedGateway && managedImages.isEmpty {
                Text(managedRefreshing ? "正在同步生图目录…" : "当前暂无内置生图模型。请刷新或手动选择自有通道。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .card(padding: 13)
            }
        }
    }

    // MARK: - Dedicated Video Generation Entrance

    private var videoCapabilitySection: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            if store.channel == .managed {
                let list = store.enabledManagedVideoModels
                Text(managedRefreshing && list.isEmpty ? "正在同步视频目录…" : "内置视频 · \(list.count) 个型号")
                    .font(.subheadline.weight(.semibold))
                if list.isEmpty && !managedRefreshing {
                    Text("当前暂无内置视频型号。使用个人凭据时，请在上方选择自有通道。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(list) { item in
                    videoRow(title: item.displayName, detail: item.id + " · " + itemPrice(item)) {
                        guard store.channel == .managed, store.enabledManagedVideoModels.contains(item) else { return }
                        AIVideoStudioSessionStore.shared.managedSelectedVideoID = item.id
                        onOpenTool(.video)
                    }
                }
            } else {
                Button {
                    showKlingSetup = true
                } label: {
                    Label("可灵官方凭据与画质", systemImage: "key")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("wumind.models.kling.setup")
                Text("可灵官方 · 与短剧共用本机凭据").font(.subheadline.weight(.semibold))
                ForEach(KlingOfficialVideoClient.modelIDs, id: \.self) { id in
                    videoRow(title: id, detail: "可灵官方直连 · 权限及费用以本人账号为准") {
                        guard store.channel == .ownAPI else { return }
                        AIVideoStudioSessionStore.shared.selectOfficialKling(id)
                        onOpenTool(.video)
                    }
                }
                Text("其他服务商与兼容接口").font(.subheadline.weight(.semibold))
                let own = AIVideoTool.videoChoices(discovered: AIVideoStudioSessionStore.shared.discoveredModels)
                ForEach(own, id: \.videoChoiceID) { item in
                    videoRow(title: item.displayName, detail: item.provider.displayName +
                             (item.requiresOpenAIRelay ? " 兼容接口 · " : " · ") + item.id) {
                        guard store.channel == .ownAPI else { return }
                        AIVideoStudioSessionStore.shared.selectOwnModel(item)
                        UserDefaults.standard.set(item.id, forKey: "wumind.video.lastModelID")
                        onOpenTool(.video)
                    }
                }
            }
        }
    }

    private func itemPrice(_ item: WuMindCatalogModel) -> String {
        let unit = item.pricingMode == "per_second" ? "秒起" : "条"
        let status = store.modelHealth.results(.video)[item.id]?.text ?? "待实测"
        return String(format: "¥%.4f / ", item.unitPriceYuan) + unit + " · " + status
    }

    private func videoRow(title: String, detail: String, open: @escaping () -> Void) -> some View {
        Button {
            guard !AIVideoStudioSessionStore.shared.isGenerating else {
                ToastCenter.shared.show("请等待当前视频任务结束后再切换型号。", style: .info)
                return
            }
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 12) {
                IconBadge(icon: "film.fill", color: DS.Palette.accent, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .card(padding: 13)
        }.buttonStyle(PressableStyle())
    }

    // MARK: - Dedicated Realtime Voice Entrance

    private var voiceCapabilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(store.channel == .managed ? "内置通道" : "自有通道", systemImage: "waveform")
                .font(DS.Font.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            let choices = AILiveProtocol.voiceModels(managed: store.channel == .managed,
                config: store.managedConfig, catalog: store.callableCatalogModels)
            if choices.isEmpty {
                Text("暂无已上架的实时通话型号，请刷新目录。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(choices) { item in
                Button {
                    Haptics.tap()
                    guard AILiveCallView.selectNextModel(id: item.id, managed: store.channel == .managed) else { return }
                    onOpenTool(.live)
                } label: {
                    HStack(spacing: 12) {
                        IconBadge(icon: "waveform.circle.fill", color: .teal, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.displayName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            if store.channel == .managed {
                                Text(store.modelHealth.results(.voice)[item.id]?.text ?? "待实测")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text("OpenAI Realtime · \(item.id)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("进入通话")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.teal, in: Capsule())
                    }
                    .card(padding: 13)
                }
                .buttonStyle(PressableStyle())
            }

            Button {
                Haptics.tap()
                onOpenTool(.speech)
            } label: {
                HStack(spacing: 12) {
                    IconBadge(icon: "mic.fill", color: .indigo, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("语音合成与录音转写（TTS / STT）")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("支持 Yong 内置通道 · 离线系统朗读 · 自有 Key")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .card(padding: 13)
            }
            .buttonStyle(PressableStyle())
        }
    }

    private func capabilityBadgeTitle(_ cap: AIProviderModel.Capability) -> String {
        switch cap {
        case .chat: return "文字对话"
        case .image: return "图像生成"
        case .realtimeVoice: return "实时语音"
        case .audio: return "音频 / 转写"
        case .other: return "专用工具"
        }
    }

    private func fetchModels(for provider: WuMindProvider) {
        guard !refreshing, let mp = provider.multiProvider, let key = provider.apiKey() else { return }
        refreshing = true
        refreshError = nil
        let account = store.managedSessionID
        let endpoint = AIProviderEndpoints.baseURL(for: mp)
        Task { @MainActor in
            @MainActor func current() -> Bool {
                account == store.managedSessionID && endpoint == AIProviderEndpoints.baseURL(for: mp)
                    && provider.apiKey() == key && store.channel == .ownAPI && provider == viewingProvider
            }
            defer { refreshing = false }
            guard current() else { return }
            do {
                let probe = try await MultiProviderAIClient().probeAndListModels(
                    provider: mp,
                    apiKey: key,
                    baseURL: endpoint
                )
                guard current() else { return }
                store.updateCachedModels(probe.models, for: provider, verifiedHost: probe.host)
                if probe.models.filter(\.supportsTextChat).isEmpty {
                    refreshError = "服务商（\(probe.host)）目录可读，但未返回标准文字对话模型，可在上方手动输入模型编号后点「试跑」。"
                }
            } catch let diag as AIProviderDiagnosticError {
                guard current() else { return }
                refreshError = diag.errorDescription
                store.markProviderFailed(provider, host: diag.host, summary: diag.shortBadgeSummary)
            } catch {
                guard current() else { return }
                let host = store.resolvedHost(for: provider)
                refreshError = "\((error as? LocalizedError)?.errorDescription ?? "未能获取模型列表。")\n[请求域名：\(host)]"
                store.markProviderFailed(provider, host: host, summary: "\(host) · 连接失败")
            }
        }
    }

    private func smokeTestModel(_ model: WuMindModelOption) {
        guard testingModelID == nil, let key = model.provider.apiKey() else { return }
        testingModelID = model.id
        smokeDiagnosticBanner = nil
        let account = store.managedSessionID
        let connection = model.provider.currentConnectionID
        Task { @MainActor in
            defer { testingModelID = nil }
            @MainActor func current() -> Bool {
                store.managedSessionID == account && store.channel == .ownAPI && model.provider == viewingProvider
                && model.provider.currentConnectionID == connection && model.provider.apiKey() == key
            }
            guard current() else { return }
            if model.provider == .deepSeek {
                do {
                    let probe = try await MultiProviderAIClient().probeModelChat(
                        provider: .openAI,
                        model: AIProviderModel(id: model.id, displayName: model.displayName, supportsTextChat: true),
                        apiKey: key,
                        baseURL: "https://api.deepseek.com/v1"
                    )
                    guard current() else { return }
                    store.markModelSmokePassed(.deepSeek, modelID: model.id, host: probe.host, endpointPath: probe.endpointPath, latencyMs: probe.latencyMs)
                    smokeDiagnosticBanner = "试跑成功：\(model.id)（\(probe.host)\(probe.endpointPath) · \(probe.latencyMs)ms）"
                    Haptics.success()
                } catch let diag as AIProviderDiagnosticError {
                    guard current() else { return }
                    store.markModelSmokeFailed(.deepSeek, modelID: model.id, host: diag.host, httpStatus: diag.httpStatus, errorCode: diag.errorCode, detail: diag.sanitizedDetail ?? diag.shortBadgeSummary)
                    smokeDiagnosticBanner = "\(model.id) 试跑失败：\(diag.errorDescription ?? diag.shortBadgeSummary)"
                    Haptics.warning()
                } catch {
                    let msg = (error as? LocalizedError)?.errorDescription ?? "试跑失败"
                    guard current() else { return }
                    store.markModelSmokeFailed(.deepSeek, modelID: model.id, host: "api.deepseek.com", httpStatus: nil, errorCode: nil, detail: msg)
                    smokeDiagnosticBanner = "\(model.id) 试跑失败：\(msg)"
                    Haptics.warning()
                }
                return
            }

            guard let mp = model.provider.multiProvider else { return }
            let baseURL = AIProviderEndpoints.baseURL(for: mp)
            do {
                let probe = try await MultiProviderAIClient().probeModelChat(
                    provider: mp,
                    model: AIProviderModel(id: model.id, displayName: model.displayName, supportsTextChat: true),
                    apiKey: key,
                    baseURL: baseURL
                )
                guard current() else { return }
                store.markModelSmokePassed(model.provider, modelID: model.id, host: probe.host, endpointPath: probe.endpointPath, latencyMs: probe.latencyMs)
                smokeDiagnosticBanner = "试跑成功：\(model.id)（\(probe.host)\(probe.endpointPath) · \(probe.latencyMs)ms）"
                Haptics.success()
            } catch let diag as AIProviderDiagnosticError {
                guard current() else { return }
                store.markModelSmokeFailed(
                    model.provider,
                    modelID: model.id,
                    host: diag.host,
                    httpStatus: diag.httpStatus,
                    errorCode: diag.errorCode,
                    detail: diag.sanitizedDetail ?? diag.shortBadgeSummary
                )
                smokeDiagnosticBanner = "\(model.id) 试跑失败：\(diag.errorDescription ?? diag.shortBadgeSummary)"
                Haptics.warning()
            } catch {
                let host = store.resolvedHost(for: model.provider)
                let msg = (error as? LocalizedError)?.errorDescription ?? "调用失败"
                guard current() else { return }
                store.markModelSmokeFailed(model.provider, modelID: model.id, host: host, httpStatus: nil, errorCode: nil, detail: msg)
                smokeDiagnosticBanner = "\(model.id) 试跑失败（\(host)）：\(msg)"
                Haptics.warning()
            }
        }
    }
}
