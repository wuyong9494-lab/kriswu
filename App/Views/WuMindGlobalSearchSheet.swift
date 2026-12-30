import SwiftUI

/// App-layer bridge powering both `WuMindGlobalSearchSheet` and Siri `SearchWuMindContentIntent`.
/// Enforces per-account isolation, external-account duty boundary, and WorkLog FaceID lock state.
@MainActor
enum WuMindGlobalSearchBridge {
    static var canSearchDutyWorkLogs: Bool {
        guard !AppAccountManager.shared.isExternalRestricted else { return false }
        if AppStore.shared.settings.workLogLock && !WorkLogStore.shared.unlocked {
            return false
        }
        return true
    }

    static var isWorkLogLockedForInternalUser: Bool {
        !AppAccountManager.shared.isExternalRestricted
            && AppStore.shared.settings.workLogLock
            && !WorkLogStore.shared.unlocked
    }

    static func search(
        query: String,
        allowedDomains: Set<WuMindGlobalSearchDomain> = Set(WuMindGlobalSearchDomain.allCases),
        limit: Int = 60
    ) -> [WuMindGlobalSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let allowDuty = canSearchDutyWorkLogs
        var candidates: [WuMindGlobalSearchItem] = []

        if allowedDomains.contains(.conversation) {
            let matchedConversations = WuMindStore.shared.searchConversations(
                query: trimmed,
                includeArchived: true
            )
            for convo in matchedConversations {
                let combinedBody = convo.turns
                    .prefix(12)
                    .map { "\($0.question) \($0.answer)" }
                    .joined(separator: " ")
                let badge = convo.isArchived
                    ? "\(convo.modelDisplayName) · 已归档"
                    : convo.modelDisplayName
                candidates.append(
                    WuMindGlobalSearchItem(
                        domain: .conversation,
                        targetID: convo.id.uuidString,
                        title: convo.title,
                        body: combinedBody,
                        badge: badge,
                        timestamp: convo.updatedAt
                    )
                )
            }
        }

        if allowedDomains.contains(.work) {
            for work in WuMindWorksStore.shared.works {
                let badge = "\(work.workType.title) · \(work.statusLabel)"
                let body = [work.prompt, work.modelID].filter { !$0.isEmpty }.joined(separator: " ")
                candidates.append(
                    WuMindGlobalSearchItem(
                        domain: .work,
                        targetID: work.id,
                        title: work.title,
                        body: body,
                        badge: badge,
                        timestamp: work.updatedAt
                    )
                )
            }
        }

        if allowDuty && allowedDomains.contains(.workLog) {
            let matchedLogs = WuMindSearchIndexCoordinator.shared.searchWorkLogs(
                query: trimmed,
                entries: WorkLogStore.shared.entries
            )
            for entry in matchedLogs {
                let dayText = DayKey(date: entry.date, calendar: .app).description
                let title = [entry.kind.title, entry.shift ?? "", dayText]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                let body = [entry.note, entry.transcript ?? "", entry.file ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                candidates.append(
                    WuMindGlobalSearchItem(
                        domain: .workLog,
                        targetID: entry.id.uuidString,
                        title: title,
                        body: body,
                        badge: entry.shift ?? entry.kind.title,
                        timestamp: entry.date
                    )
                )
            }
        }

        return WuMindGlobalSearchEngine.search(
            query: trimmed,
            items: candidates,
            allowedDomains: allowedDomains,
            allowDutyData: allowDuty,
            limit: limit
        )
    }
}

/// Unified cross-module global search sheet across WUMIND conversations (FTS5),
/// creative studio works, and (internal unlocked) Duty WorkLogs.
struct WuMindGlobalSearchSheet: View {
    @Environment(\.dynamicTypeSize) private var resultTextSize
    @ObservedObject var store: WuMindStore
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @ObservedObject private var workLogStore = WorkLogStore.shared
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.dismiss) private var dismiss

    let onOpenConversation: (UUID) -> Void
    let onOpenWork: (WuMindLocalWork) -> Void
    let onOpenWorkLog: () -> Void

    private enum ScopeFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case conversation = "对话"
        case work = "作品"
        case workLog = "留痕"

        var id: String { rawValue }

        var domains: Set<WuMindGlobalSearchDomain> {
            switch self {
            case .all: return Set(WuMindGlobalSearchDomain.allCases)
            case .conversation: return [.conversation]
            case .work: return [.work]
            case .workLog: return [.workLog]
            }
        }
    }

    @State private var query: String = ""
    @State private var scope: ScopeFilter = .all
    @State private var recentQueries: [String] = []
    @FocusState private var searchFocused: Bool

    private var recentDefaultsKey: String {
        WuMindAccountScopeRegistry.shared.defaultsKey("wumind.globalSearch.recent")
    }

    private func loadRecentQueries() {
        recentQueries = UserDefaults.standard.stringArray(forKey: recentDefaultsKey) ?? []
    }

    private func recordRecentQuery(_ raw: String) {
        let updated = WuMindSearchHighlight.recordRecentQuery(raw, into: recentQueries, limit: 8)
        recentQueries = updated
        UserDefaults.standard.set(updated, forKey: recentDefaultsKey)
    }

    private func clearRecentQueries() {
        recentQueries = []
        UserDefaults.standard.removeObject(forKey: recentDefaultsKey)
    }

    private func highlightedText(_ source: String) -> Text {
        let spans = WuMindSearchHighlight.spans(in: source, query: trimmedQuery)
        guard !spans.isEmpty else { return Text(source) }
        return spans.reduce(Text("")) { acc, span in
            if span.isMatch {
                return acc + Text(span.text).bold().foregroundColor(.accentColor)
            } else {
                return acc + Text(span.text)
            }
        }
    }

    private var availableScopes: [ScopeFilter] {
        account.isExternalRestricted
            ? [.all, .conversation, .work]
            : ScopeFilter.allCases
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hits: [WuMindGlobalSearchHit] {
        guard !trimmedQuery.isEmpty else { return [] }
        return WuMindGlobalSearchBridge.search(
            query: trimmedQuery,
            allowedDomains: scope.domains,
            limit: 60
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: DS.Space.s) {
                    searchField
                    scopePicker
                    if WuMindGlobalSearchBridge.isWorkLogLockedForInternalUser && (scope == .all || scope == .workLog) {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text("工作留痕已启用面容 ID 锁，解锁后可检索留痕内容")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, DS.Space.s)

                Divider()

                let matches = hits
                if trimmedQuery.isEmpty {
                    emptyPromptView
                } else if matches.isEmpty {
                    noResultView
                } else {
                    List {
                        ForEach(matches) { hit in
                            Button {
                                openHit(hit)
                            } label: {
                                hitRow(hit)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wumind.globalSearch.hit.\(hit.domain.rawValue)")
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("全局检索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("wumind.globalSearch.close")
                }
            }
            .onAppear {
                if account.isExternalRestricted && scope == .workLog {
                    scope = .all
                }
                loadRecentQueries()
                searchFocused = true
            }
            .onChange(of: store.currentStorageOwnerID) { _ in
                query = ""
                loadRecentQueries()
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(
                account.isExternalRestricted ? "搜索历史对话、作品…" : "搜索对话、作品、工作留痕…",
                text: $query
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($searchFocused)
            .submitLabel(.search)
            .onSubmit {
                recordRecentQuery(trimmedQuery)
                searchFocused = false
            }
            .accessibilityIdentifier("wumind.globalSearch.input")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索词")
                .accessibilityIdentifier("wumind.globalSearch.clear")
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(minHeight: 44)
        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m))
    }

    private var scopePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableScopes) { option in
                    let active = scope == option
                    Button {
                        scope = option
                    } label: {
                        Text(option.rawValue)
                            .font(.caption.weight(active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(
                                active ? Color.accentColor : DS.Palette.surfaceSunken,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("wumind.globalSearch.scope.\(option.rawValue)")
                }
            }
        }
    }

    private var emptyPromptView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                if !recentQueries.isEmpty {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack {
                            Text("最近搜索")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") {
                                Haptics.tap()
                                clearRecentQueries()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("wumind.globalSearch.clearRecent")
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recentQueries, id: \.self) { term in
                                    Button {
                                        Haptics.select()
                                        query = term
                                    } label: {
                                        Label(term, systemImage: "clock.arrow.circlepath")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 7)
                                            .background(DS.Palette.surfaceSunken, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.top, DS.Space.m)
                }

                VStack(spacing: 12) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("输入关键词查找记录")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, recentQueries.isEmpty ? 48 : 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noResultView: some View {
        ScrollView {
            VStack(spacing: DS.Space.s) {
                Text("没有匹配的记录")
                    .font(.headline)
                Text("试试更短的关键词，或切换检索范围。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(DS.Space.l)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hitRow(_ hit: WuMindGlobalSearchHit) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: hit.domain.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(domainColor(hit.domain))
                .frame(width: 30, height: 30)
                .background(domainColor(hit.domain).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                let metadataLayout = resultTextSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                metadataLayout {
                    highlightedText(hit.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(resultTextSize.isAccessibilitySize ? nil : 2)
                    Spacer(minLength: 6)
                    Text(hit.domain.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(domainColor(hit.domain))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(domainColor(hit.domain).opacity(0.12), in: Capsule())
                }

                if !hit.snippet.isEmpty {
                    highlightedText(hit.snippet)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(resultTextSize.isAccessibilitySize ? 6 : 3)
                }

                metadataLayout {
                    if !hit.badge.isEmpty {
                        Text(hit.badge)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(resultTextSize.isAccessibilitySize ? nil : 2)
                    }
                    Spacer()
                    Text(hit.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func domainColor(_ domain: WuMindGlobalSearchDomain) -> Color {
        switch domain {
        case .conversation: return .blue
        case .work: return .purple
        case .workLog: return .orange
        }
    }

    private func openHit(_ hit: WuMindGlobalSearchHit) {
        recordRecentQuery(trimmedQuery)
        switch hit.domain {
        case .conversation:
            guard let id = UUID(uuidString: hit.targetID) else { return }
            dismiss()
            onOpenConversation(id)
        case .work:
            guard let work = worksStore.works.first(where: { $0.id == hit.targetID }) else { return }
            dismiss()
            onOpenWork(work)
        case .workLog:
            guard !account.isExternalRestricted else { return }
            dismiss()
            onOpenWorkLog()
        }
    }
}
