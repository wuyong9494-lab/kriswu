import SwiftUI
import WebKit

/// 原始值班网站浏览器：支持一键直达手机版/电脑版、自动登录与「同步本页」即时写回各组工作内容与排班。
struct SiteView: View {
    var isSelected: Bool = true
    var onClose: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @StateObject private var mobileModel = WebModel()
    /// 懒创建电脑版 1440×900 WKWebView：只有用户点「切到电脑版」时才分配第二个 WebProcess，避免白占内存
    @State private var desktopModel: WebModel? = nil
    @State private var lastMobileAddress: String?
    @State private var lastDesktopAddress: String?
    @State private var showingWebLogin = false
    @State private var isDesktopMode = false
    @State private var syncingPage = false

    private var activeModel: WebModel {
        (isDesktopMode ? desktopModel : nil) ?? mobileModel
    }

    var body: some View {
        NavigationStack {
            SiteWebContent(
                model: activeModel,
                isDesktopMode: isDesktopMode,
                isSourceEmpty: store.settings.sourceURL.isEmpty,
                syncingPage: syncingPage,
                onClose: onClose.map { close in
                    {
                        triggerBackgroundNotesRefreshIfNeeded()
                        close()
                    }
                },
                onOpenLogin: { showingWebLogin = true },
                onReloadTarget: { loadTargetURL(force: true) },
                onToggleDesktop: toggleDesktopMode,
                onSyncPage: { Task { await syncCurrentPage() } }
            )
            .onAppear {
                syncCredentials()
                openConfiguredSiteIfNeeded()
            }
            .onDisappear {
                triggerBackgroundNotesRefreshIfNeeded()
            }
            .onChange(of: isSelected) { selected in
                if selected {
                    openConfiguredSiteIfNeeded()
                } else {
                    triggerBackgroundNotesRefreshIfNeeded()
                }
            }
            .onChange(of: store.settings.sourceURL) { _ in syncCredentials(); openConfiguredSiteIfNeeded() }
            .fullScreenCover(isPresented: $showingWebLogin) { WebLoginView() }
            .onChange(of: store.settings.sourceUsername) { _ in syncCredentials() }
            .onReceive(NotificationCenter.default.publisher(for: .keychainChanged)) { _ in syncCredentials() }
        }
    }

    private func syncCredentials() {
        let creds = (store.settings.sourceUsername, Keychain.dutyPassword(for: store.settings.sourceURL) ?? "", store.settings.sourceURL)
        mobileModel.credentials = creds
        desktopModel?.credentials = creds
    }

    private func ensureDesktopModel() -> WebModel {
        if let existing = desktopModel { return existing }
        let created = WebModel(userAgent: WebPageLoader.desktopUserAgent)
        created.credentials = (store.settings.sourceUsername, Keychain.dutyPassword(for: store.settings.sourceURL) ?? "", store.settings.sourceURL)
        desktopModel = created
        return created
    }

    private func toggleDesktopMode() {
        Haptics.tap()
        let previous = activeModel
        let targetDesktop = !isDesktopMode
        if targetDesktop { _ = ensureDesktopModel() }
        isDesktopMode = targetDesktop
        syncCredentials()
        Task {
            await previous.shareCookies()
            loadTargetURL(force: true)
        }
    }

    private func targetAddress() -> String {
        if isDesktopMode {
            let custom = store.settings.desktopNotesURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty { return custom }
            if let desktop = SyncService.desktopDutyURL(from: store.settings.sourceURL) {
                return desktop.absoluteString
            }
        }
        return store.settings.sourceURL
    }

    private func loadTargetURL(force: Bool) {
        let address = targetAddress()
        guard !address.isEmpty else { return }
        if isDesktopMode {
            let model = ensureDesktopModel()
            if force || address != lastDesktopAddress {
                lastDesktopAddress = address
                model.load(address)
            }
        } else {
            if force || address != lastMobileAddress {
                lastMobileAddress = address
                mobileModel.load(address)
            }
        }
    }

    private func openConfiguredSiteIfNeeded() {
        guard isSelected else { return }
        loadTargetURL(force: false)
    }

    private func syncCurrentPage() async {
        syncingPage = true
        defer { syncingPage = false }
        guard let html = await activeModel.html() else {
            ToastCenter.shared.show("未能读取当前页面", style: .warning)
            return
        }
        let today = DayKey.today
        let weekRoster = RosterExtractor.fromDesktopHTML(html, reference: today, matcher: store.matcher)
        if !weekRoster.isEmpty {
            store.mergeRoster(weekRoster, source: "desktop", authoritativeLeave: false)
        }
        // 按周表日期解析待休并只取 <= 今天最近一天，且以 live: false 写入，避免浏览历史周页面污染待休对账基线
        let restByDay = RestBalanceHistory.fromTable(HTMLText.tablesOnly(html), reference: today, matcher: store.matcher)
        if !restByDay.isEmpty {
            store.mergeRestHistory(restByDay)
            var latestBalances: [String: Int] = [:]
            for (name, days) in restByDay {
                if let latest = days.filter({ $0.key <= today }).max(by: { $0.key < $1.key }) {
                    latestBalances[name] = latest.value
                }
            }
            if !latestBalances.isEmpty {
                store.updateRestBalance(latestBalances, live: false)
            }
        } else {
            let balances = RosterExtractor.restBalances(HTMLText.toText(html), matcher: store.matcher)
            if !balances.isEmpty {
                store.updateRestBalance(balances, live: false)
            }
        }
        let notes = SyncService.groupNotes(fromHTML: html, reference: today)
        if !notes.isEmpty {
            await store.applyDesktopNotes(notes)
            ToastCenter.shared.show("已同步本页 \(notes.count) 个组的工作内容", style: .success)
        } else if !weekRoster.isEmpty {
            ToastCenter.shared.show("已同步本页 \(weekRoster.count) 人排班", style: .success)
        } else if store.canSync {
            await store.readDesktopNotesNow()
            ToastCenter.shared.show(store.settings.desktopNotesMessage ?? "已从电脑版同步", style: .info)
        } else {
            ToastCenter.shared.show("当前页面未识别到排班或各组工作内容", style: .warning)
        }
    }

    private func triggerBackgroundNotesRefreshIfNeeded() {
        guard activeModel.hasLoadedPage, store.canSync, store.settings.syncViaWeb,
              Date().timeIntervalSince(store.settings.lastDesktopNotesAttempt ?? .distantPast) > 60 else { return }
        let model = activeModel
        Task {
            await model.shareCookies()
            await store.readDesktopNotes(mayLogin: true, weeksBack: 0)
        }
    }
}

/// 观察当前激活 WebModel 的发布状态（支持懒创建电脑版 WebModel 同时保持工具栏按钮响应式更新）
private struct SiteWebContent: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ObservedObject var model: WebModel
    let isDesktopMode: Bool
    let isSourceEmpty: Bool
    let syncingPage: Bool
    let onClose: (() -> Void)?
    let onOpenLogin: () -> Void
    let onReloadTarget: () -> Void
    let onToggleDesktop: () -> Void
    let onSyncPage: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if isSourceEmpty {
                ScrollView {
                    AppEmptyStateCard(
                        icon: "globe", title: "还没有设置值班网站",
                        message: "登录后打开排班页，再点「设为同步地址」。",
                        actionTitle: "打开网页登录", action: onOpenLogin
                    )
                    .padding(DS.Space.m)
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
            } else {
                DutyBrowserPage(model: model, onRetry: onReloadTarget)
                    .id(isDesktopMode ? "site.desktop" : "site.mobile")
                browserControls
            }
        }
        .appBackground()
        .navigationTitle(isDesktopMode ? "值班网站 · 电脑版" : "值班网站")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onClose)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: onToggleDesktop) {
                    Image(systemName: isDesktopMode ? "iphone" : "desktopcomputer")
                        .accessibilityLabel(isDesktopMode ? "切回手机版" : "切到电脑版")
                }
                .disabled(isSourceEmpty)
            }
        }
    }

    private var browserControls: some View {
        let stacked = textSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: DS.Space.xxs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xxs))
        return layout {
            navigationButtons
            if !stacked { Spacer(minLength: 0) }
            syncControl
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xxs)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
        .background(.thinMaterial)
    }

    private var navigationButtons: some View {
        HStack(spacing: DS.Space.xs) {
            Button { model.webView.goBack() } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("后退")
            .disabled(!model.canGoBack)
            Button { model.webView.goForward() } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("前进")
            .disabled(!model.canGoForward)
            Button { model.webView.reload() } label: {
                Image(systemName: "arrow.clockwise").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("刷新")
            .disabled(!model.hasLoadedPage)
        }
    }

    private var syncControl: some View {
        Button(action: onSyncPage) {
            if syncingPage {
                ProgressView().tint(.white)
            } else {
                ViewThatFits(in: .horizontal) {
                    Label("同步本页", systemImage: "arrow.down.doc")
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "arrow.down.doc")
                }
            }
        }
        .buttonStyle(DSButtonStyle(kind: .primary, fullWidth: textSize >= .xxLarge))
        .accessibilityLabel(syncingPage ? "正在同步本页" : "同步本页内容")
        .disabled(!model.hasLoadedPage || syncingPage)
    }
}
