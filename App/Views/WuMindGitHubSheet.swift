// Extracted from WuMindView.swift (G3: split the 5.6k-line chat view file for faster incremental builds & review).
import Combine
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Direct GitHub Repository Connector Sheet

struct WuMindGitHubSheet: View {
    @ObservedObject var store: WuMindStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var repoInput = ""
    @State private var fileFilter = ""
    @State private var tokenDraft = ""
    @State private var hasToken = false
    @State private var confirmDiscard = false
    @State private var tokenFeedback: String?

    @State private var loadingRepo = false
    @State private var loadingFilePath: String?
    @State private var loadingUserRepos = false
    @State private var userRepos: [WuMindGitHubClient.RepoSummary] = []
    @State private var statusError: String?
    @State private var statusMessage: String?

    private var pageBg: Color {
        DS.Palette.background
    }
    private var cardBg: Color {
        DS.Palette.cardSurface
    }
    private var cardBorder: Color {
        DS.Palette.hairline
    }

    private var filteredRepoFiles: [String] {
        guard let ctx = store.attachedGitHubContext else { return [] }
        let q = fileFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = q.isEmpty ? ctx.filePaths : ctx.filePaths.filter { $0.localizedCaseInsensitiveContains(q) }
        return Array(matches.prefix(40))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let ctx = store.attachedGitHubContext {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(ctx.repo.fullName, systemImage: "checkmark.seal.fill")
                                    .font(.headline)
                                    .foregroundStyle(.teal)
                                Spacer()
                                if ctx.repo.isPrivate {
                                    Text("私有")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                }
                            }
                            if !ctx.repo.description.isEmpty {
                                Text(ctx.repo.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text("分支 \(ctx.repo.defaultBranch) · \(ctx.filePaths.count) 个文件 · \(ctx.recentCommits.count) 条提交 · README \(ctx.readmeExcerpt.isEmpty ? "无" : "已读取")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            if !ctx.attachedFiles.isEmpty {
                                Divider()
                                Text("已附加源码文件（发送时自动带入）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(ctx.attachedFiles) { file in
                                    HStack {
                                        Label(file.path, systemImage: "doc.text.fill")
                                            .font(.footnote.monospaced())
                                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Button {
                                            detachFile(file.path)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                                .frame(minWidth: 44, minHeight: 44)
                                        }
                                        .accessibilityLabel("取消附加 \(file.path)")
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Button("断开此仓库", role: .destructive) {
                                Haptics.tap()
                                store.attachedGitHubContext = nil
                                statusMessage = "已断开 GitHub 仓库上下文。"
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(14)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.teal.opacity(0.32), lineWidth: 1))

                        if !ctx.filePaths.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("选择源码文件（最多显示 40 项）")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                TextField("筛选文件路径（如 Swift / View / Package）", text: $fileFilter)
                                    .font(.footnote)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                let matched = filteredRepoFiles
                                if matched.isEmpty {
                                    Text("没有匹配的文件，请缩短路径或清除筛选。")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if !fileFilter.isEmpty {
                                    Button("清除路径筛选") { fileFilter = "" }
                                        .frame(minHeight: 44)
                                }
                                ForEach(matched, id: \.self) { path in
                                    let attached = ctx.attachedFiles.contains { $0.path == path }
                                    Button {
                                        if attached { detachFile(path) } else { attachFile(path, in: ctx) }
                                    } label: {
                                        HStack {
                                            Text(path)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.primary)
                                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                                .truncationMode(.middle)
                                            Spacer()
                                            if loadingFilePath == path {
                                                ProgressView().controlSize(.small)
                                            } else if attached {
                                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                                            } else {
                                                Image(systemName: "plus.circle").foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityValue(attached ? "已附加" : "未附加")
                                    .disabled(loadingFilePath != nil)
                                }
                            }
                            .padding(14)
                            .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))
                        }
                    }

                    // Connect any repo card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("仓库地址")
                            .font(.subheadline.weight(.bold))
                        TextField("输入 owner/repo 或 github.com 链接", text: $repoInput)
                            .font(.subheadline)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("wumind.github.repoInput")

                        Button {
                            connectRepo(repoInput)
                        } label: {
                            HStack(spacing: 8) {
                                if loadingRepo {
                                    ProgressView().controlSize(.small).tint(.white)
                                } else {
                                    Image(systemName: "link.badge.plus")
                                }
                                Text("连接仓库")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                (loadingRepo || repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    ? Color.secondary.opacity(0.35) : Color.teal,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingRepo || repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("wumind.github.connect")

                        if let statusError {
                            Text(statusError).font(.caption).foregroundStyle(DS.Palette.danger)
                        }
                        if let statusMessage {
                            Text(statusMessage).font(.caption).foregroundStyle(.teal)
                        }
                        Text("公开仓库无需 Token。也可以在对话中粘贴仓库链接。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))

                    if hasToken {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("我的 GitHub 仓库")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Button {
                                    fetchUserRepos()
                                } label: {
                                    HStack(spacing: 5) {
                                        if loadingUserRepos { ProgressView().controlSize(.mini) }
                                        Text(userRepos.isEmpty ? "拉取列表" : "刷新")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(.teal)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.teal.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(loadingUserRepos)
                            }
                            ForEach(userRepos) { repo in
                                Button {
                                    repoInput = repo.fullName
                                    connectRepo(repo.fullName)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(repo.fullName)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                if repo.isPrivate {
                                                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                                                }
                                            }
                                            if !repo.description.isEmpty {
                                                Text(repo.description).font(.footnote).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                            }
                                        }
                                        Spacer()
                                        if store.attachedGitHubContext?.repo.fullName == repo.fullName {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))
                    }

                    // Device-only PAT card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: hasToken ? "checkmark.shield.fill" : "key.fill")
                                .foregroundStyle(hasToken ? .green : .secondary)
                            Text(hasToken ? "已配置本机 GitHub Token（支持私有仓库）" : "GitHub Access Token（选填 · 仅存本机钥匙串）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }

                        SecureField(hasToken ? "输入新 Token 可替换（ghp_ / github_pat_）" : "粘贴 Fine-grained PAT（仅需 Contents 只读）",
                                    text: $tokenDraft)
                            .font(.body)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .onChange(of: tokenDraft) { value in
                                if !value.isEmpty { tokenFeedback = nil }
                            }
                            .accessibilityIdentifier("wumind.github.tokenInput")

                        if let tokenFeedback {
                            Text(tokenFeedback)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        let actions = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
                            : AnyLayout(HStackLayout(spacing: DS.Space.m))
                        actions {
                            Button("保存 Token") {
                                saveToken()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityIdentifier("wumind.github.saveToken")
                            .disabled(MultiProviderAIClient.sanitizePastedKey(tokenDraft).isEmpty)

                            if hasToken {
                                Button("移除 Token", role: .destructive) {
                                    guard Keychain.setGitHubToken("") else {
                                        tokenFeedback = "移除失败，请解锁设备后再试。"
                                        return
                                    }
                                    tokenDraft = ""
                                    hasToken = false
                                    userRepos = []
                                    tokenFeedback = "已移除本机 GitHub Token。"
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .padding(14)
                    .background(cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 0.85))
                }
                .padding(DS.Space.m)
                .frame(maxWidth: DS.readableWidth)
            }
            .interactiveDismissDisabled(!tokenDraft.isEmpty)
            .confirmationDialog("Token 尚未保存", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃输入并关闭", role: .destructive) { tokenDraft = ""; dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .background(pageBg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("连接 GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if tokenDraft.isEmpty { dismiss() } else { confirmDiscard = true }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .onAppear {
                hasToken = Keychain.githubToken != nil
                if repoInput.isEmpty, let existing = store.attachedGitHubContext?.repo.fullName {
                    repoInput = existing
                }
            }
        }
    }

    private func saveToken() {
        statusError = nil
        statusMessage = nil
        let cleaned = MultiProviderAIClient.sanitizePastedKey(tokenDraft)
        guard !cleaned.isEmpty, cleaned.utf8.count <= 512,
              cleaned.utf8.allSatisfy({ (33...126).contains($0) }) else {
            tokenFeedback = "Token 格式不正确，请检查长度或多余空格。"
            return
        }
        guard Keychain.setGitHubToken(cleaned) else {
            tokenFeedback = "未能写入钥匙串，请解锁设备后重试。"
            return
        }
        tokenDraft = ""
        hasToken = true
        tokenFeedback = "GitHub Token 已安全保存到本机。"
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func fetchUserRepos() {
        guard !loadingUserRepos, let token = Keychain.githubToken else { return }
        loadingUserRepos = true
        statusError = nil
        Task { @MainActor in
            defer { loadingUserRepos = false }
            do {
                userRepos = try await WuMindGitHubClient().listUserRepos(token: token)
                if userRepos.isEmpty {
                    statusMessage = "该 Token 未返回可见仓库。"
                }
            } catch {
                statusError = (error as? LocalizedError)?.errorDescription ?? "无法拉取 GitHub 仓库列表。"
            }
        }
    }

    private func connectRepo(_ raw: String) {
        guard !loadingRepo else { return }
        loadingRepo = true
        statusError = nil
        statusMessage = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task { @MainActor in
            defer { loadingRepo = false }
            do {
                let ctx = try await WuMindGitHubClient().fetchRepoContext(
                    fullName: raw,
                    token: Keychain.githubToken
                )
                store.attachedGitHubContext = ctx
                statusMessage = "已连接 \(ctx.repo.fullName)，提问时将自动带入仓库结构与 README。"
            } catch {
                statusError = (error as? LocalizedError)?.errorDescription ?? "连接仓库失败。"
            }
        }
    }

    private func attachFile(_ path: String, in ctx: WuMindGitHubClient.RepoContext) {
        guard loadingFilePath == nil else { return }
        loadingFilePath = path
        statusError = nil
        Task { @MainActor in
            defer { loadingFilePath = nil }
            do {
                let file = try await WuMindGitHubClient().fetchFileContent(
                    fullName: ctx.repo.fullName,
                    path: path,
                    ref: ctx.repo.defaultBranch,
                    token: Keychain.githubToken
                )
                if var current = store.attachedGitHubContext, current.repo.fullName == ctx.repo.fullName {
                    if !current.attachedFiles.contains(where: { $0.path == file.path }) {
                        current.attachedFiles.append(file)
                        store.attachedGitHubContext = current
                    }
                }
            } catch {
                statusError = (error as? LocalizedError)?.errorDescription ?? "无法读取该文件内容。"
            }
        }
    }

    private func detachFile(_ path: String) {
        guard var current = store.attachedGitHubContext else { return }
        current.attachedFiles.removeAll { $0.path == path }
        store.attachedGitHubContext = current
    }
}
