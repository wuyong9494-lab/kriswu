import AppIntents

/// iPhone 不允许 App 自己准点在后台运行，但「快捷指令 › 自动化」可以每天准点运行一个动作。
/// 这里提供「发送值班提醒到微信」动作，在自动化里设成 7:30 / 20:30 运行，微信就能准时收到。
enum ReminderDay: String, AppEnum {
    case today
    case tomorrow
    case week

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "哪天")
    static let caseDisplayRepresentations: [ReminderDay: DisplayRepresentation] = [
        .today: "今天",
        .tomorrow: "明天",
        .week: "下周",
    ]
}

/// 统一外部账号边界：外部注册/访客账号禁止通过 Siri 或快捷指令读取、同步或写入内部值班数据。
private enum DutyShortcutAccessGuard {
    static let deniedMessage = "当前为外部账号，内部值班与排班快捷指令仅对内部人员开放。"
}

/// 在「快捷指令 › 自动化」里设成每天 7:00 运行，保证 7:30 的提醒用的是最新排班。
struct SyncScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "同步排班"
    static let description = IntentDescription("从值班网站取最新排班，发现变动马上通知，并更新提醒、小组件。手机在后台运行 App 的时间不固定，在「快捷指令 › 自动化」里每天设几个时间（如 9:00、12:00、15:00、18:00）运行它，排班变动就能及时知道。")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let store = AppStore.shared
        guard store.canSync else { return .result(dialog: "还没有设置排班网址") }
        await store.sync(full: false, source: "快捷指令")
        await store.sendDueWeChatReminders()
        await store.rescheduleNotifications()
        await store.performAutoBackupIfNeeded()
        // 快捷指令跑完 App 可能马上被系统收起：同步结果当场存好，不等延迟保存
        store.flushSave(wait: true)
        return .result(dialog: "\(store.settings.lastSyncMessage ?? "已同步")")
    }
}

struct SendWeChatReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "发送值班提醒到微信"
    static let description = IntentDescription("把今天、明天或接下来一周的分工发到微信（PushPlus）。在「快捷指令 › 自动化」里设成每天定时运行，就能准时收到。")

    @Parameter(title: "哪天", default: .today)
    var day: ReminderDay

    static var parameterSummary: some ParameterSummary {
        Summary("发送\(\.$day)的分工到微信")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let text: String
        if day == .week {
            text = await AppStore.shared.sendWeChatWeek()
        } else {
            text = await AppStore.shared.sendWeChatReminder(morning: day == .today)
        }
        // 发送途中可能顺带同步了最新排班：同步刷新本地提醒与小组件
        await AppStore.shared.rescheduleNotifications()
        // 「已发」记号当场存好，App 之后运行时不会再补发同一条
        AppStore.shared.flushSave(wait: true)
        return .result(dialog: "\(text)")
    }
}

// MARK: - 问 Siri

enum AskDay: String, AppEnum {
    case today, tomorrow, dayAfter

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "哪天")
    static let caseDisplayRepresentations: [AskDay: DisplayRepresentation] = [
        .today: "今天",
        .tomorrow: "明天",
        .dayAfter: "后天",
    ]

    var offset: Int { self == .today ? 0 : (self == .tomorrow ? 1 : 2) }
    var label: String { self == .today ? "今天" : (self == .tomorrow ? "明天" : "后天") }
}

/// 「嘿 Siri，值班提醒明天什么班」
struct AskShiftIntent: AppIntent {
    static let title: LocalizedStringResource = "我什么班"
    static let description = IntentDescription("说出今天、明天或后天你的分工和组别工作内容。")

    @Parameter(title: "哪天", default: .tomorrow)
    var day: AskDay

    static var parameterSummary: some ParameterSummary { Summary("我\(\.$day)什么班") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(value: DutyShortcutAccessGuard.deniedMessage, dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let store = AppStore.shared
        let date = DayKey.today.adding(days: day.offset)
        let text: String
        if let raw = store.shift(on: date) {
            let name = store.matcher.displayName(raw)
            let notes = store.notes(for: raw).map { "\($0.group)：\($0.note)" }.joined(separator: "；")
            text = "\(day.label)（\(date.dateText)）是\(name)。" + (notes.isEmpty ? "" : notes)
        } else {
            text = store.isCovered(date) ? "\(day.label)（\(date.dateText)）没给你排班。" : "\(day.label)（\(date.dateText)）还没有排班数据。"
        }
        return .result(value: text, dialog: "\(text)")
    }
}

/// 「值班提醒今天谁值遥测」
struct WhoOnDutyIntent: AppIntent {
    static let title: LocalizedStringResource = "谁值遥测"
    static let description = IntentDescription("说出今天、明天或后天值遥测的人（来自全员排班）。")

    @Parameter(title: "哪天", default: .today)
    var day: AskDay

    static var parameterSummary: some ParameterSummary { Summary("\(\.$day)谁值遥测") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(value: DutyShortcutAccessGuard.deniedMessage, dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let store = AppStore.shared
        let date = DayKey.today.adding(days: day.offset)
        let names = store.dayRoster(date).filter { WorkloadCounter.isDuty($0.post) }.flatMap(\.names)
        let text = names.isEmpty ? "\(day.label)（\(date.dateText)）还没看到遥测的安排。"
            : "\(day.label)（\(date.dateText)）值遥测的是\(names.joined(separator: "、"))。"
        return .result(value: text, dialog: "\(text)")
    }
}

/// 「值班提醒我下次遥测哪天」
struct NextDutyIntent: AppIntent {
    static let title: LocalizedStringResource = "我下次遥测"
    static let description = IntentDescription("说出你下一次遥测：网站已经排好就说排好的日子，没排就按遥测顺序推算。")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(value: DutyShortcutAccessGuard.deniedMessage, dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let store = AppStore.shared
        let today = DayKey.today
        let text: String
        // 和今天页、小组件同一个结果
        if let turn = store.myDutyTurn(), turn.scheduled, let next = turn.day {
            text = next == today ? "你今天值遥测。" : "你下次遥测是\(next.dateText)。"
        } else if let turn = store.myDutyTurn() {
            let ahead = turn.ahead == 0 ? "下一个就轮到你" : "前面还有\(turn.ahead)个人"
            text = "网站还没排。按顺序\(ahead)" + (turn.day.map { "，大约是\($0.dateText)。" } ?? "。")
        } else {
            text = "还看不出你下次遥测是哪天。"
        }
        return .result(value: text, dialog: "\(text)")
    }
}

/// 遥测下班后补觉：给「快捷指令 › 自动化」判断要不要打开勿扰 / 睡眠专注模式
struct RestAfterDutyIntent: AppIntent {
    static let title: LocalizedStringResource = "是不是遥测后补觉时间"
    static let description = IntentDescription("昨天值了遥测、现在还没到设定的补觉结束时间时返回「是」。在自动化里每天 8:40 运行：如果是，就打开「勿扰模式」或「睡眠」专注模式。")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(value: false, dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let store = AppStore.shared
        let resting = store.isRestingAfterDuty()
        let until = store.settings.restFocusUntil.text
        let text = resting ? "是，补觉到 \(until)" : "不是"
        return .result(value: resting, dialog: "\(text)")
    }
}

/// 「值班提醒记一笔」：不用打开 App，说完直接存进工作留痕
struct AddWorkNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "记一笔工作留痕"
    static let description = IntentDescription("把一句话存进工作留痕，带上日期和当天的班次。")

    /// 工作留痕加密存储，手机解锁后才能写
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "内容", requestValueDialog: "要记什么？")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !AppAccountManager.shared.isExternalRestricted else {
            return .result(dialog: "\(DutyShortcutAccessGuard.deniedMessage)")
        }
        let reply = WorkLogStore.shared.addNote(text) ? "记好了。" : "现在存不进去，解锁手机后再试一次。"
        return .result(dialog: "\(reply)")
    }
}

// MARK: - WUMIND AI 快捷指令（账号隔离）

/// 跨对话、作品与（已解锁内部）工作留痕的全局本机 FTS5 检索
struct SearchWuMindContentIntent: AppIntent {
    static let title: LocalizedStringResource = "全局检索 WUMIND"
    static let description = IntentDescription("在当前账号的历史对话、已生成作品（以及已解锁的内部工作留痕）中快速搜索关键词。")

    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "关键词", requestValueDialog: "想在 WUMIND 里搜索什么关键词？")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let msg = "请输入要搜索的关键词。"
            return .result(value: msg, dialog: "\(msg)")
        }
        let hits = WuMindGlobalSearchBridge.search(query: trimmed, limit: 5)
        guard !hits.isEmpty else {
            let msg = "未找到与「\(trimmed)」匹配的记录。"
            return .result(value: msg, dialog: "\(msg)")
        }
        let lines = hits.enumerated().map { idx, hit in
            "\(idx + 1). [\(hit.domain.title)] \(hit.title)"
        }.joined(separator: "；")
        let reply = "找到 \(hits.count) 条匹配：\(lines)。"
        return .result(value: reply, dialog: "\(reply)")
    }
}

/// 播报当前账号在 WUMIND 各工坊（生图、视频、PPT、3D）中的作品任务进度
struct CheckWuMindWorksIntent: AppIntent {
    static let title: LocalizedStringResource = "查看 WUMIND 作品进度"
    static let description = IntentDescription("播报当前账号在 WUMIND 工坊里正在生成、已完成和失败的作品数量及最新一条进度。")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let store = WuMindWorksStore.shared
        store.reloadForCurrentAccount()
        let works = store.works
        guard !works.isEmpty else {
            let msg = "当前账号还没有保存任何 WUMIND 作品记录。"
            return .result(value: msg, dialog: "\(msg)")
        }
        let active = works.filter(\.isInProgress)
        let completed = works.filter(\.isCompleted).count
        let failed = works.filter(\.isFailed).count
        let latest = works.first.map { "最新一条是「\($0.title)」（\($0.workType.title)·\($0.statusLabel)）" } ?? ""
        let reply = "当前共有 \(works.count) 个作品：\(active.count) 个进行中、\(completed) 个已完成、\(failed) 个失败。\(latest)"
        return .result(value: reply, dialog: "\(reply)")
    }
}

struct ShiftShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskShiftIntent(), phrases: [
            "\(.applicationName)\(\.$day)什么班",
            "\(.applicationName)我\(\.$day)上什么班",
            "问\(.applicationName)\(\.$day)什么班",
        ])
        AppShortcut(intent: WhoOnDutyIntent(), phrases: [
            "\(.applicationName)\(\.$day)谁值遥测",
            "\(.applicationName)\(\.$day)谁遥测",
        ])
        AppShortcut(intent: NextDutyIntent(), phrases: [
            "\(.applicationName)我下次遥测",
            "\(.applicationName)下次遥测哪天",
        ])
        AppShortcut(intent: SyncScheduleIntent(), phrases: [
            "\(.applicationName)同步排班",
        ])
        AppShortcut(intent: AddWorkNoteIntent(), phrases: [
            "\(.applicationName)记一笔",
            "用\(.applicationName)记一笔",
        ])
        AppShortcut(intent: CaptureRecordIntent(), phrases: [
            "\(.applicationName)录音留痕",
            "\(.applicationName)开始录音",
        ])
        AppShortcut(intent: CapturePhotoIntent(), phrases: [
            "\(.applicationName)拍照留痕",
        ])
        AppShortcut(intent: CapturePlanIntent(), phrases: [
            "\(.applicationName)拍数传计划",
            "\(.applicationName)发计划",
        ])
        AppShortcut(intent: SearchWuMindContentIntent(), phrases: [
            "\(.applicationName)全局搜索",
            "用\(.applicationName)搜索",
        ])
        AppShortcut(intent: CheckWuMindWorksIntent(), phrases: [
            "\(.applicationName)作品进度",
            "查看\(.applicationName)作品进度",
        ])
    }
}
