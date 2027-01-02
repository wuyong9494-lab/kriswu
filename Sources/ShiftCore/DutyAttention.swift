/// Deterministic ordering does not mark a notice read or accept any schedule change.
enum DutyAttention: Int, CaseIterable, Hashable {
    case handoff, review, sync, reminders, signature, source, identify, empty, notice

    static func visible(_ available: Set<Self>, expanded: Bool) -> [Self] {
        let ordered = allCases.filter { available.contains($0) }
        return expanded ? ordered : Array(ordered.prefix(1))
    }
}

/// Use status values only, never raw messages that may contain URLs or names.
enum DutySyncHealth: Equatable {
    case syncing, changed, login, interrupted, incomplete, empty, notPublished, local, current

    init(syncing: Bool, changes: Bool, login: Bool, failed: Bool, incomplete: Bool,
         hasData: Bool, hasToday: Bool, confirmed: Bool) {
        if syncing { self = .syncing }
        else if login { self = .login }
        else if changes { self = .changed }
        else if failed { self = .interrupted }
        else if incomplete { self = .incomplete }
        else if !hasData { self = .empty }
        else if !confirmed { self = .local }
        else if !hasToday { self = .notPublished }
        else { self = .current }
    }

    var title: String {
        switch self {
        case .syncing: return "正在同步排班"
        case .changed: return "新班表待确认"
        case .login: return "排班登录已失效"
        case .interrupted: return "同步中断"
        case .incomplete: return "班表可能不完整"
        case .empty: return "没有排班数据"
        case .notPublished: return "今日未发布"
        case .local: return "本机记录"
        case .current: return "排班已同步"
        }
    }

    var action: String {
        switch self {
        case .syncing: return "等待本次同步结束后再核对日期范围。"
        case .changed: return "在首页核对新旧班表，确认前保留原记录。"
        case .login: return "打开账号与同步，重新登录排班网站。"
        case .interrupted: return "检查网络和排班来源，在首页下拉重试。"
        case .incomplete: return "先核对日期范围和网站排班，再决定是否重新同步。"
        case .empty: return "核对排班来源和姓名，再执行同步或导入。"
        case .notPublished: return "核对网站是否已发布今天的班表。未发布的日期不能算作休息。"
        case .local: return "尚无网站同步成功记录，请核对导入来源。"
        case .current: return "可在值班表按日期查询已保存的岗位。"
        }
    }
}
