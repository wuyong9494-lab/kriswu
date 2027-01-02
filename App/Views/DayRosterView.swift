import SwiftUI

/// 值班表（Tab 3 根页面）：某一天所有岗位各是谁，支持按岗位/姓名筛选、GroupNoteView 排版与 diff 高亮、
/// 一键切换「本周全员矩阵」「搜成员」与「原网站」。
struct DayRosterView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var personWidth: CGFloat = 108
    @State private var localDay: DayKey
    @Binding private var sharedDay: DayKey
    private let followsWorkspace: Bool
    private var day: DayKey {
        get { followsWorkspace ? sharedDay : localDay }
        nonmutating set {
            if followsWorkspace { sharedDay = newValue }
            else { localDay = newValue }
        }
    }
    private typealias Rows = [(post: String, names: [String])]
    @State private var query = ""
    @State private var postFilter: PostFilter = .all
    @FocusState private var searchFocused: Bool
    var onReturnHome: (() -> Void)? = nil
    var onOpenSite: (() -> Void)? = nil

    enum PostFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case mine = "我的岗位"
        case conflicts = "需核对"
        case telemetry = "遥测"
        case dispatch = "调度"
        case groups = "各组"
        case off = "休假"
        var id: String { rawValue }

        func includes(post: String, matcher: ShiftMatcher) -> Bool {
            switch self {
            case .all, .mine, .conflicts: return true
            case .telemetry: return DutyWorkbench.isStandardTelemetryPost(post, matcher: matcher) ||
                (post.contains("遥测") && DayRules.isWorking(post, matcher: matcher))
            case .dispatch: return post.contains("调度")
            case .groups: return post.contains("组")
            case .off: return DayRules.isLeaveOrTrip(post, matcher: matcher)
            }
        }
    }

    init(day: DayKey = .today, onReturnHome: (() -> Void)? = nil, onOpenSite: (() -> Void)? = nil,
         selectedDutyDay: Binding<DayKey>? = nil) {
        _localDay = State(initialValue: day)
        _sharedDay = selectedDutyDay ?? .constant(day)
        followsWorkspace = selectedDutyDay != nil
        self.onReturnHome = onReturnHome
        self.onOpenSite = onOpenSite
    }

    private var date: Binding<Date> {
        Binding(get: { day.date(calendar: .app, hour: 12) },
                set: { day = DayKey(date: $0, calendar: .app) })
    }

    private func dismissSearchKeyboard() {
        searchFocused = false
    }

    var body: some View {
        let allRows = store.dayRoster(day)
        let conflicts = DutyAgenda.conflicts(rows: allRows, matcher: store.matcher)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows: [(post: String, names: [String])] = allRows.compactMap { row in
            guard postFilter.includes(post: row.post, matcher: store.matcher) else { return nil }
            if postFilter == .mine && !row.names.contains(where: { store.isMe($0) }) { return nil }
            let names = postFilter == .conflicts ? row.names.filter { conflicts.contains($0) } : row.names
            guard !names.isEmpty else { return nil }
            if trimmedQuery.isEmpty { return (row.post, names) }
            let postMatches = row.post.localizedCaseInsensitiveContains(trimmedQuery)
            let matchedNames = names.filter { name in
                name.localizedCaseInsensitiveContains(trimmedQuery)
                    || PinyinMatcher.matches(name: name, query: trimmedQuery)
            }
            if postMatches { return (row.post, names) }
            return matchedNames.isEmpty ? nil : (row.post, matchedNames)
        }
        GeometryReader { bounds in
            let wide = bounds.size.width >= 790 && typeSize < .xxLarge
            HStack(alignment: .top, spacing: 0) {
                if wide {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            controls(allRows: allRows, rows: rows)
                            memberIndex(rows)
                        }.padding(18)
                    }
                    .frame(width: min(410, bounds.size.width * 0.45))
                    Divider()
                }
                ScrollView {
                    LazyVStack(spacing: 18, pinnedViews: [.sectionHeaders]) {
                        if !wide { controls(allRows: allRows, rows: rows) }
                        Section {
                            resultRows(rows: rows, allRows: allRows, conflicts: conflicts)
                        } header: {
                            filterHeader(conflicts: conflicts)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, DS.Space.s)
                    .padding(.bottom, DS.Space.xl)
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            dismissSearchKeyboard()
            guard store.canSync else { return }
            let task = Task { @MainActor in
                let ok = await store.sync(full: false, userInitiated: true, source: "值班表下拉刷新")
                if ok && store.settings.syncViaWeb {
                    _ = await store.readDesktopNotes(mayLogin: true, weeksBack: 0)
                }
                return ok
            }
            let ok = await task.value
            guard !Task.isCancelled else { return }
            ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步全员排班与各组工作内容" : "同步失败"),
                                    style: ok ? .success : .error)
        }
        .appBackground()
        .navigationTitle("值班表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    dismissSearchKeyboard()
                }
                .fontWeight(.semibold)
            }
            if let onReturnHome {
                ToolbarItem(placement: .navigationBarLeading) {
                    WorkspaceHomeButton(action: onReturnHome)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                NavigationLink {
                    SwapHelperView(day: day)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .accessibilityLabel("找人换这天班")
                }
                NavigationLink {
                    WeekRosterView(containing: day)
                } label: {
                    Image(systemName: "tablecells")
                        .accessibilityLabel("所选日期全员周表")
                }
                NavigationLink {
                    MemberSearchView(anchor: day)
                } label: {
                    Image(systemName: "person.2.fill")
                        .accessibilityLabel("搜索全员排班")
                }
                if let onOpenSite {
                    Button {
                        dismissSearchKeyboard()
                        Haptics.tap()
                        onOpenSite()
                    } label: {
                        Image(systemName: "globe")
                            .accessibilityLabel("打开原值班网站")
                    }
                    .accessibilityIdentifier("roster.toolbar.site")
                }
            }
        }
        .onDisappear {
            dismissSearchKeyboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dutyTabReselected)) { note in
            if (note.object as? String) == "roster" {
                dismissSearchKeyboard()
                withAnimation(DS.Motion.snappy) {
                    day = .today
                    query = ""
                    postFilter = .all
                }
            }
        }
    }

    private func controls(allRows: Rows, rows: Rows) -> some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visiblePeople = Set(rows.flatMap(\.names)).count
        let off = allRows.filter { DayRules.isLeaveOrTrip($0.post, matcher: store.matcher) }
        let offCount = Set(off.flatMap(\.names)).count
        let assigned = Set(allRows.filter { row in !off.contains { $0.post == row.post } }.flatMap(\.names)).count

        // 顶部日期切换大卡
        return VStack(spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Button {
                    dismissSearchKeyboard()
                    Haptics.tap()
                    withAnimation(DS.Motion.snappy) { day = day.adding(days: -1) }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(DS.Palette.surfaceSunken, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("前一天")

                Spacer()

                DatePicker("日期", selection: date, displayedComponents: .date)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "zh_CN"))

                Spacer()

                Button {
                    dismissSearchKeyboard()
                    Haptics.tap()
                    withAnimation(DS.Motion.snappy) { day = day.adding(days: 1) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(DS.Palette.surfaceSunken, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("后一天")
            }

            DutyRosterWeek(day: day) { chosen in
                dismissSearchKeyboard()
                day = chosen
                Haptics.select()
            }
            Divider()

            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                : AnyLayout(HStackLayout(spacing: DS.Space.xs))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.dateText)
                        .font(DS.Font.headline)
                    if postFilter != .all || !trimmedQuery.isEmpty {
                        Text("筛选结果 · \(visiblePeople) 人 · \(rows.count) 岗")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                    }
                    Text(allRows.isEmpty ? "暂无全员排班" : "\(allRows.count) 岗 · 在班 \(assigned) 人 · 休假或出差 \(offCount) 人")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if day != .today {
                    Button {
                        dismissSearchKeyboard()
                        Haptics.tap()
                        withAnimation(DS.Motion.snappy) { day = .today }
                    } label: {
                        Text("回到今天")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Chip(text: "今天", color: DS.Palette.accent, icon: "sun.max.fill")
                }
            }

            // 快捷搜索与岗位筛选条
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("搜同事姓名、拼音或岗位…", text: $query)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { dismissSearchKeyboard() }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 44, height: 44)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("清空搜索")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))

                if searchFocused {
                    Button("收起") {
                        dismissSearchKeyboard()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Palette.accent)
                    .buttonStyle(.plain)
                }
            }
            DutyDateChangesLink(day: day)
        }
        .card()
    }

    private func filterHeader(conflicts: Set<String>) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Menu {
                Button("前一天") { day = day.adding(days: -1) }
                Button("后一天") { day = day.adding(days: 1) }
                Button("回到今天") { day = .today }
            } label: {
                HStack(spacing: 5) {
                    Text("\(day.month)/\(day.day)").font(.body.weight(.semibold).monospacedDigit())
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .frame(minWidth: 44, minHeight: 44)
                .fixedSize()
            }
            .accessibilityLabel(day.description + "，切换日期")
            .accessibilityIdentifier("duty.roster.date")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PostFilter.allCases.filter { $0 != .conflicts || !conflicts.isEmpty || postFilter == .conflicts }) { item in
                        let active = postFilter == item
                        Button {
                            dismissSearchKeyboard()
                            Haptics.select()
                            withAnimation(DS.Motion.snappy) { postFilter = item }
                        } label: {
                            DutySectionLabel(title: item.rawValue, selected: active)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(DS.Palette.background)
    }

    private func memberIndex(_ rows: Rows) -> some View {
        let people = Set(rows.flatMap(\.names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return LazyVStack(alignment: .leading, spacing: 8) {
            Text("\(people.count) 人 · \(rows.count) 岗").font(.headline.monospacedDigit())
            ForEach(people, id: \.self) { name in
                NavigationLink { MemberScheduleView(name: name, anchor: day) } label: {
                    HStack(spacing: 10) {
                        Avatar(name: name, size: 30)
                        Text(name).font(.body.weight(.medium)).foregroundStyle(.primary)
                        Spacer()
                        Text(rows.filter { $0.names.contains(name) }.map(\.post).joined(separator: "、"))
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        }.card()
    }

    @ViewBuilder
    private func resultRows(rows: Rows, allRows: Rows, conflicts: Set<String>) -> some View {
        if !conflicts.isEmpty {
            Button {
                dismissSearchKeyboard()
                query = ""
                postFilter = postFilter == .conflicts ? .all : .conflicts
            } label: {
                HStack {
                    Label("\(conflicts.count) 人同时排有工作与休假", systemImage: "calendar.badge.exclamationmark")
                        .font(.subheadline).foregroundStyle(DS.Palette.warning)
                    Spacer(minLength: 6)
                    Text(postFilter == .conflicts ? "查看全部" : "核对").font(.subheadline.bold())
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("roster.conflictingPosts")
        }
        if store.settings.syncState?.isFailure == true {
            NavigationLink { DiagnosticsView() } label: {
                Label("同步未成功 · 核对上次排班与同步状态", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(DS.Palette.warning)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        Group {
            if rows.isEmpty {
                AppEmptyStateCard(
                    icon: "tablecells",
                    title: allRows.isEmpty
                        ? (store.roster.isEmpty ? "暂无全员排班数据" : "这一天暂无排班")
                        : "当前筛选无匹配结果",
                    message: allRows.isEmpty
                        ? (store.roster.isEmpty
                            ? "同步时 App 会读取「值班查看」全员排班；下拉即可刷新。"
                            : "只能查看值班网站上已发布排班的日期，可左右滑切换其他日期。")
                        : "清空搜索关键词或切回「全部」岗位查看完整名单。"
                )
                if !allRows.isEmpty {
                    Button("清除全部筛选") {
                        query = ""
                        postFilter = .all
                        dismissSearchKeyboard()
                    }
                    .frame(minHeight: 44)
                }
            } else {
                ForEach(rows, id: \.post) { row in
                    let display = ShiftDisplay(raw: row.post, matcher: store.matcher)
                    let tint = display?.color ?? DS.Palette.accent
                    let groupKey = row.post.filter { !$0.isWhitespace }.uppercased()
                    let note = store.groupNotes[groupKey]
                    let diffCtx = store.desktopNoteDiffContext(for: row.post)
                    let hasMe = row.names.contains { store.isMe($0) }

                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        let heading = typeSize >= .xxLarge
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
                            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
                        heading {
                            IconBadge(icon: display?.symbol ?? "pin.fill", color: tint, size: 32)
                            Text(row.post)
                                .font(DS.Font.headline)
                            if hasMe {
                                Chip(text: "我在本岗", color: DS.Palette.accent)
                            }
                            if typeSize < .xxLarge { Spacer() }
                            Text("\(row.names.count) 人")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        let columns: [GridItem] = typeSize.isAccessibilitySize
                            ? [GridItem(.flexible())]
                            : [GridItem(.adaptive(minimum: personWidth), spacing: DS.Space.xs)]
                        LazyVGrid(columns: columns, alignment: .leading, spacing: DS.Space.xs) {
                            ForEach(row.names, id: \.self) { person in
                                let isMe = store.isMe(person)
                                NavigationLink {
                                    MemberScheduleView(name: person, anchor: day)
                                } label: {
                                    HStack(spacing: 6) {
                                        Avatar(name: person, size: 22)
                                        Text(person)
                                            .font(.subheadline.weight(isMe ? .bold : .medium))
                                            .foregroundStyle(isMe ? .white : .primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 44)
                                    .background(
                                        isMe ? DS.Palette.accentFill : DS.Palette.surfaceSunken,
                                        in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let note, !note.isEmpty {
                            GroupNoteView(
                                group: nil,
                                note: note,
                                previousNote: diffCtx.previous,
                                changedAt: diffCtx.changedAt
                            )
                            .padding(10)
                            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                    }
                    .card(tint: hasMe ? DS.Palette.accent : nil)
                }
            }
        }
        // 仅在下方排班内容区响应左右划切日，避免滑动顶部岗位筛选胶囊时误切日期
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
            dismissSearchKeyboard()
            withAnimation(DS.Motion.snappy) {
                if value.translation.width < -60 { day = day.adding(days: 1) }
                if value.translation.width > 60 { day = day.adding(days: -1) }
            }
        })
        .simultaneousGesture(TapGesture().onEnded {
            if searchFocused { dismissSearchKeyboard() }
        })
    }

}

/// 轻量拼音匹配器：支持中文全拼与首字母缩写搜索（如输入 "wy" 或 "wuyong" 命中「吴庸」）
@MainActor
enum PinyinMatcher {
    private static var cache: [String: (full: String, initials: String)] = [:]

    static func matches(name: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if name.localizedCaseInsensitiveContains(q) { return true }
        let keys = pinyinKeys(for: name)
        return keys.full.contains(q) || keys.initials.contains(q)
    }

    static func pinyinKeys(for text: String) -> (full: String, initials: String) {
        if let cached = cache[text] { return cached }

        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let latin = (mutable as String).lowercased()
        let words = latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let full = words.joined()
        let initials = words.compactMap(\.first).map(String.init).joined()
        let result = (full, initials)

        if cache.count > 512 { cache.removeAll(keepingCapacity: true) }
        cache[text] = result
        return result
    }
}
