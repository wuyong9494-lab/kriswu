import SwiftUI
import WebKit

/// 原始值班网站浏览器：支持一键直达手机版/电脑版、自动登录与「同步本页」即时写回各组工作内容与排班。
struct SiteView: View {
    var isSelected: Bool = true
    var onClose: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @StateObject private var mobileModel = WebModel()
    @StateObject private var desktopModel = WebModel(userAgent: WebPageLoader.desktopUserAgent)
    @State private var lastMobileAddress: String?
    @State private var lastDesktopAddress: String?
    @State private var showingWebLogin = false
    @State private var isDesktopMode = false
    @State private var syncingPage = false

    private var activeModel: WebModel { isDesktopMode ? desktopModel : mobileModel }

    var body: some View {
        NavigationStack {
            Group {
                if store.settings.sourceURL.isEmpty {
                    AppEmptyStateCard(
                        icon: "globe", title: "还没有设置值班网站",
                        message: "登录后打开排班页，再点「设为同步地址」。",
                        actionTitle: "打开网页登录", action: { showingWebLogin = true }
                    )
                    .padding(DS.Space.m)
                    .frame(maxWidth: DS.readableWidth)
                } else if activeModel.navigationFailed {
                    AppErrorBannerCard(message: "值班网站加载失败。请检查网络连接后重试。", retryTitle: "重新加载") {
                        loadTargetURL(force: true)
                    }
                    .padding(DS.Space.m)
                    .frame(maxWidth: DS.readableWidth)
                } else {
                    WebView(webView: activeModel.webView)
                        .id(isDesktopMode ? "site.desktop" : "site.mobile")
                }
            }
            .overlay(alignment: .top) {
                if activeModel.isLoading {
                    ProgressView(isDesktopMode ? "正在加载电脑版值班网站" : "正在加载值班网站")
                        .padding(DS.Space.s)
                }
            }
            .appBackground()
            .navigationTitle(isDesktopMode ? "值班网站 · 电脑版" : "值班网站")
            .observeTabRootNavigationDepth(tabID: "site")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    if let onClose {
                        Button("关闭") {
                            triggerBackgroundNotesRefreshIfNeeded()
                            onClose()
                        }
                    }
                    Button { activeModel.webView.goBack() } label: { Image(systemName: "chevron.left").accessibilityLabel("后退") }
                        .disabled(!activeModel.canGoBack)
                    Button { activeModel.webView.goForward() } label: { Image(systemName: "chevron.right").accessibilityLabel("前进") }
                        .disabled(!activeModel.canGoForward)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        toggleDesktopMode()
                    } label: {
                        Image(systemName: isDesktopMode ? "iphone" : "desktopcomputer")
                            .accessibilityLabel(isDesktopMode ? "切回手机版" : "切到电脑版")
                    }
                    .disabled(store.settings.sourceURL.isEmpty)

                    Button {
                        Task { await syncCurrentPage() }
                    } label: {
                        if syncingPage {
                            DSSpinner(size: 14)
                        } else {
                            Image(systemName: "arrow.down.doc")
                                .accessibilityLabel("同步本页内容")
                        }
                    }
                    .disabled(!activeModel.hasLoadedPage || syncingPage)

                    Button { activeModel.webView.reload() } label: { Image(systemName: "arrow.clockwise").accessibilityLabel("刷新") }
                        .disabled(!activeModel.hasLoadedPage)
                }
            }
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
            .onChange(of: store.settings.sourceURL) { _ in openConfiguredSiteIfNeeded() }
            .fullScreenCover(isPresented: $showingWebLogin) { WebLoginView() }
            .onChange(of: store.settings.sourceUsername) { _ in syncCredentials() }
            .onReceive(NotificationCenter.default.publisher(for: .keychainChanged)) { _ in syncCredentials() }
        }
    }

    private func syncCredentials() {
        let creds = (store.settings.sourceUsername, Keychain.get(.sourcePassword) ?? "")
        mobileModel.credentials = creds
        desktopModel.credentials = creds
    }

    private func toggleDesktopMode() {
        Haptics.tap()
        let previous = activeModel
        isDesktopMode.toggle()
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
            if force || address != lastDesktopAddress {
                lastDesktopAddress = address
                desktopModel.load(address)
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
        let weekRoster = RosterExtractor.fromDesktopHTML(html, reference: .today, matcher: store.matcher)
        if !weekRoster.isEmpty {
            store.mergeRoster(weekRoster, source: "desktop", authoritativeLeave: false)
        }
        let balances = RosterExtractor.restBalances(HTMLText.toText(html), matcher: store.matcher)
        if !balances.isEmpty {
            store.updateRestBalance(balances, live: true)
        }
        let notes = SyncService.groupNotes(fromHTML: html, reference: .today)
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
        Task {
            await activeModel.shareCookies()
            await store.readDesktopNotes(mayLogin: true, weeksBack: 0)
        }
    }
}
