import SwiftUI

/// 组别说明：要做的事一条一行（网站上用「●」隔开的、「1. 2. 3.」编号的都拆开），
/// 电脑版表格右边那列的注意事项单独一块；太长时先显示前几条，点「展开全部」看完；
/// 48 小时内发生实质变动时，支持行级新增/修改/删除高亮并展示「刚更新」徽标。
struct GroupNoteView: View {
    /// 一天几个组时写上是哪个组
    let group: String?
    let note: String
    /// 注意事项那一块的底色（今天页的彩色卡片上用半透明白色）
    var cautionBackground: Color = Color.secondary.opacity(0.12)
    /// 上一次变动前的原文（用于行级 diff 高亮）
    var previousNote: String? = nil
    /// 最近一次变动时间（48 小时内显示「刚更新」与 diff 标记）
    var changedAt: Date? = nil
    /// 在亮色/深色 hero 卡片上时设为 true，让 diff 配色在彩色背景上也清晰
    var onDarkCard: Bool = false
    /// 是否显示顶部「刚更新 / 重要变动」胶囊（历史回溯列表已有外层状态栏时可关闭）
    var showBadge: Bool = true
    @State private var expanded = false

    private static let workPreview = 6
    private static let cautionPreview = 2

    init(
        group: String?,
        note: String,
        cautionBackground: Color = Color.secondary.opacity(0.12),
        previousNote: String? = nil,
        changedAt: Date? = nil,
        onDarkCard: Bool = false,
        showBadge: Bool = true
    ) {
        self.group = group
        self.note = note
        self.cautionBackground = cautionBackground
        self.previousNote = previousNote
        self.changedAt = changedAt
        self.onDarkCard = onDarkCard
        self.showBadge = showBadge
    }

    init(text: String, previousText: String? = nil, changedAt: Date? = nil, showBadge: Bool = true) {
        self.init(group: nil, note: text, previousNote: previousText, changedAt: changedAt, showBadge: showBadge)
    }

    private var isRecentlyChanged: Bool {
        guard let previousNote, previousNote != note else { return false }
        guard let changedAt else { return true }
        return Date().timeIntervalSince(changedAt) <= 48 * 3600
    }

    var body: some View {
        let showDiff = isRecentlyChanged
        let parts = GroupNotes.split(note)
        let prevParts = showDiff ? previousNote.map(GroupNotes.split) : nil

        let workDiffs: [GroupNoteDiffLine] = {
            if showDiff, let prevWork = prevParts?.work {
                return GroupNotes.diff(old: prevWork, new: parts.work)
            }
            return GroupNotes.displayLines(parts.work).map { GroupNoteDiffLine(kind: .unchanged, text: $0) }
        }()
        let cautionDiffs: [GroupNoteDiffLine] = {
            let cur = parts.caution ?? ""
            let prevC = prevParts?.caution ?? ""
            if cur.isEmpty && prevC.isEmpty { return [] }
            if showDiff {
                if prevC.isEmpty && !cur.isEmpty {
                    // 原先无注意事项、本次新增注意事项：所有新行标为新增高亮
                    return GroupNotes.displayLines(cur).map { GroupNoteDiffLine(kind: .added, text: $0) }
                }
                return GroupNotes.diff(old: prevC, new: cur)
            }
            return parts.caution.map(GroupNotes.displayLines)?.map { GroupNoteDiffLine(kind: .unchanged, text: $0) } ?? []
        }()

        let hasActualDiff = showDiff && (workDiffs.contains { $0.kind != .unchanged } || cautionDiffs.contains { $0.kind != .unchanged })
        let changeSeverity = hasActualDiff ? GroupNotes.classifyChange(old: previousNote, new: note).severity : .none
        let workPreviewCount: Int = {
            let base = min(workDiffs.count, Self.workPreview)
            // 避免预览刚好截在「新星规划：」这种分组标题行，顺带多展示下面 1 条或收掉孤立标题
            if base > 0, base < workDiffs.count, GroupNotes.isSectionHeader(workDiffs[base - 1].text) {
                return min(workDiffs.count, base + 1)
            }
            return base
        }()
        let long = workDiffs.count > workPreviewCount || cautionDiffs.count > Self.cautionPreview
        let shownWork = expanded ? workDiffs : Array(workDiffs.prefix(workPreviewCount))
        let shownCaution = expanded ? cautionDiffs : Array(cautionDiffs.prefix(Self.cautionPreview))

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if group != nil || (hasActualDiff && showBadge) {
                HStack(spacing: 6) {
                    if let group {
                        Text(group).font(DS.Font.headline)
                    }
                    if hasActualDiff && showBadge {
                        Text(changeSeverity == .highPriority ? "重要变动" : "刚更新")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (changeSeverity == .highPriority
                                    ? (onDarkCard ? Color.orange.opacity(0.55) : DS.Palette.warning.opacity(0.20))
                                    : (onDarkCard ? Color.black.opacity(0.32) : DS.Palette.success.opacity(0.16))),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(onDarkCard ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.75)
                            )
                            .foregroundStyle(
                                changeSeverity == .highPriority
                                    ? (onDarkCard ? Color.white : DS.Palette.warning)
                                    : (onDarkCard ? Color.white : DS.Palette.success)
                            )
                    }
                }
            }
            if !shownWork.isEmpty {
                diffLines(shownWork, isCaution: false)
            }
            if !shownCaution.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label("注意事项", systemImage: "exclamationmark.triangle.fill")
                        .font(DS.Font.caption.weight(.semibold))
                        .foregroundStyle(onDarkCard ? Color(red: 0.98, green: 0.80, blue: 0.42) : DS.Palette.warning)
                    diffLines(shownCaution, isCaution: true)
                }
                .padding(DS.Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cautionBackground, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                        .strokeBorder(onDarkCard ? Color(red: 0.98, green: 0.78, blue: 0.38).opacity(0.32) : DS.Palette.warning.opacity(0.28),
                                      lineWidth: 0.75)
                )
            }
            if long {
                Button(expanded ? "收起" : "展开全部（\(workDiffs.count + cautionDiffs.count) 条）") {
                    withAnimation(DS.Motion.spring) { expanded.toggle() }
                }
                .font(DS.Font.caption.weight(.semibold))
                .foregroundStyle(onDarkCard ? Color(red: 0.66, green: 0.88, blue: 1.0) : DS.Palette.accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func diffLines(_ items: [GroupNoteDiffLine], isCaution: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                let isHeader = GroupNotes.isSectionHeader(item.text)
                switch item.kind {
                case .unchanged:
                    Text(item.text)
                        .font(isHeader ? DS.Font.callout.weight(.semibold) : DS.Font.body)
                        .foregroundStyle(
                            isHeader
                                ? (onDarkCard ? Color(red: 0.66, green: 0.88, blue: 1.0) : DS.Palette.accent)
                                : (isCaution
                                    ? (onDarkCard ? Color(red: 0.97, green: 0.93, blue: 0.85) : DS.Palette.textPrimary)
                                    : (onDarkCard ? Color(red: 0.91, green: 0.94, blue: 0.98) : DS.Palette.textPrimary))
                        )
                        .padding(.top, isHeader && idx > 0 ? 4 : 0)
                        .fixedSize(horizontal: false, vertical: true)
                case .added:
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("+")
                            .font(.caption.weight(.heavy).monospaced())
                            .foregroundStyle(onDarkCard ? Color(red: 0.56, green: 0.96, blue: 0.68) : DS.Palette.success)
                        Text(item.text)
                            .font(DS.Font.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((onDarkCard ? Color.black.opacity(0.28) : DS.Palette.success.opacity(0.12)),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(onDarkCard ? Color(red: 0.56, green: 0.96, blue: 0.68).opacity(0.32) : Color.clear,
                                          lineWidth: 0.75)
                    )
                case .changed:
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("~")
                                .font(.caption.weight(.heavy).monospaced())
                                .foregroundStyle(onDarkCard ? Color(red: 1.0, green: 0.85, blue: 0.36) : DS.Palette.warning)
                            Text(item.text)
                                .font(DS.Font.body.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let old = item.previous, !old.isEmpty {
                            Text("原：\(old)")
                                .font(.caption2)
                                .foregroundStyle(onDarkCard ? Color.white.opacity(0.84) : DS.Palette.textSecondary)
                                .strikethrough()
                                .padding(.leading, 14)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((onDarkCard ? Color.black.opacity(0.30) : DS.Palette.warning.opacity(0.12)),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                case .removed:
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("-")
                            .font(.caption.weight(.heavy).monospaced())
                            .foregroundStyle(onDarkCard ? Color.white.opacity(0.82) : DS.Palette.danger.opacity(0.85))
                        Text(item.text)
                            .font(.caption)
                            .strikethrough()
                            .foregroundStyle(onDarkCard ? Color.white.opacity(0.82) : DS.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                }
            }
        }
    }
}
