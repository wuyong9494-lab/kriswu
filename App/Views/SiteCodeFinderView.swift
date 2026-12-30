import SwiftUI
import WebKit

/// 设置 › 查找网页排班代码：在手机上打开值班网站，把网页脚本里和排班有关的片段找出来。
/// 只在这台手机上找，不上传；要不要发给别人由用户决定（代码属于单位，先问过写系统的人）。
struct SiteCodeFinderView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = WebModel(userAgent: WebPageLoader.desktopUserAgent)
    @State private var searching = false
    @State private var scanned: (scripts: Int, snippets: [ScriptScanner.Snippet])?
    @State private var showResults = false

    var body: some View {
        VStack(spacing: 0) {
            DutyBrowserPage(model: model, onRetry: loadPage)
            if model.isLoading || model.hasLoadedPage {
                BrowserStatusNote(text: "登录后打开「值班查看」或「自动排班」所在页面。仅检查本机打开的网页。")
                Button {
                    Task { await search() }
                } label: {
                    if searching {
                        HStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("正在查找…")
                        }
                    } else {
                        Label("查找排班代码", systemImage: "doc.text.magnifyingglass")
                            .multilineTextAlignment(.center)
                    }
                }
                .buttonStyle(DSButtonStyle(kind: .primary, fullWidth: true))
                .disabled(searching || !model.hasLoadedPage)
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, DS.Space.xs)
                .frame(maxWidth: DS.readableWidth)
            }
        }
        .appBackground()
        .navigationTitle("查找网页排班代码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left").accessibilityLabel("后退") }
                    .disabled(!model.canGoBack)
                Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise").accessibilityLabel("刷新") }
                    .disabled(!model.hasLoadedPage)
            }
        }
        .sheet(isPresented: $showResults) {
            if let scanned { SiteCodeResultsView(scripts: scanned.scripts, snippets: scanned.snippets) }
        }
        .onAppear {
            model.credentials = (store.settings.sourceUsername, Keychain.dutyPassword(for: store.settings.sourceURL) ?? "", store.settings.sourceURL)
            loadPage()
        }
    }

    private func loadPage() {
        let custom = store.settings.desktopNotesURL
        if !custom.isEmpty {
            model.load(custom)
        } else if let url = SyncService.desktopDutyURL(from: store.settings.sourceURL) {
            model.load(url.absoluteString)
        } else {
            model.load(store.settings.sourceURL)
        }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        let json = (try? await model.webView.callAsyncJavaScript(ScriptScanner.collectScriptsJS, arguments: [:],
                                                                in: nil, contentWorld: .page)) as? String ?? "[]"
        // 几 MB 的脚本放到后台找，不卡界面
        let result = await Task.detached(priority: .userInitiated) { () -> (Int, [ScriptScanner.Snippet]) in
            let scripts = ScriptScanner.scripts(fromJSON: json)
            return (scripts.count, ScriptScanner.scan(scripts))
        }.value
        scanned = (result.0, result.1)
        showResults = true
    }
}

private struct SiteCodeResultsView: View {
    @Environment(\.dismiss) private var dismiss
    let scripts: Int
    let snippets: [ScriptScanner.Snippet]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if snippets.isEmpty {
                        AppEmptyStateCard(
                            icon: "doc.text.magnifyingglass",
                            title: scripts == 0 ? "没有读取到脚本" : "没有匹配结果",
                            message: scripts == 0 ? "请确认登录成功且网页已加载完成。" : "已检查本页 \(scripts) 个脚本。需要进一步确认时请联系系统管理员。"
                        )
                    } else {
                        LabeledContent("已检查 \(scripts) 个脚本", value: "\(snippets.count) 段结果")
                            .font(.headline.monospacedDigit())
                        Label("分享前请取得授权，检查并移除敏感信息。", systemImage: "lock")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(snippets.enumerated()), id: \.offset) { index, snippet in
                    Section {
                        Text(ScriptScanner.readable(snippet.text))
                            .font(.system(.footnote, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("第 \(index + 1) 段 · 关键词：\(snippet.keywords.joined(separator: "、"))")
                            Text(fileName(snippet.source)).font(.caption2)
                        }
                    }
                }
            }
            .appList()
            .navigationTitle("找到的代码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: exportText) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("分享找到的代码")
                        .disabled(snippets.isEmpty)
                }
            }
        }
    }

    /// 只显示文件名，不显示网站地址
    private func fileName(_ source: String) -> String {
        URL(string: source)?.lastPathComponent ?? source
    }

    private var exportText: String {
        snippets.enumerated().map { i, s in
            "// 第 \(i + 1) 段（\(fileName(s.source))，关键词：\(s.keywords.joined(separator: "、"))）\n" + ScriptScanner.readable(s.text)
        }.joined(separator: "\n\n")
    }
}
