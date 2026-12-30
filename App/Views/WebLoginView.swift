import SwiftUI
import WebKit

/// 在 App 内打开值班系统网页：登录、找到排班页面，然后「抓取本页」导入，
/// 或者「设为同步地址」让 App 以后自动用这个登录状态下载。
struct WebLoginView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = WebModel()
    @State private var address = ""
    @State private var captured: CapturedPage?
    @State private var toast: String?
    @FocusState private var editingAddress: Bool

    private var hasAddress: Bool {
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canUsePage: Bool {
        model.hasLoadedPage && !editingAddress && address == model.currentURL
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: DS.Space.xs) {
                    TextField("值班系统网址", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editingAddress)
                        .submitLabel(.go)
                        .onSubmit { if hasAddress { openAddress() } }
                        .frame(minHeight: 44)
                    if editingAddress && hasAddress {
                        Button { address = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("清空网址")
                    }
                    Button(action: openAddress) {
                        Text("前往").fixedSize().frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(!hasAddress)
                }
                .padding(.horizontal, DS.Space.m)
                .frame(maxWidth: DS.readableWidth)
                DutyBrowserPage(
                    model: model,
                    emptyTitle: "输入值班网站的网址",
                    emptyMessage: "打开并登录后，进入需要同步的排班页。",
                    onRetry: openAddress
                )
                if let toast {
                    BrowserStatusNote(text: toast)
                } else if model.hasLoadedPage && !editingAddress && !canUsePage {
                    BrowserStatusNote(text: "网址已更改，请点「前往」打开后再同步或抓取。")
                }
            }
            .appBackground()
            .navigationTitle("网页登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        guard model.didVisitWebsite else {
                            dismiss()
                            return
                        }
                        Task {
                            await model.shareCookies()
                            store.settings.loginExpiredNotified = false
                            store.settings.syncFailureCount = 0
                            dismiss()
                        }
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { model.webView.goBack() } label: { Image(systemName: "chevron.left").accessibilityLabel("后退") }
                        .disabled(!model.canGoBack)
                    Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise").accessibilityLabel("刷新") }
                        .disabled(!model.hasLoadedPage)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if editingAddress {
                        if let current = model.currentURL, address != current {
                            Button("还原当前网址") {
                                address = current
                                editingAddress = false
                            }
                        }
                        Spacer()
                        Button("收起键盘") { editingAddress = false }
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("设为同步地址") {
                        Task {
                            await model.shareCookies()
                            if let url = model.stableAddress {
                                store.settings.sourceURL = url
                                store.settings.syncViaWeb = true
                                store.settings.loginExpiredNotified = false
                                store.settings.syncFailureCount = 0
                                toast = "已设为自动同步地址，正在同步…"
                                let ok = await store.sync(userInitiated: true)
                                toast = store.settings.lastSyncMessage ?? (ok ? "同步成功" : "同步失败")
                            } else {
                                toast = "请先进入稳定的排班页面，不能保存临时登录回调地址。"
                            }
                        }
                    }
                    .disabled(!canUsePage)
                    Spacer()
                    Button("抓取本页") {
                        Task {
                            await model.shareCookies()
                            if let html = await model.html() {
                                captured = CapturedPage(text: HTMLText.toText(html))
                            } else {
                                toast = "无法读取本页，请刷新后重试。"
                            }
                        }
                    }
                    .bold()
                    .disabled(!canUsePage)
                }
            }
            .sheet(item: $captured) { page in
                NavigationStack {
                    ImportView(initialText: page.text) { toast = "已导入" }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { captured = nil }
                            }
                        }
                }
            }
            .onAppear {
                model.credentials = (store.settings.sourceUsername, Keychain.dutyPassword(for: store.settings.sourceURL) ?? "", store.settings.sourceURL)
                address = store.settings.sourceURL
                if hasAddress { model.load(address) } else { editingAddress = true }
            }
            .onReceive(model.$currentURL) { url in
                if let url, !editingAddress { address = url }
            }
        }
    }

    private func openAddress() {
        editingAddress = false
        toast = nil
        model.load(address)
    }
}

/// 让网页保持挂载。网络错误和未配置地址时，提示与重试按钮可在小屏或大字号下滚动。
struct DutyBrowserPage: View {
    @ObservedObject var model: WebModel
    var emptyTitle = "还没有设置值班网站"
    var emptyMessage = "请先在设置中打开网页登录，再设为同步地址。"
    let onRetry: () -> Void

    var body: some View {
        WebView(webView: model.webView)
            .accessibilityHidden(!model.hasLoadedPage)
            .overlay(alignment: .top) {
                if model.isLoading {
                    ProgressView("正在打开网页")
                        .padding(DS.Space.s)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.m))
                        .padding(DS.Space.xs)
                        .allowsHitTesting(false)
                } else if !model.hasLoadedPage {
                    ScrollView {
                        Group {
                            if model.navigationFailed {
                                AppErrorBannerCard(
                                    message: "请核对网址和网络。若需跳转到其他登录域名，请先确认值班系统的正式入口。",
                                    retryTitle: "重试", onRetry: onRetry
                                )
                            } else {
                                AppEmptyStateCard(icon: "globe", title: emptyTitle, message: emptyMessage)
                            }
                        }
                        .padding(DS.Space.m)
                        .frame(maxWidth: DS.readableWidth)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(Color(uiColor: .systemBackground))
                }
            }
    }
}

/// 长提示可滚动，输入时给网页留出空间。
struct BrowserStatusNote: View {
    let text: String
    @ObservedObject private var visibility = AppTabBarVisibility.shared

    private var message: some View {
        Text(text)
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: DS.readableWidth, alignment: .leading)
    }

    var body: some View {
        if !visibility.isKeyboardVisible {
            ViewThatFits(in: .vertical) {
                message
                ScrollView { message }.id(text)
                    .scrollIndicators(.visible)
            }
            .frame(maxHeight: DS.Space.xxl * 2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.xs)
            .frame(maxWidth: .infinity)
            .background(.thinMaterial)
        }
    }
}

private struct CapturedPage: Identifiable {
    let id = UUID()
    let text: String
}

@MainActor
final class WebModel: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    let isDesktopMode: Bool
    @Published var isLoading = false
    @Published private(set) var navigationFailed = false
    @Published private(set) var hasLoadedPage = false
    private(set) var didVisitWebsite = false
    @Published var currentURL: String?
    /// 单页网站（#/mine → #/duty）换页不会触发加载回调，用 KVO 跟踪能不能前进后退、当前地址
    @Published var canGoBack = false
    @Published var canGoForward = false
    private var observers: [NSKeyValueObservation] = []
    /// 设置里的账号密码；打开登录页时自动填好并点「登录」
    private var requestedOrigin = ""
    var credentials: (user: String, password: String, source: String)? {
        didSet {
            // 换了账号密码：允许再自动登录一次
            if credentials?.source != oldValue?.source || credentials?.user != oldValue?.user || credentials?.password != oldValue?.password { autoLoginTried = false }
        }
    }
    private var autoLoginTried = false
    private var hasRequestedPage = false

    /// userAgent：传入电脑浏览器标识时，网站显示电脑版页面
    init(userAgent: String? = nil) {
        let desktop = userAgent != nil
        self.isDesktopMode = desktop
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        if desktop { WebPageLoader.applyDesktopMode(to: config) }
        webView = WKWebView(frame: desktop ? CGRect(x: 0, y: 0, width: 1440, height: 900) : .zero, configuration: config)
        webView.customUserAgent = userAgent
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observers = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor in self?.canGoBack = value }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor in self?.canGoForward = value }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, change in
                guard let url = change.newValue ?? nil,
                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                      url.host?.isEmpty == false else { return }
                Task { @MainActor in self?.currentURL = url.absoluteString }
            },
        ]
    }

    func load(_ address: String) {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if !s.lowercased().hasPrefix("http") {
            // 直接写 IP 的网站（如 192.168.1.10）一般只有 http
            let isIP = s.prefix(while: { $0 != "/" && $0 != ":" }).allSatisfy { $0.isNumber || $0 == "." }
            s = (isIP ? "http://" : "https://") + s
        }
        guard let url = URL(string: s), let origin = DutySite.origin(s) else {
            hasLoadedPage = false
            isLoading = false
            navigationFailed = true
            return
        }
        requestedOrigin = origin
        hasRequestedPage = true
        hasLoadedPage = false
        navigationFailed = false
        isLoading = true
        webView.load(URLRequest(url: url))
    }

    /// 站点登录回调可能携带临时参数，不能写回自动同步地址和诊断记录。
    var stableAddress: String? {
        guard hasLoadedPage, let url = webView.url, DutySite.sameOrigin(url, as: requestedOrigin) else { return nil }
        if requestedOrigin == DutySite.origin(DutySite.defaultAddress) { return DutySite.defaultAddress }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let sensitive = ["token", "access_token", "refresh_token", "password", "session", "code", "ticket"]
        if parts.queryItems?.contains(where: { sensitive.contains($0.name.lowercased()) }) == true { return nil }
        if let fragment = parts.fragment?.lowercased(), sensitive.contains(where: { fragment.contains($0 + "=") }) { return nil }
        return url.absoluteString
    }

    func html() async -> String? {
        guard DutySite.sameOrigin(webView.url, as: requestedOrigin), hasLoadedPage else { return nil }
        return try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String
    }

    /// 把网页里的登录 Cookie 复制给 App 的网络请求，这样同步时也是已登录状态。
    func shareCookies() async {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard let current = webView.url, let host = current.host?.lowercased(),
              DutySite.sameOrigin(current, as: requestedOrigin) else { return }
        for cookie in cookies where cookie.domain.lowercased() == host {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame == false ||
                DutySite.sameOrigin(navigationAction.request.url, as: requestedOrigin) else {
            hasLoadedPage = false
            isLoading = false
            navigationFailed = true
            decisionHandler(.cancel, preferences)
            return
        }
        preferences.preferredContentMode = isDesktopMode ? .desktop : .mobile
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        hasLoadedPage = false
        navigationFailed = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        // WebKit can finish about:blank after rejecting a navigation without a network response.
        guard let url = webView.url, DutySite.sameOrigin(url, as: requestedOrigin) else {
            hasLoadedPage = false
            navigationFailed = hasRequestedPage
            return
        }
        hasLoadedPage = true
        didVisitWebsite = true
        navigationFailed = false
        // 只在登录页、而且只自动填一次：密码错了不会每次刷新都再提交，免得账号被锁
        if let c = credentials, !c.user.isEmpty, !c.password.isEmpty,
           let expected = DutySite.origin(c.source), expected == requestedOrigin {
            Task {
                // 等前端把登录表单画出来
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let html = try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String else { return }
                // 登进去了：以后登录过期还能再自动登录一次
                guard HTMLText.looksLikeLoginPage(html) else { autoLoginTried = false; return }
                guard !autoLoginTried, expected == requestedOrigin,
                      DutySite.sameOrigin(webView.url, as: expected),
                      credentials?.user == c.user, credentials?.password == c.password else { return }
                autoLoginTried = true
                _ = try? await webView.callAsyncJavaScript(
                    WebPageLoader.autoLoginScript, arguments: ["u": c.user, "p": c.password, "expectedOrigin": expected], in: nil, contentWorld: .page)
            }
        }
        currentURL = url.absoluteString
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        navigationFailed = true
        hasLoadedPage = false
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        navigationFailed = true
        hasLoadedPage = false
        isLoading = false
    }
}

struct WebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView {
        webView.scrollView.keyboardDismissMode = .interactive
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
