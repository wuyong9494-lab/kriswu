import SwiftUI

/// 用电脑版打开值班网站：自己找到「值班查看」页面，点「读取本页」把上面各组的说明存下来。
struct DesktopNotesBrowser: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = WebModel(userAgent: WebPageLoader.desktopUserAgent)
    @State private var toast: String?
    @State private var reading = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DutyBrowserPage(model: model, onRetry: loadPage)
                if reading {
                    ProgressView("正在核对排班和组内说明")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(.thinMaterial)
                        .accessibilityIdentifier("desktop.notes.reading")
                } else if model.hasLoadedPage {
                    BrowserStatusNote(text: toast ?? "在「值班查看」中找到组内说明，再点「读取本页」。")
                }
            }
            .appBackground()
            .navigationTitle("电脑版网页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        Task {
                            await model.shareCookies()
                            dismiss()
                        }
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.webView.goBack() } label: { Image(systemName: "chevron.left").accessibilityLabel("后退") }
                        .disabled(!model.canGoBack || reading)
                    Button { model.webView.goForward() } label: {
                        Image(systemName: "chevron.right").accessibilityLabel("前进")
                    }
                    .disabled(!model.canGoForward || reading)
                    Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise").accessibilityLabel("刷新") }
                        .disabled(!model.hasLoadedPage || reading)
                    Spacer()
                    Button(reading ? "正在读取…" : "读取本页") {
                        reading = true
                        Task {
                            defer { reading = false }
                            await model.shareCookies()
                            guard let html = await model.html() else {
                                toast = "无法读取本页，请刷新后重试。"
                                return
                            }
                            let today = DayKey.today
                            // 顺便存下这一页周表里的全员排班
                            let weekRoster = RosterExtractor.fromDesktopHTML(html, reference: today, matcher: store.matcher)
                            if !weekRoster.isEmpty {
                                store.mergeRoster(weekRoster, source: "desktop", authoritativeLeave: false)
                            }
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
                            if notes.isEmpty {
                                toast = "这一页上没认出「组A」等说明" + (weekRoster.isEmpty ? "。换到「值班查看」页面再试"
                                    : "，但存下了 \(weekRoster.count) 人的本页排班")
                                store.desktopPageText = "网址：\(model.stableAddress ?? "")\n\n"
                                    + String(HTMLText.toText(html).prefix(6000))
                            } else {
                                // 记住这个地址，以后每天自动从这里读
                                store.settings.desktopNotesURL = model.stableAddress ?? store.settings.desktopNotesURL
                                await store.applyDesktopNotes(notes)
                                dismiss()
                            }
                        }
                    }
                    .bold()
                    .accessibilityIdentifier("desktop.notes.read")
                    .disabled(!model.hasLoadedPage || reading)
                }
            }
            .onAppear {
                model.credentials = (store.settings.sourceUsername, Keychain.dutyPassword(for: store.settings.sourceURL) ?? "", store.settings.sourceURL)
                loadPage()
            }
            .onChange(of: model.currentURL) { _ in toast = nil }
        }
    }

    private func loadPage() {
        let custom = store.settings.desktopNotesURL
        if !custom.isEmpty {
            model.load(custom)
        } else if let url = SyncService.desktopDutyURL(from: store.settings.sourceURL) {
            model.load(url.absoluteString)
        }
    }
}
