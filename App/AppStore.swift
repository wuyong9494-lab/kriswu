import SwiftUI
import UserNotifications

/// state.json：设置、我的排班。只用来写；读的时候一段一段容错地读（AppStore.init）
private struct PersistedState: Encodable {
    var settings: AppSettings
    var schedule: [String: String]
    /// 已经取到过排班结果的日子（包括没给我排班的日子）
    var covered: [String]?
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    /// 正在从本地存档重载（解锁后恢复、退出演示）：跳过非管理员拦截、基准重置、二次存盘与重排提醒，避免破坏本地设置或误删管理员规则
    private var isRestoringPersistedState = false

    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            // 只有影响统计、推算的设置变了才清缓存：勾清单、同步记录、提醒开关这些不用重算
            if !settings.sameData(as: oldValue) {
                workloadCache = [:]
                restWarningsCache = nil
                dataRevision &+= 1
            }
            if isRestoringPersistedState {
                if settings.shiftTypes != oldValue.shiftTypes {
                    matcher = ShiftMatcher(types: settings.shiftTypes)
                    publishedDays = Self.published(in: roster, matcher: matcher)
                }
                applyCustomHolidays()
                return
            }
            // 不是管理员：统计口径、班次类型这些改不了（同步自动更新的不受影响）。
            // 界面上这些地方本来就是灰的；万一从别处改到了，换回原样并明说，不悄悄跳回去
            if !canEdit {
                let fixed = settings.keepingAdminFields(of: oldValue)
                if fixed != settings {
                    settings = fixed
                    ToastCenter.shared.show(role == .manager ? "管理者只能查看，这项没有改" : "这项只有管理员能改，已恢复原样",
                                            style: .error)
                }
                guard settings != oldValue else { return }
            }
            if settings.aliases != oldValue.aliases || settings.sourceURL != oldValue.sourceURL ||
                settings.sourceUsername != oldValue.sourceUsername || settings.syncViaWeb != oldValue.syncViaWeb ||
                settings.desktopNotesURL != oldValue.desktopNotesURL {
                desktopFetch?()
                desktopPageText = nil
                settings.lastDesktopNotesAttempt = nil
            }
            if DutySite.origin(settings.sourceURL) != DutySite.origin(oldValue.sourceURL) {
                if settings.sourceUsername == oldValue.sourceUsername { settings.sourceUsername = "" }
                settings.apiSignature = nil
                settings.loginExpiredNotified = false
                settings.syncFailureCount = 0
                settings.lastSyncAttempt = nil
            }
            if settings.aliases != oldValue.aliases { settings.nextSyncIsBaseline = true }
            if settings.shiftTypes != oldValue.shiftTypes {
                matcher = ShiftMatcher(types: settings.shiftTypes)
                publishedDays = Self.published(in: roster, matcher: matcher)
            }
            if settings.customHolidayOff != oldValue.customHolidayOff || settings.customHolidayWork != oldValue.customHolidayWork
                || settings.saturdayIsWorkday != oldValue.saturdayIsWorkday
                || settings.downloadedHolidayOff != oldValue.downloadedHolidayOff
                || settings.downloadedHolidayWork != oldValue.downloadedHolidayWork
                || settings.workloadRules != oldValue.workloadRules || settings.workloadOverrides != oldValue.workloadOverrides
                || settings.accentTheme != oldValue.accentTheme
                || settings.voiceIdentifier != oldValue.voiceIdentifier || settings.voiceRate != oldValue.voiceRate
                || settings.profiles != oldValue.profiles || settings.ruleHistory != oldValue.ruleHistory {
                applyCustomHolidays()
            }
            save()
            let taskDeadlineChanged = settings.taskDeadlineReminder != oldValue.taskDeadlineReminder
                || settings.taskDeadlineReminderTime != oldValue.taskDeadlineReminderTime
                || settings.taskDeadlineFollowUp != oldValue.taskDeadlineFollowUp
                || settings.dutyTimeSensitive != oldValue.dutyTimeSensitive
            if taskDeadlineChanged {
                scheduleTaskDeadlineReminderNow()
            }
            let passUpcomingChanged = settings.passUpcomingReminder != oldValue.passUpcomingReminder
                || settings.passUpcomingLeadMinutes != oldValue.passUpcomingLeadMinutes
                || settings.dutyTimeSensitive != oldValue.dutyTimeSensitive
            if passUpcomingChanged {
                scheduleUpcomingPassRemindersNow()
            }
            // 只是记账（同步记录、已发标记、提示文字）：不用重排提醒、刷新小组件（小组件每天刷新次数有限）
            var withoutTaskDeadlineOnly = settings
            withoutTaskDeadlineOnly.taskDeadlineReminder = oldValue.taskDeadlineReminder
            withoutTaskDeadlineOnly.taskDeadlineReminderTime = oldValue.taskDeadlineReminderTime
            withoutTaskDeadlineOnly.taskDeadlineFollowUp = oldValue.taskDeadlineFollowUp
            withoutTaskDeadlineOnly.passUpcomingReminder = oldValue.passUpcomingReminder
            withoutTaskDeadlineOnly.passUpcomingLeadMinutes = oldValue.passUpcomingLeadMinutes
            if !withoutTaskDeadlineOnly.onlyBookkeepingChanged(from: oldValue) { requestReschedule() }
        }
    }
    @Published private(set) var schedule: [DayKey: String] {
        didSet {
            dutyTurnCache = nil
            workloadCache = [:]
            dataRevision &+= 1
        }
    }
    /// 已经取到过结果的日子：有排班的显示班次，没排班的显示「未排班」；不在这里的日子还没有数据
    @Published private(set) var covered: Set<DayKey>
    /// 全员排班（姓名 → 日期 → 岗位），只存在手机上，用于搜索成员
    @Published private(set) var roster: Roster = [:] {
        didSet {
            publishedDays = Self.published(in: roster, matcher: matcher)
            dutyTurnCache = nil
            workloadCache = [:]
            dataRevision &+= 1
        }
    }
    /// 网站上已经正式排了班的日子：这一天有人排了组别（组A–E）或遥测。
    /// 只有提前申请的请假、调休、出差的日子还没排班，不能当成「这天大家都在上日常班」。
    @Published private(set) var publishedDays: Set<DayKey> = []

    static func published(in roster: Roster, matcher: ShiftMatcher) -> Set<DayKey> {
        var result = Set<DayKey>()
        for days in roster.values {
            for (day, raw) in days where !result.contains(day) {
                let posts = matcher.posts(raw).map(matcher.displayName)
                if posts.contains(where: { WorkloadBalance.isGroup($0) || WorkloadCounter.isDuty($0) }) { result.insert(day) }
            }
        }
        return result
    }
    @Published private(set) var isSyncing = false
    /// 上次读电脑版页面时看到的文字（只在内存里，排查用）
    @Published var desktopPageText: String?
    /// 发数传计划：这次打开 App 读到的计划、哪几家已经发了（只在内存里，不存）
    @Published var passPlan = PassPlanSession()

    // Keep the legacy weekly-planner.json and its account untouched on disk.
    // Current department data belongs only to the signed-in in-memory workspace.
    lazy var department = SatOpsAccount(app: self)
    /// 同步记录、「排班有更新」、清单历史（单独存在 records.json）
    @Published var records = RecordsState() {
        didSet { if records != oldValue { saveSide(records, to: Self.recordsURL, blocked: recordsBlocked) } }
    }
    /// 数传计划历史批次快照（最多 20 批，单独存在 passplan-history.json）
    @Published var passPlanHistory: [PassPlanBatchSnapshot] = [] {
        didSet { if passPlanHistory != oldValue { saveSide(passPlanHistory, to: Self.passPlanHistoryURL, blocked: passPlanHistoryBlocked) } }
    }
    /// 数传计划纠偏词典（卫星名 / 地面站名，单独存在 passplan-aliases.json）
    @Published var passPlanAliases = PassPlanAliasDictionary() {
        didSet { if passPlanAliases != oldValue { saveSide(passPlanAliases, to: Self.passPlanAliasesURL, blocked: passPlanAliasesBlocked) } }
    }
    /// 这几份文件在、却读不出来（手机还没解锁过）：这次不写，免得用空的盖掉
    private(set) var recordsBlocked = false
    private var passPlanHistoryBlocked = false
    private var passPlanAliasesBlocked = false

    private static var recordsURL: URL { dataFolder.appendingPathComponent("records.json") }
    private static let passPlanHistoryURL: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("passplan-history.json")
    }()
    private static let passPlanAliasesURL: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("passplan-aliases.json")
    }()

    /// 记录当前数传计划会话到历史批次快照（用于下次拍图变更对比与交接班回溯）。
    func savePassPlanSnapshot(label: String? = nil, sourceSummary: String = "") {
        guard !passPlan.rows.isEmpty, !Self.isDemo else { return }
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.dateFormat = "MM-dd HH:mm"
        let resolvedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (resolvedLabel?.isEmpty == false) ? resolvedLabel! : "批次 \(df.string(from: Date()))"
        let snapshot = PassPlanBatchSnapshot(
            createdAt: Date(),
            label: title,
            rows: passPlan.rows,
            layout: passPlan.layout,
            batchRoutes: passPlan.batchRoutes,
            ledger: passPlan.delivery,
            sourceSummary: sourceSummary,
            executionOwner: passPlan.executionOwner,
            importedAt: passPlan.importedAt
        )
        passPlanHistory = PassPlanBatchHistory.append(snapshot, to: passPlanHistory, limit: 20)
    }

    @discardableResult
    func recordPassPlanCorrection(before: PassPlanRow, after: PassPlanRow) -> [(field: String, from: String, to: String)] {
        var dict = passPlanAliases
        let learned = dict.recordCorrection(before: before, after: after)
        if !learned.isEmpty {
            passPlanAliases = dict
        }
        return learned
    }

    func deletePassPlanAlias(isStation: Bool, key: String) {
        var dict = passPlanAliases
        if isStation {
            dict.stationAliases.removeValue(forKey: key)
        } else {
            dict.satelliteAliases.removeValue(forKey: key)
        }
        passPlanAliases = dict
    }

    /// 历史快照供回看与对比，提醒仅采用通过身份与日期校验的计划。
    func activeOrRecentPassPlanRows(now: Date = Date()) -> [PassPlanRow] {
        DutyExecutionSource.reminderRows(store: self, now: now)
    }

    private func saveSide<T: Encodable & Sendable>(_ value: T, to url: URL, blocked: Bool) {
        if Self.isDemo || persistenceBlocked || blocked { return }
        StateWriter.shared.write(to: url) { try? JSONEncoder().encode(value) }
    }

    /// 读单独存的一份（周会、记录）。还没有这个文件、旧的设置存档里有这些字段时，从旧设置搬过来，马上写成文件
    /// （写进去之前设置存档里的旧字段还在，写不进去就这次都不存盘，旧字段不会丢）。
    /// 返回：读到的值、文件在却读不出来（这次不写）
    private static func loadSide<T: Codable>(_ type: T.Type, url: URL, legacySettings: Any?, names: [String: String],
                                             defaults: T, migrationFailed: inout Bool) -> (T, blocked: Bool) {
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists {
            guard let data = try? Data(contentsOf: url) else { return (defaults, true) }
            return (TolerantCoding.decode(type, data: data, defaults: defaults), false)
        }
        guard let legacy = LegacySettings.extract(names, from: legacySettings) else { return (defaults, false) }
        let value = TolerantCoding.decode(type, from: legacy, defaults: defaults)
        // 演示模式下也写：搬的是手机上真实的旧数据（不写的话，退出演示后存设置会把旧字段丢掉）
        do {
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            migrationFailed = true
        }
        return (value, false)
    }

    private static var rosterURL: URL { dataFolder.appendingPathComponent("roster.json") }

    private static var sourcesURL: URL { dataFolder.appendingPathComponent("roster-sources.json") }
    private static var logURL: URL { dataFolder.appendingPathComponent("roster-log.json") }

    /// 每条全员排班的来源（从哪读的、什么时候）
    private(set) var rosterSources: RosterSources = [:]
    /// 排班变动历史（网站上谁哪天的岗位变了），最近 3000 条
    @Published private(set) var rosterLog: [RosterEdit] = []
    private var rosterBlocked = false
    private var sourcesBlocked = false
    private var logBlocked = false
    private var protectedDataObserver: NSObjectProtocol?

    private static func quarantineBadFile(_ data: Data, original: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let base = original.deletingPathExtension().lastPathComponent
        let backup = original.deletingLastPathComponent().appendingPathComponent("\(base).bad-\(stamp).json")
        try? data.write(to: backup, options: .atomic)
    }

    private static func loadSources() -> (RosterSources, blocked: Bool) {
        let exists = FileManager.default.fileExists(atPath: sourcesURL.path)
        guard let data = try? Data(contentsOf: sourcesURL) else { return ([:], exists) }
        guard let raw = try? JSONDecoder().decode([String: [String: Provenance]].self, from: data) else {
            quarantineBadFile(data, original: sourcesURL)
            return ([:], false)
        }
        let parsed = raw.mapValues { days in
            Dictionary(days.compactMap { k, v in DayKey(string: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        }
        return (parsed, false)
    }

    private static func loadLog(matcher: ShiftMatcher) -> ([RosterEdit], blocked: Bool) {
        let exists = FileManager.default.fileExists(atPath: logURL.path)
        guard let data = try? Data(contentsOf: logURL) else { return ([], exists) }
        guard let log = try? JSONDecoder().decode([RosterEdit].self, from: data) else {
            quarantineBadFile(data, original: logURL)
            return ([], false)
        }
        // 以前把只是写法不同的（「值班交班前」→「值班交接前」）也记成了变动：读出来时去掉
        return (log.filter { !RosterMerger.sameMeaning($0.old, $0.new, matcher: matcher) }, false)
    }

    private func saveSourcesAndLog() {
        if Self.isDemo || persistenceBlocked { return }
        if !sourcesBlocked {
            let sources = rosterSources
            // 几百天 × 几十人：编码、写盘都放到后台
            StateWriter.shared.write(to: Self.sourcesURL) {
                try? JSONEncoder().encode(sources.mapValues { days in
                    Dictionary(uniqueKeysWithValues: days.map { ($0.key.description, $0.value) })
                })
            }
        }
        if !logBlocked {
            let log = rosterLog
            StateWriter.shared.write(to: Self.logURL) { try? JSONEncoder().encode(log) }
        }
    }

    private static func loadRoster() -> (Roster, blocked: Bool) {
        let exists = FileManager.default.fileExists(atPath: rosterURL.path)
        guard let data = try? Data(contentsOf: rosterURL) else { return ([:], exists) }
        guard let raw = try? JSONDecoder().decode([String: [String: String]].self, from: data) else {
            quarantineBadFile(data, original: rosterURL)
            return ([:], false)
        }
        let parsed = raw.mapValues { days in
            Dictionary(days.compactMap { k, v in DayKey(string: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        }
        return (parsed, false)
    }

    private func saveRoster() {
        if Self.isDemo || persistenceBlocked || rosterBlocked { return }
        let roster = roster
        StateWriter.shared.write(to: Self.rosterURL) {
            try? JSONEncoder().encode(roster.mapValues { days in
                Dictionary(uniqueKeysWithValues: days.map { ($0.key.description, $0.value) })
            })
        }
    }

    private static let restoreStore: DutyRestoreStore = {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return DutyRestoreStore(root: root)
    }()
    // A locked or incomplete slot must never silently fall back to a stale legacy file.
    private static var activeFolder: URL? = try? restoreStore.current()
    private static var dataFolder: URL {
        activeFolder ?? restoreStore.root.appendingPathComponent("unavailable", isDirectory: true)
    }
    private static var fileURL: URL { dataFolder.appendingPathComponent("state.json") }

    private init() {
        let data = try? Data(contentsOf: Self.fileURL)
        let state = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        // 文件在、却读不出来（手机重启后还没解锁过，文件受保护）：这次不存盘，免得用空数据把真数据盖掉
        persistenceBlocked = Self.activeFolder == nil || (data == nil && FileManager.default.fileExists(atPath: Self.fileURL.path))
        // 读出来了但解析不了：带时间另存一份（不覆盖以前存的），别让下次保存把它覆盖掉
        if let data, state == nil {
            Self.quarantineBadFile(data, original: Self.fileURL)
        }
        // 设置一项一项容错地读：某一项坏了只有那一项用默认值
        settings = state.map { AppSettings.load(from: $0["settings"]) } ?? AppSettings()
        var schedule: [DayKey: String] = [:]
        for (k, v) in state?["schedule"] as? [String: String] ?? [:] {
            if let day = DayKey(string: k) { schedule[day] = v }
        }
        self.schedule = schedule
        // 旧版设置中的记录在第一次打开时单独保存
        var migrationFailed = false
        let legacy = state?["settings"]
        let loadedRecords = Self.loadSide(RecordsState.self, url: Self.recordsURL, legacySettings: legacy,
                                          names: LegacySettings.records, defaults: RecordsState(), migrationFailed: &migrationFailed)
        records = loadedRecords.0
        recordsBlocked = loadedRecords.blocked
        let loadedPassHistory = Self.loadSide([PassPlanBatchSnapshot].self, url: Self.passPlanHistoryURL, legacySettings: nil,
                                              names: [:], defaults: [], migrationFailed: &migrationFailed)
        passPlanHistory = loadedPassHistory.0
        passPlanHistoryBlocked = loadedPassHistory.blocked
        let loadedPassAliases = Self.loadSide(PassPlanAliasDictionary.self, url: Self.passPlanAliasesURL, legacySettings: nil,
                                              names: [:], defaults: PassPlanAliasDictionary(), migrationFailed: &migrationFailed)
        passPlanAliases = loadedPassAliases.0
        passPlanAliasesBlocked = loadedPassAliases.blocked
        // 搬的时候没写进去：这次都不存盘（设置存档里的旧字段还在，下次再搬）
        if migrationFailed { persistenceBlocked = true }
        if Self.activeFolder == nil { recordsBlocked = true }
        if let saved = state?["covered"] as? [String] {
            covered = Set(saved.compactMap(DayKey.init(string:)))
        } else if let lo = schedule.keys.min(), let hi = schedule.keys.max() {
            // 旧版本没记录：把已有排班的首尾之间都算作取到过
            var days = Set<DayKey>()
            var d = lo
            while d <= hi { days.insert(d); d = d.adding(days: 1) }
            covered = days
        } else {
            covered = []
        }
        // 先用已读设置建好 matcher，再读全员排班、来源与日志
        matcher = ShiftMatcher(types: settings.shiftTypes)
        let loadedRoster = Self.loadRoster()
        roster = loadedRoster.0
        rosterBlocked = loadedRoster.blocked
        let loadedSources = Self.loadSources()
        rosterSources = loadedSources.0
        sourcesBlocked = loadedSources.blocked
        let loadedLog = Self.loadLog(matcher: matcher)
        rosterLog = loadedLog.0
        logBlocked = loadedLog.blocked
        // 存档读不出来（损坏、手机还没解锁过）时设置是默认的，版本号看不出新旧：不能因此把全员排班清掉
        if state == nil || persistenceBlocked || rosterBlocked { settings.rosterVersion = Self.rosterVersion }
        // 旧版本把手机版「值班查看」读错了（人名当成岗位），清掉重新读
        if settings.rosterVersion < Self.rosterVersion {
            roster = [:]
            saveRoster()
            rosterSources = [:]
            rosterLog = []
            saveSourcesAndLog()
            settings.leaveSources = []
            settings.rosterVersion = Self.rosterVersion
            settings.lastSync = nil   // 打开 App 后马上重新同步
            save()
        }
        if Self.activeFolder == nil {
            rosterBlocked = true
            sourcesBlocked = true
            logBlocked = true
        }
        publishedDays = Self.published(in: roster, matcher: matcher)
        applyCustomHolidays()
        // 既有设置由 AppSettings.load 迁移，新设备直接进入新版值班站。
        if settings.sourceURL.trimmingCharacters(in: .whitespaces).isEmpty, let builtIn = Self.builtInSiteURL {
            settings.sourceURL = builtIn
            settings.syncViaWeb = true
        }
        if !Self.isDemo && !persistenceBlocked {
            Keychain.bindLegacyDutyOrigin(settings.sourceURL)
        }
        if Self.isDemo {
            loadDemoData()
        } else if persistenceBlocked || rosterBlocked || sourcesBlocked || logBlocked || recordsBlocked || passPlanHistoryBlocked || passPlanAliasesBlocked {
            // 手机重启后首次解锁前启动：监听解锁通知，一解锁立即重载所有受保护文件并重排提醒
            protectedDataObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.reloadAfterProtectedDataUnlock() }
            }
        }
    }

    /// 首次解锁后重新读取之前被文件保护挡住的本地存档
    private func reloadAfterProtectedDataUnlock() {
        guard !Self.isDemo else { return }
        if Self.activeFolder == nil {
            guard let active = try? Self.restoreStore.current() else { return }
            Self.activeFolder = active
        }
        isRestoringPersistedState = true
        defer { isRestoringPersistedState = false }
        if persistenceBlocked, let data = try? Data(contentsOf: Self.fileURL),
           let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            persistenceBlocked = false
            settings = AppSettings.load(from: state["settings"])
            Keychain.bindLegacyDutyOrigin(settings.sourceURL)
            var restored: [DayKey: String] = [:]
            for (k, v) in state["schedule"] as? [String: String] ?? [:] { if let day = DayKey(string: k) { restored[day] = v } }
            schedule = restored
            if let saved = state["covered"] as? [String] {
                covered = Set(saved.compactMap(DayKey.init(string:)))
            }
            matcher = ShiftMatcher(types: settings.shiftTypes)
            applyCustomHolidays()
        }
        var dummyFailed = false
        if recordsBlocked {
            let loaded = Self.loadSide(RecordsState.self, url: Self.recordsURL, legacySettings: nil,
                                       names: [:], defaults: RecordsState(), migrationFailed: &dummyFailed)
            recordsBlocked = loaded.blocked
            if !loaded.blocked { records = loaded.0 }
        }
        if passPlanHistoryBlocked {
            let loaded = Self.loadSide([PassPlanBatchSnapshot].self, url: Self.passPlanHistoryURL, legacySettings: nil,
                                       names: [:], defaults: [], migrationFailed: &dummyFailed)
            passPlanHistoryBlocked = loaded.blocked
            if !loaded.blocked { passPlanHistory = loaded.0 }
        }
        if passPlanAliasesBlocked {
            let loaded = Self.loadSide(PassPlanAliasDictionary.self, url: Self.passPlanAliasesURL, legacySettings: nil,
                                       names: [:], defaults: PassPlanAliasDictionary(), migrationFailed: &dummyFailed)
            passPlanAliasesBlocked = loaded.blocked
            if !loaded.blocked { passPlanAliases = loaded.0 }
        }
        if rosterBlocked {
            let loaded = Self.loadRoster()
            rosterBlocked = loaded.blocked
            if !loaded.blocked {
                roster = loaded.0
                publishedDays = Self.published(in: roster, matcher: matcher)
            }
        }
        if sourcesBlocked {
            let loaded = Self.loadSources()
            sourcesBlocked = loaded.blocked
            if !loaded.blocked { rosterSources = loaded.0 }
        }
        if logBlocked {
            let loaded = Self.loadLog(matcher: matcher)
            logBlocked = loaded.blocked
            if !loaded.blocked { rosterLog = loaded.0 }
        }
        if !(persistenceBlocked || rosterBlocked || sourcesBlocked || logBlocked || recordsBlocked || passPlanHistoryBlocked || passPlanAliasesBlocked),
           let obs = protectedDataObserver {
            NotificationCenter.default.removeObserver(obs)
            protectedDataObserver = nil
        }
        requestReschedule()
    }

    /// 截图用的演示模式（启动参数 -demo）：全是虚构数据，不读写手机上的文件、不联网
    /// 演示模式：截图用的启动参数 -demo，或者首次打开时点了「先看演示」（给 App 审核员等不能登录值班网站的人看）
    static let launchDemo = ProcessInfo.processInfo.arguments.contains("-demo")
    static var isDemo: Bool { launchDemo || UserDefaults.standard.bool(forKey: demoKey) }
    static let demoKey = "reviewDemo"

    static var builtInSiteURL: String? { DutySite.defaultAddress }

    /// 进入演示：全是虚构数据，不读写手机上的文件、不联网（真实数据原样留着，退出后回来）
    func enterDemo() {
        scheduleReview = nil
        cancelRunningSync()
        desktopFetch?()
        flushSave(wait: true)   // 先把还没写的真实数据存好，进了演示就不再写
        UserDefaults.standard.set(true, forKey: Self.demoKey)
        roleAttempt = UUID()
        #if HOURS_CLOUDBASE_TRIAL
        dutyHoursSession = nil
        #endif
        DutyHoursReminder.clearAfterSignOut()
        dutyAdminLoginID = nil
        role = .admin
        loadDemoData()
    }

    /// 退出演示：从手机上重新读回真实数据
    func exitDemo() {
        roleAttempt = UUID()
        #if HOURS_CLOUDBASE_TRIAL
        dutyHoursSession = nil
        #endif
        DutyHoursReminder.clearAfterSignOut()
        dutyAdminLoginID = nil
        isRestoringPersistedState = true
        defer { isRestoringPersistedState = false }
        // 读回的过程中还算演示（不往手机上写），全部换回真实数据后才关掉，免得把虚构数据存进去
        let state = (try? Data(contentsOf: Self.fileURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        settings = state.map { AppSettings.load(from: $0["settings"]) } ?? AppSettings()
        if settings.sourceURL.isEmpty { settings.sourceURL = DutySite.defaultAddress }
        if !persistenceBlocked { Keychain.bindLegacyDutyOrigin(settings.sourceURL) }
        var restored: [DayKey: String] = [:]
        for (k, v) in state?["schedule"] as? [String: String] ?? [:] { if let day = DayKey(string: k) { restored[day] = v } }
        schedule = restored
        covered = Set((state?["covered"] as? [String] ?? []).compactMap(DayKey.init(string:)))
        var migrationFailed = false
        let loadedRecords = Self.loadSide(RecordsState.self, url: Self.recordsURL, legacySettings: state?["settings"],
                                          names: LegacySettings.records, defaults: RecordsState(), migrationFailed: &migrationFailed)
        recordsBlocked = loadedRecords.blocked
        records = loadedRecords.0
        let loadedPassHistory = Self.loadSide([PassPlanBatchSnapshot].self, url: Self.passPlanHistoryURL, legacySettings: nil,
                                              names: [:], defaults: [], migrationFailed: &migrationFailed)
        passPlanHistoryBlocked = loadedPassHistory.blocked
        passPlanHistory = loadedPassHistory.0
        let loadedPassAliases = Self.loadSide(PassPlanAliasDictionary.self, url: Self.passPlanAliasesURL, legacySettings: nil,
                                              names: [:], defaults: PassPlanAliasDictionary(), migrationFailed: &migrationFailed)
        passPlanAliasesBlocked = loadedPassAliases.blocked
        passPlanAliases = loadedPassAliases.0
        roster = Self.loadRoster().0
        rosterSources = Self.loadSources().0
        rosterLog = Self.loadLog(matcher: matcher).0
        publishedDays = Self.published(in: roster, matcher: matcher)
        role = UserRole(rawValue: UserDefaults.standard.string(forKey: "userRole") ?? "") ?? .user
        applyCustomHolidays()
        UserDefaults.standard.set(false, forKey: Self.demoKey)
        requestReschedule()
    }

    private func loadDemoData() {
        let me = "陈晨"
        let people = [me, "林夏", "周远", "孙悦", "赵一凡", "钱程", "苏桐", "郑宁"]
        let groups = ["组A", "组B", "组C", "组D", "组E"]
        let today = DayKey.today
        var r: Roster = [:]
        for offset in -40...14 {
            let day = today.adding(days: offset)
            let weekday = Calendar.app.component(.weekday, from: day.date(calendar: .app, hour: 12))
            let workday = weekday != 1 && weekday != 7
            let duty = people[((offset % 8) + 8) % 8]
            r[duty, default: [:]][day] = "遥测"
            // 值完遥测的第二天休息
            let resting = people[((offset - 1) % 8 + 8) % 8]
            r[resting, default: [:]][day] = "休息"
            if workday {
                var g = 0
                for (i, p) in people.enumerated() where p != duty && p != resting && g < groups.count {
                    if (i + offset) % 7 == 0 { continue }   // 有人没排岗位：正常上班
                    r[p, default: [:]][day] = groups[(g + offset + 50) % groups.count]
                    g += 1
                }
                r["何安", default: [:]][day] = "调度"
            }
            if offset == 3 { r["钱程", default: [:]][day] = "出差" }
        }
        #if DEBUG
        // Exercise the real handoff and checklist routes on either side of the daily shift change.
        if ProcessInfo.processInfo.arguments.contains("-demoHandoffChecklist") {
            for day in [today.adding(days: -1), today] {
                r[me, default: [:]][day] = "遥测+组A"
            }
        }
        #endif
        var s = AppSettings()
        // 默认演示保留升级前的首页。指定参数可测试新安装推荐布局。
        if !ProcessInfo.processInfo.arguments.contains("-recommendedDutyHome") { s.todayCardOrder = [] }
        // 工作留痕是真实记录（演示时照常能看）：面容 ID 锁照旧，文件也不挪地方
        s.workLogLock = settings.workLogLock
        s.aliases = [me]
        s.favorites = ["林夏", "周远"]
        s.restBalance = ["陈晨": 3, "林夏": 5, "周远": 1, "孙悦": 2, "赵一凡": 4, "钱程": 0, "苏桐": 6, "郑宁": 2]
        s.restHistory = [me: [RestPoint(day: today.adding(days: -30), value: 1), RestPoint(day: today.adding(days: -18), value: 2),
                              RestPoint(day: today.adding(days: -9), value: 4), RestPoint(day: today, value: 3)]]
        s.manualGroupNotes = ["组A": "1、巡检机房；2、填写运行日志；3、16:30 前交接", "组B": "数据处理与归档",
                              "组C": "设备维护", "组D": "值守监控", "组E": "外场保障"]
        records = RecordsState(changeLog: [ChangeLogEntry(date: Date().addingTimeInterval(-3600),
                                                          text: "\(today.adding(days: 2).dateText)：组B → 组D（和周远对换：周远原来是组D，现在是组B）")])
        s.swapRecords = [SwapRecord(day: today.adding(days: -6), person: "林夏", myOld: "遥测", myNew: "休息", effect: -1)]
        s.teamChanges = [TeamChange(day: today.adding(days: 2), post: "组B", from: ["周远"], to: [me])]
        s.lastSync = Date().addingTimeInterval(-600)
        s.lastSyncMessage = "同步成功：30 天，没有变动，这次读到 9 人有排班（全年累计 12 人）"
        records.yearArchives = Self.demoYearArchives(people: people, today: today)
        settings = s
        roster = r
        schedule = r[me] ?? [:]
        covered = Set((-40...14).map { today.adding(days: $0) })
    }

    /// 演示用的往年统计（虚构）：前两年，每人数字有高有低
    private static func demoYearArchives(people: [String], today: DayKey) -> [YearArchive] {
        (1...2).map { back in
            let year = today.year - back
            let days = [DayKey(year: year, month: 1, day: 1), DayKey(year: year, month: 12, day: 31)]
            let workloads = people.enumerated().map { i, name in
                let duty = 38 + (i * 5 + back * 3) % 9
                let regular = 190 + (i * 7 + back * 11) % 25
                return PersonWorkload(name: name, dutyDays: duty, dutyRestDays: 0, regularDays: regular,
                                      offDays: 365 - duty - regular - 12, holidayDays: 9, tripDays: (i + back) % 4,
                                      holidayWorkedDays: 2 + (i + back) % 3, posts: [:])
            }
            var archive = YearArchive(year: year, days: days, people: workloads)
            archive.days = 365
            return archive
        }
    }

    /// 以前读错过表、把同事的名字当成了我的班（「戴明」「韩松」）：清掉这些日子，下次同步当作重新开始（不提醒变动、不重复记），
    /// 因此记下的假变动、换班账一起去掉
    func repairNameShifts() {
        guard !Self.isDemo else { return }
        let colleagues = colleagueNames()
        var s = settings
        // 以前把「值班查看」里一行人名当成了组别说明
        s.autoGroupNotes = s.autoGroupNotes.filter { !GroupNotes.isNameList($0.value, matcher: matcher) }
        let bad = schedule.compactMapValues { colleagueName(in: $0, colleagues: colleagues) }
        if !bad.isEmpty {
            let wrongNames = Set(bad.values)
            var fixed = schedule
            for day in bad.keys { fixed[day] = nil }
            schedule = fixed
            covered.subtract(bad.keys)
            s.nextSyncIsBaseline = true
            // 当时多半是卡在了读错的那个数据接口上：重新认
            s.apiSignature = nil
            // 只删假变动那几行，同一条里真的变动留着
            func isFake(_ line: Substring) -> Bool { wrongNames.contains { line.contains("→ \($0)") || line.contains("\($0) →") } }
            self.records.changeLog = self.records.changeLog.compactMap { e in
                let lines = e.text.split(separator: "\n").filter { !isFake($0) }
                return lines.isEmpty ? nil : ChangeLogEntry(date: e.date, text: lines.joined(separator: "\n"))
            }
            s.swapRecords = s.swapRecords.filter { !wrongNames.contains($0.myOld) && !wrongNames.contains($0.myNew) }
        }
        if s != settings { settings = s }
    }

    /// 同事的名字：网站人员表里的人（没有人员表时用全员排班里排过至少 3 天的人），不算我，也不算像岗位的词
    func colleagueNames(extra: Set<String> = []) -> Set<String> {
        let site = Set(settings.sitePeople.keys).union(extra)
        let known = site.isEmpty ? Set(roster.filter { $0.value.count >= 3 }.keys) : site
        return known.filter { !isMe($0) && !matcher.isStrictMatch($0) && !GroupNotes.isGroup($0) }
    }

    /// 这条「我的班」里出现的同事名字（「戴明」「戴明(5)」「戴明 韩松」都认得出）；没有返回 nil
    func colleagueName(in raw: String, colleagues: Set<String>) -> String? {
        let cleaned = raw.replacingOccurrences(of: #"[（(]\s*-?\d+\s*[)）]"#, with: " ", options: .regularExpression)
        return cleaned.split(whereSeparator: { "+、,，;；/ \t\n".contains($0) }).map(String.init).first(where: colleagues.contains)
    }

    /// 把自己录入的节假日交给统计用的节假日表
    func applyCustomHolidays() {
        AccentTheme.current = settings.accentTheme
        VoiceSound.voiceIdentifier = settings.voiceIdentifier
        VoiceSound.rate = min(max(settings.voiceRate, 0.3), 0.6)
        ChinaHolidays.customOff = Set(settings.customHolidayOff)
        ChinaHolidays.customWork = Set(settings.customHolidayWork)
        ChinaHolidays.saturdayIsWorkday = settings.saturdayIsWorkday
        ChinaHolidays.downloadedOff = Set(settings.downloadedHolidayOff)
        ChinaHolidays.downloadedWork = Set(settings.downloadedHolidayWork)
        WorkloadCounter.rules = settings.workloadRules
        WorkloadCounter.ruleHistory = settings.ruleHistory
        WorkloadCounter.profiles = settings.profiles
        WorkloadCounter.overrides = settings.workloadOverrides.mapValues { days in
            Dictionary(days.compactMap { k, v in DayKey(string: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        }
    }

    /// 工作量手动纠正：value 为 nil 时恢复自动
    func setOverride(_ name: String, _ day: DayKey, _ value: String?) {
        guard canEdit else { ToastCenter.shared.show("只有管理员能修改", style: .error); return }
        var all = settings.workloadOverrides
        var days = all[name] ?? [:]
        days[day.description] = value
        all[name] = days.isEmpty ? nil : days
        settings.workloadOverrides = all
    }

    func override(_ name: String, _ day: DayKey) -> String? { settings.workloadOverrides[name]?[day.description] }

    private static let rosterVersion = 3

    /// 存盘：同一时间连续改好几处（一次同步要改十几处）只写一次，而且在后台线程写，不卡界面
    private var saveTask: Task<Void, Never>?
    /// 启动时存档文件读不出来（受保护）：不存盘，下次正常启动再说
    private(set) var persistenceBlocked = false

    private func save() {
        if Self.isDemo { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.flushSave()
        }
    }

    /// 马上把还没写的存下来（退到后台、后台任务结束时调用，免得被系统结束时丢改动）
    func flushSave(wait: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        if Self.isDemo || persistenceBlocked { return }
        let state = PersistedState(settings: settings,
                                   schedule: Dictionary(uniqueKeysWithValues: schedule.map { ($0.key.description, $0.value) }),
                                   covered: covered.map(\.description).sorted())
        StateWriter.shared.write(state, to: Self.fileURL)
        if wait { StateWriter.shared.waitUntilDone() }
    }

    // MARK: - 排班

    /// 班次识别：只在班次类型变了时重建（以前每次用都重建一个）
    private(set) var matcher = ShiftMatcher(types: ShiftType.defaults)

    var parser: ScheduleParser {
        ScheduleParser(aliases: settings.aliases, reference: .today, timeZone: Calendar.app.timeZone)
    }

    func shift(on day: DayKey) -> String? { mySchedule[day] }

    /// 看的、提醒用的「我的班」：「我的分工」接口里没有休息、值班交接前、调休、请假、出差这些，
    /// 全员排班里我这天有这些就补上（以前日历上这些日子只剩一个点，像是我的信息没了）；
    /// 「我的分工」还没取到的日子（以前的月份），全员排班里我的岗位也补上。比较变动、存档仍然只用 schedule
    var mySchedule: [DayKey: String] {
        guard role != .manager else { return [:] }
        let key = "\(dataRevision)-\(covered.count)-\(role.rawValue)"
        if let cached = myScheduleCache, cached.key == key { return cached.value }
        var s = schedule
        if let me = myRosterName {
            let mine = roster[me] ?? [:]
            for (day, raw) in mine {
                // A published team roster is the current assignment for the
                // selected person. The separately cached "my duty" endpoint can
                // lag after an administrator reassigns a group.
                if publishedDays.contains(day) ||
                    (s[day] == nil && (RosterExtractor.isLeave(raw, matcher: matcher) || !covered.contains(day))) {
                    s[day] = raw
                }
            }
            // If any published post (group, telemetry, dispatch, or composite) is explicitly assigned to someone else
            // while my roster entry for that published day is empty, evict the stale personal schedule entry.
            for (day, raw) in schedule where publishedDays.contains(day) && mine[day] == nil {
                let myPosts = matcher.posts(raw).map(matcher.displayName)
                let reassigned = myPosts.contains { post in
                    guard post.hasPrefix("组") || WorkloadCounter.isDuty(post) || post.contains("调度") else { return false }
                    return roster.contains { name, days in
                        name != me && days[day].map { other in
                            matcher.posts(other).map(matcher.displayName).contains(post)
                        } == true
                    }
                }
                if reassigned {
                    s.removeValue(forKey: day)
                }
            }
        }
        myScheduleCache = (key, s)
        return s
    }

    func setShift(_ value: String?, on day: DayKey) {
        guard canEdit else { ToastCenter.shared.show("只有管理员能修改排班", style: .error); return }
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        schedule[day] = (v?.isEmpty ?? true) ? nil : v
        covered.insert(day)
        scheduleChanged()
    }

    /// 导入/同步：用新数据整体替换它覆盖的那段日期（这段时间里被删掉的班次也会同步删除）。
    @discardableResult
    /// publishedBefore：同步前网站已经排了班的日子。以后的日子在网站正式排班前取到的只是请假、调休，
    /// 网站第一次排出这一周时不算「变动」。
    func apply(_ result: ParseResult, publishedBefore: Set<DayKey>? = nil, rosterDaysBefore: Set<DayKey> = []) -> [ScheduleChange] {
        let old = schedule
        let today = DayKey.today
        // 只有这种情况不算「之前就知道」：以后的某天，全员排班里只有请假、调休这些提前申请的记录，
        // 还没人排组别、遥测（网站还没排到那天）。全员排班里根本没有那天的数据时，照常算变动。
        let knownBefore = covered.filter { day in
            guard let published = publishedBefore, !published.isEmpty else { return true }
            return day <= today || published.contains(day) || !rosterDaysBefore.contains(day)
        }
        var new = schedule
        let replaced = result.replacedDays(calendar: .app)
        if !replaced.isEmpty {
            new = new.filter { !replaced.contains($0.key) }
            covered.formUnion(replaced)
            // 只保留最近一年，文件不会越来越大
            let cutoff = DayKey.today.adding(days: -366)
            covered = covered.filter { $0 >= cutoff }
        }
        new.merge(result.entries) { _, n in n }
        schedule = new
        scheduleChanged()
        // 之前就取到过的日子改了才算变动；新一周第一次取到不算
        // 只是写法不同（「组A、组E」和「组A+组E」、两种休息）不算变动
        return ScheduleDiff.changes(old: old, new: new, from: .today)
            .filter { knownBefore.contains($0.day) || $0.old != nil }
            .filter { !RosterMerger.sameMeaning($0.old, $0.new, matcher: matcher) }
    }

    /// 组别的工作内容（自己填写的优先）。key 如「组D」。
    var groupNotes: [String: String] {
        settings.autoGroupNotes
            .merging(settings.manualGroupNotes.filter { !$0.value.isEmpty }) { _, m in m }
            .merging(settings.desktopGroupNotes.filter { !$0.value.isEmpty }) { _, d in d }
    }

    /// 某天分工对应的工作内容，例如「组A+组E」→ [("组A", "…"), ("组E", "…")]。
    func notes(for raw: String?) -> [(group: String, note: String)] {
        guard let raw else { return [] }
        let notes = groupNotes
        // 只放网站「值班查看」上写的内容（和自己填的）。网站后台组表里的「负责的星」网页上不显示，
        // 以前放在最前面，既和网站对不上，还会被当成清单的一项，所以不再加进来（数据仍照常读取保存）
        return matcher.displayName(raw).split(separator: "+").compactMap { part in
            let key = String(part).filter { !$0.isWhitespace }.uppercased()
            guard let text = notes[key], !text.isEmpty else { return nil }
            return (group: String(part), note: text)
        }
    }

    /// 某一天所有岗位各是谁（来自全员排班），按网页上的习惯排序：遥测、调度、组A–E、其它、休息、调休。
    /// 日历每个格子、今天页都要问「这天谁值什么」：同一份数据只算一次
    private var dayRosterCache: (revision: Int, days: [DayKey: [(post: String, names: [String])]]) = (-1, [:])

    func dayRoster(_ day: DayKey) -> [(post: String, names: [String])] {
        if dayRosterCache.revision != dataRevision { dayRosterCache = (dataRevision, [:]) }
        if let cached = dayRosterCache.days[day] { return cached }
        let value = computeDayRoster(day)
        dayRosterCache.days[day] = value
        return value
    }

    private func computeDayRoster(_ day: DayKey) -> [(post: String, names: [String])] {
        var byPost: [String: [String]] = [:]
        for (name, days) in roster {
            guard let posts = days[day] else { continue }
            for post in posts.split(separator: "+").map(String.init) { byPost[post, default: []].append(name) }
        }
        func rank(_ post: String) -> (Int, String) {
            switch post {
            case "遥测": return (0, post)
            case "调度": return (1, post)
            case _ where post.hasPrefix("组"): return (2, post)
            case _ where post.hasPrefix("值班") || post.contains("交班") || post.contains("交接"): return (3, post)
            case "休息": return (4, post)
            case "调休": return (5, post)
            case "请假": return (6, post)
            case "出差": return (7, post)
            case "加班": return (8, post)
            default: return (9, post)
            }
        }
        let zh = Locale(identifier: "zh_CN")
        return byPost
            .map { (post: $0.key, names: $0.value.sorted { $0.compare($1, locale: zh) == .orderedAscending }) }
            .sorted { rank($0.post) < rank($1.post) }
    }

    /// 是不是我自己（按「我的名字」判断）。管理者自己没有排班，谁都不是「我」。
    func isMe(_ name: String) -> Bool { role != .manager && parser.isMe(name) }

    // MARK: - 身份

    /// 当前身份（存在本机，不随备份走）
    @Published private(set) var role: UserRole = AppStore.isDemo
        ? .admin : (UserRole(rawValue: UserDefaults.standard.string(forKey: "userRole") ?? "") ?? .user)

    /// 只有管理员能改排班数据（手动改班、工作量纠正、规则、节假日、各组内容、班次类型、导入、恢复备份）
    var canEdit: Bool { role == .admin }

    // Restoring the last selected role from preferences must never unlock private workbooks.
    @Published private(set) var dutyAdminLoginID: UUID?
    #if HOURS_CLOUDBASE_TRIAL
    private(set) var dutyHoursSession: DutyHoursPasswordSession?
    func expireHoursLogin(_ id: UUID) {
        guard dutyAdminLoginID == id else { return }
        dutyHoursSession = nil
        DutyHoursReminder.clearAfterSignOut()
        dutyAdminLoginID = nil
    }
    #endif
    private var roleAttempt = UUID()

    /// 以管理者或管理员身份登录；密码不对返回 false
    func login(password: String, as role: UserRole) async -> Bool {
        let attempt = UUID()
        roleAttempt = attempt
        guard let login = await RoleAuth.authenticate(password, as: role), roleAttempt == attempt,
              !Task.isCancelled else { return false }
        setRole(role, login: login)
        return true
    }

    func logout() { setRole(.user) }

    private func setRole(_ r: UserRole, login: RoleAuth.Login? = nil) {
        roleAttempt = UUID()
        #if HOURS_CLOUDBASE_TRIAL
        dutyHoursSession = nil
        if r == .admin, !Self.isDemo, let credential = login?.hoursCredential {
            dutyHoursSession = DutyHoursPasswordSession(credential: credential)
        }
        #endif
        if dutyAdminLoginID != nil && r != .admin { DutyHoursReminder.clearAfterSignOut() }
        dutyAdminLoginID = r == .admin && !Self.isDemo ? UUID() : nil
        let wasManager = role == .manager
        role = r
        UserDefaults.standard.set(r.rawValue, forKey: "userRole")
        myScheduleCache = nil
        myNameCache = nil
        dutyTurnCache = nil
        dataRevision &+= 1
        if r == .manager && !wasManager && settings.calendarSync {
            CalendarSync.removeRecentManagedEvents()
        }
        requestReschedule()
    }

    /// 这一天是否已经取到过排班结果（没排班也算）。
    /// 以后的日子，全员排班里还没人排组别、遥测（网站还没排到那天）时，不算取到了
    func isCovered(_ day: DayKey) -> Bool {
        if mySchedule[day] != nil { return true }
        // 网站已经排了这天（全员排班里有人排了组别、遥测）、全员排班里也有我，却没给我排：就是没排班
        if publishedDays.contains(day), myRosterName != nil { return true }
        guard covered.contains(day) else { return false }
        return day <= .today || roster.isEmpty || publishedDays.contains(day)
    }

    func clearSchedule() {
        guard canEdit else { ToastCenter.shared.show("只有管理员能清空排班", style: .error); return }
        cancelRunningSync()
        scheduleReview = nil
        schedule = [:]
        covered = []
        roster = [:]
        saveRoster()
        resetRosterTracking()
        scheduleChanged()
    }

    /// 全员排班清空后，来源、变动历史、「哪种读取带休息列」也一起清掉，下次读到的当作第一次（不提醒）
    private func resetRosterTracking() {
        rosterSources = [:]
        rosterLog = []
        saveSourcesAndLog()
        settings.leaveSources = []
    }

    private func scheduleChanged() {
        save()
        requestReschedule()
    }

    var rescheduleTask: Task<Void, Never>?
    var debounceTask: Task<Void, Never>?
    var taskDeadlineTask: Task<Void, Never>?
    var taskDeadlineNeedsRerun = false
    var backgroundFlushTask: Task<Void, Never>?

    @Published private(set) var taskDeadlineTodayTriggerDate: Date?
    @Published private(set) var taskDeadlineNextTriggerDate: Date?
    @Published private(set) var taskDeadlineAuthStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var taskDeadlineLastError: String?
    @Published var dutyNotificationIssue: String?

    var isTaskDeadlineNotificationDenied: Bool { taskDeadlineAuthStatus == .denied }

    func reportSnoozeFailure() {
        let message = "延后提醒未登记，请到系统设置检查通知权限并重新设置提醒"
        taskDeadlineLastError = message
        ToastCenter.shared.show(message, style: .error)
    }

    func applyTaskDeadlineStatus(_ result: NotificationService.TaskDeadlineScheduleResult,
                                 preserveExistingErrorWhenEmpty: Bool = false) {
        taskDeadlineTodayTriggerDate = result.todayTriggerDate
        taskDeadlineNextTriggerDate = result.nextTriggerDate
        taskDeadlineAuthStatus = result.authorizationStatus
        if let err = result.lastError {
            taskDeadlineLastError = err
        } else if !preserveExistingErrorWhenEmpty || result.authorizationStatus == .denied {
            taskDeadlineLastError = nil
        }
    }

    /// 设置、排班一次同步会改好几处：等 0.3 秒合并成一次重新登记提醒，后来的取消前面没做完的，
    /// 免得慢的那次（录语音）最后完成、用旧排班覆盖新排班。
    func requestReschedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.rescheduleNotifications()
        }
    }

    /// 马上重新登记（等它做完）。一次接一次排队做，绝不同时进行：
    /// 每次开始时读的都是当时最新的排班，不会有慢的旧任务最后完成、把新提醒盖掉。
    func rescheduleNotifications() async {
        // 演示数据或重启后尚未解锁导致数据受保护时，绝不用空数据覆盖系统已有提醒
        guard !Self.isDemo, !persistenceBlocked else { return }
        // 这一次会读最新的状态，排着的「0.3 秒后再做一次」不需要了（后台时间到了也不会多做一半）
        debounceTask?.cancel()
        debounceTask = nil
        let previous = rescheduleTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.performReschedule()
        }
        rescheduleTask = task
        await task.value
    }

    // MARK: - 同步

    var canSync: Bool { !Self.isDemo && !settings.sourceURL.trimmingCharacters(in: .whitespaces).isEmpty }

    typealias ScheduleReview = PendingScheduleReview
    @Published private var scheduleReview: ScheduleReview?

    var pendingScheduleReview: ScheduleReview? {
        guard canSync, let review = scheduleReview, review.valid(for: syncInputIdentity),
              !AppAccountManager.shared.isExternalRestricted else { return nil }
        return review
    }

    @discardableResult
    func acceptScheduleReview(_ id: UUID) async -> Bool {
        guard let review = pendingScheduleReview, review.id == id, syncTask == nil else {
            settings.lastSyncMessage = "核对内容已过期或正在更新，请在同步后重新核对"
            return false
        }
        return await startSync(full: true, userInitiated: true, source: "核对变更", review: review)
    }

    @discardableResult
    /// full：一页页翻「值班查看」读全员排班（较慢，约半分钟）；后台和快捷指令里不翻页，只用网站接口补取全员排班，避免超过系统给的时间。
    /// userInitiated：用户手动刷新。登录失败过一次后，只有手动刷新才再尝试登录，防止密码错误时反复登录把账号锁住；
    /// 手动刷新只会重新取数，不能代替用户核对变更。
    func sync(full: Bool = true, userInitiated: Bool = false, source: String? = nil) async -> Bool {
        await startSync(full: full, userInitiated: userInitiated, source: source, review: nil)
    }

    private func startSync(full: Bool, userInitiated: Bool, source: String?, review: ScheduleReview?) async -> Bool {
        guard canSync, !Task.isCancelled else { return false }
        let source = source ?? (userInitiated ? "手动刷新" : (full ? "打开 App" : "后台"))
        // 正在同步：等它做完，用它的结果（快捷指令不会因为撞上自动同步而说「没有数据」）
        while let running = syncTask {
            let runningWasUser = syncTaskUserInitiated
            let runningWasFull = syncTaskFull
            let completed = await running.value
            // 调用方已离开或已关掉同步时，不再发起新请求；正在运行的独立任务照常自行收尾。
            guard canSync, !Task.isCancelled else { return false }
            // 换人、改来源、恢复备份、手动下拉，或前台 full=true 撞上后台 full=false：需要按最新条件重跑一次
            let needsFullUpgrade = full && !runningWasFull
            guard needsFullUpgrade || syncInputIdentity.requiresNewRun(after: completed.input, previousCancelled: running.isCancelled,
                                                                       userInitiated: userInitiated, previousUserInitiated: runningWasUser) else { return completed.ok }
        }
        let requested = syncInputIdentity
        // 放在独立的任务里跑：下拉刷新的界面消失、切换页面时 SwiftUI 会取消调用方，
        // 不能让读到一半的全员排班跟着作废（以前会显示「CancellationError」）
        let task = Task { () -> SyncCompletion in
            var input = requested
            // 所有等待者醒来前清掉 handle，取消或输入变化也走同一个清理出口。
            defer {
                self.syncTask = nil
                self.syncTaskFull = false
            }
            let start = Date()
            let ok = await self.performSync(full: full, userInitiated: userInitiated, input: &input, review: review)
            // 被系统中途收回或已换了输入的不记，不把旧任务的消息记到新的账号或恢复的数据里。
            guard self.canContinueSync(input) else { return (false, input) }
            if userInitiated && ok && full && input.syncViaWeb {
                // 手动下拉刷新时顺带快刷一次电脑版当前页的各组工作内容（不翻历史周，约 2–4 秒），让前台卡片立刻同步网站最新改动
                _ = await self.readDesktopNotes(mayLogin: true, weeksBack: 0)
                guard self.canContinueSync(input) else { return (false, input) }
            }
            let entry = SyncLogEntry(date: start, source: source, ok: ok,
                                     message: self.settings.lastSyncMessage ?? "", seconds: Int(Date().timeIntervalSince(start)))
            self.records.syncLog = Array(([entry] + self.records.syncLog).prefix(30))
            return (ok, input)
        }
        syncTask = task
        syncTaskUserInitiated = userInitiated
        syncTaskFull = full
        return await task.value.ok
    }

    /// 网站接口里的人员设置、公告、固定遥测日子：存下来给排班规律用
    /// applyRestBalance = false 时由调用方合并去重后统一调用 updateRestBalance
    @discardableResult
    func applySiteInfo(_ site: SiteAPI.Result, applyRestBalance: Bool = true) -> [String] {
        var s = settings
        if !site.people.isEmpty { s.sitePeople = site.people }
        // 公告变了：记下新出现的几条（第一次读到不算变化）
        var newNotices: [String] = []
        if !site.notices.isEmpty, site.notices != s.siteNotices {
            if !s.siteNotices.isEmpty {
                let old = Set(s.siteNotices.map(Self.noticeKey))
                newNotices = site.notices.filter { !old.contains(Self.noticeKey($0)) }
                if !newNotices.isEmpty {
                    s.siteNoticesChanged = Date()
                    s.siteNoticesNew = newNotices
                }
            }
            s.siteNotices = site.notices
        }
        if !site.groupSatellites.isEmpty { s.groupSatellites = site.groupSatellites }
        // 这次接口里读到的日子：「该休没休」「固定」以网站这次为准（网站取消了的要去掉），别的日子保留以前的
        let freshDays = Set(site.roster.values.flatMap(\.keys)).map(\.description)
        let fresh = Set(freshDays)
        if !site.noRest.isEmpty || !fresh.isEmpty {
            let cutoff = DayKey.today.adding(days: -60).description
            let kept = s.siteNoRestFlags.filter { !fresh.contains(String($0.prefix(10))) }
            let flags = Set(kept + site.noRest.map { "\($0.day)|\($0.name)|\($0.column)" })
            s.siteNoRestFlags = flags.filter { $0 >= cutoff }.sorted()
        }
        if !site.fixedTelemetryDays.isEmpty || !fresh.isEmpty {
            let cutoff = DayKey.today.adding(days: -400)
            let kept = Set(s.fixedTelemetryDays.compactMap(DayKey.init(string:))).filter { !fresh.contains($0.description) }
            let all = kept.union(site.fixedTelemetryDays).filter { $0 >= cutoff }
            s.fixedTelemetryDays = all.sorted().map(\.description)
        }
        if s != settings { settings = s }
        if applyRestBalance {
            // 待休天数：网站人员表里直接有（unrestDays），比从人名后的括号里读更准
            let balances = site.people.compactMapValues(\.unrestDays)
            if !balances.isEmpty { updateRestBalance(balances) }
        }
        return newNotices
    }

    /// 比较公告时不管空白：网站只是换了换行、空格不算新公告
    static func noticeKey(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }

    /// 未读的新增公告条数（用于首页与标签栏提示）
    var unreadNewNotices: [String] {
        guard let changed = settings.siteNoticesChanged,
              Date().timeIntervalSince(changed) < 14 * 86_400 else { return [] }
        let read = Set(settings.readNoticeKeys)
        return settings.siteNoticesNew.filter { !read.contains(Self.noticeKey($0)) }
    }

    /// 将当前全部网站公告标记为已读
    func markNoticesRead() {
        let keys = settings.siteNotices.map(Self.noticeKey) + settings.siteNoticesNew.map(Self.noticeKey)
        guard !keys.isEmpty else { return }
        var s = settings
        s.readNoticeKeys = Array(Set(s.readNoticeKeys + keys).suffix(200))
        if s != settings { settings = s }
    }

    /// 网站公告出现了新内容：通知一次，点开看全部公告
    func notifyNoticeChange(_ fresh: [String]) async {
        guard !Self.isDemo, !fresh.isEmpty else { return }
        let title = "📌 值班网站公告有更新"
        let body = fresh.map { $0.count > 120 ? String($0.prefix(120)) + "…" : $0 }.joined(separator: "\n")
        await NotificationService.notifyNow(id: "site-notice", title: title, body: body, route: "notices")
        if settings.weChatEnabled && settings.weChatTeam { _ = await pushToWeChat(title: title, content: fresh.joined(separator: "\n\n")) }
    }

    /// 网站标了我「该休没休」（今天及以后）：每处提醒一次
    func notifySiteNoRest(_ flags: [SiteAPI.NoRest]) async {
        guard !Self.isDemo, role != .manager else { return }
        let today = DayKey.today
        let mine = flags.filter { $0.day >= today && isMe($0.name) }
            .filter { !settings.noRestNotified.contains("\($0.day)|\($0.column)") }
        guard !mine.isEmpty else { return }
        let sortedMine = mine.sorted { $0.day < $1.day }
        let lines = sortedMine.map { "\($0.day.month)月\($0.day.day)日 本该在「\($0.column)」，网站标了没休" }
        settings.noRestNotified = Array((settings.noRestNotified + sortedMine.map { "\($0.day)|\($0.column)" }).suffix(100))
        let title = "⚠️ 网站标了你该休没休"
        let body = lines.joined(separator: "\n") + "\n记得找时间补休，或者和排班的同事确认。"
        await NotificationService.notifyNow(id: "site-norest-\(UUID().uuidString)", title: title, body: body,
                                            route: "day:\(sortedMine[0].day)")
        if settings.weChatEnabled { _ = await pushToWeChat(title: title, content: body) }
    }

    /// 每周一次：下载今年、明年的法定节假日安排（国家公布后自动有，不用手动录入）
    func refreshHolidaysIfNeeded() async {
        guard !Self.isDemo, Date().timeIntervalSince(settings.lastHolidayFetch ?? .distantPast) > 7 * 86400 else { return }
        let year = DayKey.today.year
        var off = Set(settings.downloadedHolidayOff), work = Set(settings.downloadedHolidayWork)
        var gotAny = false
        for y in [year, year + 1] {
            var request = URLRequest(url: HolidayFeed.url(year: y), timeoutInterval: 20)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, let parsed = HolidayFeed.parse(data) else { continue }
            // 这一年的整套替换（国家调整过安排时跟着变）；只取目标年份内的日期，防止跨年元旦溢出覆盖邻年内置表
            let yearPrefix = "\(y)-"
            off = off.filter { !$0.hasPrefix(yearPrefix) }.union(parsed.off.filter { $0.hasPrefix(yearPrefix) })
            work = work.filter { !$0.hasPrefix(yearPrefix) }.union(parsed.work.filter { $0.hasPrefix(yearPrefix) })
            gotAny = true
        }
        guard gotAny else { return }
        var s = settings
        s.downloadedHolidayOff = off.sorted()
        s.downloadedHolidayWork = work.sorted()
        s.lastHolidayFetch = Date()
        if s != settings { settings = s }
    }

    /// 原班表已属于本人。自动绑定只补身份，保留个人分工与覆盖日期；
    /// mySchedule 会将新识别成员的已发布全员岗位合并到个人视图。
    private func identifyMeIfNeeded(input: inout SyncInputIdentity, mine: [DayKey: String]) {
        guard !Self.isDemo, role != .manager, canContinueSync(input),
              let bound = input.identifyingFirstUser(mine: mine, roster: roster, matcher: matcher),
              let name = bound.aliases.first else { return }
        var updated = settings
        updated.aliases = bound.aliases
        updated.warnedRestKeys = []
        updated.restAlertNotified = nil
        settings = updated
        // The sync that just succeeded provides the baseline. Unlike an
        // explicit setMe, this does not change the person whose data we read.
        settings.nextSyncIsBaseline = false
        dutyTurnCache = nil
        scheduleChanged()
        input = bound
        ToastCenter.shared.show("认出你是「\(name)」，已设为使用者", style: .success)
    }

    /// 上次同步看到的网站数据接口字段（只在内存里，「设置 › 接口字段查看」用）
    @Published private(set) var apiFields: [APIFieldTable] = []
    @Published private(set) var apiFieldsDate: Date?

    // Return the identity actually committed, including any first-time binding,
    // so other callers waiting for this same sync can reuse its result.
    private typealias SyncCompletion = (ok: Bool, input: SyncInputIdentity)
    private var syncTask: Task<SyncCompletion, Never>?
    private var syncTaskUserInitiated = false
    private var syncTaskFull = false

    private var syncInputIdentity: SyncInputIdentity {
        SyncInputIdentity(aliases: settings.aliases, sourceURL: settings.sourceURL,
                          sourceUsername: settings.sourceUsername, syncViaWeb: settings.syncViaWeb)
    }

    private func canContinueSync(_ input: SyncInputIdentity) -> Bool {
        canSync && !AppAccountManager.shared.isExternalRestricted &&
        input.canCommit(current: syncInputIdentity, isCancelled: Task.isCancelled)
    }

    private func performSync(full: Bool, userInitiated: Bool, input: inout SyncInputIdentity, review: ScheduleReview?) async -> Bool {
        guard canContinueSync(input), !isSyncing else { return false }
        isSyncing = true
        defer { isSyncing = false }
        settings.lastSyncAttempt = Date()
        // 正在读电脑版页面：让它停下，等它的浏览器关掉再开始（最多等 15 秒）
        if let cancel = desktopFetch {
            cancel()
            for _ in 0..<50 where desktopFetch != nil {
                do { try await Task.sleep(nanoseconds: 300_000_000) }
                catch { return false }
                guard canContinueSync(input) else { return false }
            }
        }
        guard canContinueSync(input) else { return false }
        do {
            let mayLogin = userInitiated || !settings.loginExpiredNotified
            let outcome = try await SyncService.fetchSchedule(urlString: input.sourceURL,
                                                              username: input.sourceUsername,
                                                              password: mayLogin ? (Keychain.dutyPassword(for: input.sourceURL) ?? "") : "",
                                                              viaWeb: input.syncViaWeb,
                                                              // 后台和快捷指令也读全员排班，只是不一页页翻（时间有限）
                                                              includeRoster: true,
                                                              pageThroughRoster: full,
                                                              parser: parser,
                                                              aliases: input.aliases,
                                                              matcher: matcher,
                                                              preferredAPI: settings.apiSignature)
            // 同步途中换人、改来源或取消了任务：旧结果不能写回当前数据。
            guard canContinueSync(input) else { return false }
            let result = outcome.result
            // 读到的「我的班」里一半以上是同事的名字（读错了网页上的表，比如全员排班表）：这次不改我的班、不提醒变动，
            // 全员排班、公告这些照常更新
            let colleagues = colleagueNames(extra: Set(outcome.site.people.keys))
            let named = result.entries.values.compactMap { colleagueName(in: $0, colleagues: colleagues) }
            let wrongName = !named.isEmpty && named.count * 2 >= result.entries.count ? named.first : nil
            if wrongName == nil, !settings.nextSyncIsBaseline, result.range != nil {
                let replaced = result.replacedDays(calendar: .app)
                let known = SyncPolicy.knownDays(covered: covered, replaced: replaced, today: .today,
                                                 published: publishedDays, rosterDays: Set(roster.values.flatMap(\.keys)))
                let changes = replaced.sorted().compactMap { day -> ScheduleChange? in
                    guard !RosterMerger.sameMeaning(schedule[day], result.entries[day], matcher: matcher) else { return nil }
                    return ScheduleChange(day: day, old: schedule[day], new: result.entries[day])
                }
                let changed = changes.filter { known.contains($0.day) }.count
                let needsReview = SyncPolicy.looksBroken(known: known.count, changed: changed)
                    || DutyShiftContinuity.needsDeletionReview(changes, calendar: .app)
                let accepted = review?.id == pendingScheduleReview?.id && review?.approves(changes, input: input) == true
                if (needsReview || review != nil && !changes.isEmpty) && !accepted {
                    let alreadyTold = settings.syncState == .anomaly
                    scheduleReview = ScheduleReview(input: input, changes: changes)
                    settings.syncState = .anomaly
                    settings.lastSyncMessage = "检测到 \(changes.count) 处排班变化，已保留原班表。请到「今天」核对变更。"
                    if !alreadyTold {
                        await NotificationService.notifyNow(id: "sync-anomaly",
                                                            title: "排班变化较大，已保留原班表",
                                                            body: "请在「今天」核对变更后再采用。",
                                                            route: "today")
                    }
                    return false
                }
            }
            if scheduleReview != nil { scheduleReview = nil }
            if let signature = outcome.apiSignature { settings.apiSignature = signature }
            if !outcome.apiFields.isEmpty { apiFields = outcome.apiFields; apiFieldsDate = Date() }
            let rosterBefore = roster
            let publishedBefore = publishedDays
            let rawFreshDays = Set(outcome.roster.values.flatMap(\.keys))
            let baselineRun = settings.nextSyncIsBaseline || rosterBefore.isEmpty
            // 全员排班异常时保留旧数据。确认个人排班不会绕过全员排班自检。
            let healthy = outcome.roster.isEmpty ? false
                : await checkSyncHealth(outcome.roster, source: full ? "sync-full" : "sync-quick", title: "同步",
                                        quiet: !full && !userInitiated)
            guard canContinueSync(input) else { return false }
            let mergedFreshDays: Set<DayKey>
            if healthy {
                mergedFreshDays = rawFreshDays
                let edits = mergeRoster(outcome.roster, source: "sync", authoritativeLeave: true)
                if !baselineRun {
                    await notifyRosterEdits(edits, published: publishedBefore)
                    guard canContinueSync(input) else { return false }
                    await recordTeamChanges(before: rosterBefore, days: mergedFreshDays.intersection(publishedBefore))
                    guard canContinueSync(input) else { return false }
                }
            } else {
                mergedFreshDays = []
            }
            // 先更新网站人员表、公告与固定遥测，再合并去重后的待休余额（人员表 unrestDays 优先于网页括号数字）
            let freshNotices = applySiteInfo(outcome.site, applyRestBalance: false)
            var mergedRest = outcome.restBalance
            for (name, val) in outcome.site.people.compactMapValues(\.unrestDays) { mergedRest[name] = val }
            if !mergedRest.isEmpty { updateRestBalance(mergedRest, live: true) }
            await notifyNoticeChange(freshNotices)
            guard canContinueSync(input) else { return false }
            await notifySiteNoRest(outcome.site.noRest)
            guard canContinueSync(input) else { return false }
            if !outcome.groupNotes.isEmpty { settings.autoGroupNotes.merge(outcome.groupNotes) { _, n in n } }

            if let wrongName {
                var failed = settings
                failed.syncState = .anomaly
                failed.lastSyncMessage = "同步结果异常：读到的「我的班」里是同事的名字（\(wrongName)），可能读错了网页上的表，这次没有改你的班"
                failed.syncFailureCount += 1
                // 下次重新找「我的班」的数据接口
                failed.apiSignature = nil
                settings = failed
                await notifyIfSyncStale()
                guard canContinueSync(input) else { return false }
                return false
            }
            guard canContinueSync(input) else { return false }
            let hadData = !schedule.isEmpty && !settings.nextSyncIsBaseline
            settings.nextSyncIsBaseline = false
            let parsedChanges = apply(result, publishedBefore: publishedBefore,
                                      rosterDaysBefore: Set(rosterBefore.values.flatMap(\.keys)))
            // Do not announce a personal group change that contradicts the
            // newly merged, published team roster. This is the same source of
            // truth used by the corrected Today card.
            let changes = parsedChanges.filter { change in
                guard publishedDays.contains(change.day), let me = myRosterName else { return true }
                let current = roster[me]?[change.day]
                guard current != nil || roster.values.contains(where: { $0[change.day] != nil }) else { return true }
                return RosterMerger.sameMeaning(change.new, current, matcher: matcher)
            }
            // 预演打分、休息预警、「快轮到你」统一使用本次合并并预热后的最新遥测推算
            await warmRotation()
            guard canContinueSync(input) else { return false }
            scorePreview()
            await notifyRestWarnings()
            guard canContinueSync(input) else { return false }
            await notifyDutyHeadsUp()
            guard canContinueSync(input) else { return false }
            // 同步状态一次改完：只触发一次比较、存盘和界面刷新
            var status = settings
            status.lastSync = Date()
            status.loginExpiredNotified = false
            status.syncStaleNotified = false
            // 给人看的不提读取方式（「数据接口」「JSON」这些）；诊断页的「上次成功结果」带上
            status.lastSyncMessage = "同步成功：\(result.entries.count) 天"
                + (changes.isEmpty ? "，没有变动" : "，\(changes.count) 处变动")
                + (outcome.skippedWeeks == 0 ? "" : "，另有 \(outcome.skippedWeeks) 段数据无效，已保留原班表")
                + (outcome.roster.isEmpty ? "" : (healthy ? "，全组 \(outcome.roster.count) 人" : "，全员排班异常，保留原数据"))
            status.lastSuccessMessage = (status.lastSyncMessage ?? "") + "（读取方式：\(result.format.rawValue)）"
            status.syncState = .ok
            status.syncFailureCount = 0
            settings = status
            // 第一次导入不算“变动”，之后每次同步发现不同就提醒
            if hadData && !changes.isEmpty {
                let title = "📢 排班有更新（\(changes.count) 处）"
                let body = ScheduleDiff.summary(changes, matcher: matcher, calendar: .app) {
                    self.swapDetail($0, before: rosterBefore, fresh: mergedFreshDays)
                }
                // 换班账本：谁替我上了、我替谁上了
                var records = settings.swapRecords
                for change in changes {
                    SwapLedger.merge(SwapLedger.detect(change, before: rosterBefore, after: roster,
                                                       fresh: mergedFreshDays.contains(change.day), matcher: matcher, isMe: isMe),
                                     into: &records)
                }
                if records != settings.swapRecords { settings.swapRecords = records }
                // 首页「最近排班变动」总是记下；通知、微信看开关
                self.records.changeLog = Array(([ChangeLogEntry(date: Date(), text: body)] + self.records.changeLog).prefix(20))
                if settings.notifyChanges {
                    let firstChangedDay = changes.map(\.day).min()
                    let changesIncludeDuty = changes.contains { ch in
                        let oldDuty = ch.old.map { DayRules.parts($0, matcher: matcher).contains(.duty) } ?? false
                        let newDuty = ch.new.map { DayRules.parts($0, matcher: matcher).contains(.duty) } ?? false
                        return oldDuty != newDuty
                    }
                    // 每次变动一条，后一次不会把前一次顶掉；点击直达首个变动日期
                    await NotificationService.notifyNow(
                        id: "schedule-changed-\(UUID().uuidString)",
                        title: title,
                        body: body,
                        route: firstChangedDay.map { "day:\($0)" },
                        timeSensitive: changesIncludeDuty && settings.dutyTimeSensitive
                    )
                    guard canContinueSync(input) else { return false }
                }
                do {
                    // 微信有自己的开关，和 iPhone 通知分开；同样的变动不重复发；没发出去的留着下次补发
                    if settings.weChatEnabled && settings.weChatChanges && settings.lastWeChatChangeDigest != body {
                        settings.lastWeChatChangeDigest = body
                        // 上次没发出去的先补发；还是发不出去就合在一起，不丢掉前一次的变动
                        await sendPendingWeChatChange()
                        guard canContinueSync(input) else { return false }
                        if let older = settings.pendingWeChatChange {
                            let olderBody = older.text.split(separator: "\n", maxSplits: 1).dropFirst().joined()
                            settings.pendingWeChatChange = ChangeLogEntry(date: Date(), text: title + "\n" + body + "\n" + olderBody)
                        } else {
                            settings.pendingWeChatChange = ChangeLogEntry(date: Date(), text: title + "\n" + body)
                        }
                        await sendPendingWeChatChange()
                        guard canContinueSync(input) else { return false }
                    }
                }
            }
            // 状态已全部提交后再自动识别身份，避免改写 aliases 触发 canContinueSync == false 误报同步失败
            if healthy { identifyMeIfNeeded(input: &input, mine: result.entries) }
            // 手机版没有各组工作内容：
            // 1) 手动下拉刷新时由 sync() 紧接着快刷一次当前页（weeksBack: 0，约 2–4 秒）；
            // 2) 自动打开 App 同步时：每 20 小时翻一次 9 周历史排班 + 各组工作内容，其余时间超过 15 分钟自动快刷各组工作内容。
            let now = Date()
            if !userInitiated, full, settings.syncViaWeb {
                let lastHistory = settings.lastDesktopHistoryFetch ?? settings.lastDesktopNotesFetch ?? .distantPast
                let lastAttempt = settings.lastDesktopNotesAttempt ?? .distantPast
                if now.timeIntervalSince(lastHistory) > 20 * 3600,
                   now.timeIntervalSince(lastAttempt) > 3600 {
                    // 同步结束后再单独读（约半分钟），不拖慢同步、不让快捷指令等它
                    settings.lastDesktopNotesAttempt = now
                    Task { [weak self] in await self?.readDesktopNotes(mayLogin: mayLogin, weeksBack: 9) }
                } else if now.timeIntervalSince(settings.lastDesktopNotesFetch ?? .distantPast) > 15 * 60,
                          now.timeIntervalSince(lastAttempt) > 180 {
                    settings.lastDesktopNotesAttempt = now
                    Task { [weak self] in await self?.readDesktopNotes(mayLogin: mayLogin, weeksBack: 0) }
                }
            }
            return true
        } catch {
            // 旧来源的失败、已取消的任务不能改当前账号的状态或发登录过期通知。
            guard canContinueSync(input) else { return false }
            // 系统收回后台时间、用户离开页面：不是同步失败，不改状态、不报警
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { return false }
            var failed = settings
            failed.lastSyncMessage = "同步失败：\(error.localizedDescription)"
            if case SyncError.needsLogin = error { failed.syncState = .needsLogin } else { failed.syncState = .failed }
            failed.syncFailureCount += 1
            settings = failed
            // 登录过期只提醒一次，重新登录同步成功后恢复
            if case SyncError.needsLogin = error, !settings.loginExpiredNotified {
                settings.loginExpiredNotified = true
                let title = "⚠️ 值班网站登录已过期"
                let body = "打开「值班提醒 › 设置 › 账号与同步 › 在值班网站登录」重新登录一次，之后会继续自动更新。"
                await NotificationService.notifyNow(id: "login-expired", title: title, body: body, route: "diagnostics")
                guard canContinueSync(input) else { return false }
                await pushToWeChat(title: title, content: body)
                guard canContinueSync(input) else { return false }
            }
            await notifyIfSyncStale()
            guard canContinueSync(input) else { return false }
            return false
        }
    }

    /// 用电脑版打开「值班查看」读各组工作内容。读到就整体替换（网页上删掉的组也跟着删）。
    /// 设置、工作量页上的按钮：和同步共用一个「正在进行」标记，两个隐藏浏览器不会同时登录
    @discardableResult
    /// 读电脑版页面要半分钟左右：不占用「正在同步」，快捷指令、后台同步不用等它；
    /// 但等正在进行的同步结束后再开始，两个隐藏浏览器不会同时登录。
    /// weeksBack：电脑版页面往前翻几周（默认 9 周，约两个月）
    func readDesktopNotes(mayLogin: Bool = true, weeksBack: Int = 9) async -> Bool {
        let input = syncInputIdentity, desktop = settings.desktopNotesURL
        guard canContinueSync(input), !isReadingDesktop else { return false }
        isReadingDesktop = true
        defer { isReadingDesktop = false }
        while isSyncing && !Task.isCancelled && canSync {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard canContinueSync(input), desktop == settings.desktopNotesURL else { return false }
        return await performDesktopNotesFetch(mayLogin: mayLogin, weeksBack: weeksBack, input: input, desktop: desktop)
    }

    /// 快捷刷新最新电脑版「各组工作内容」（仅扫当前页，2–4 秒完成；受 isReadingDesktop/isSyncing 互斥保护）
    @discardableResult
    func readDesktopNotesNow(mayLogin: Bool = true) async -> Bool {
        await readDesktopNotes(mayLogin: mayLogin, weeksBack: 0)
    }

    /// 「读取以前的全员排班」最早能读到哪天：最多往前 60 周，全员排班也只留 400 天
    func historyLabel(since year: Int) -> String {
        let jan1 = DayKey(year: year, month: 1, day: 1)
        let earliest = DayKey.today.adding(days: -399)
        guard earliest > jan1 else { return "\(String(year)) 年 1 月以来全部" }
        return "\(String(earliest.year)) 年 \(earliest.month) 月 \(earliest.day) 日以来（最多一年多）"
    }

    /// 从电脑版页面一周周往前翻，读到某年 1 月 1 日为止（App 只留一年多的全员排班）
    @discardableResult
    func readHistory(since year: Int) async -> Bool {
        let start = DayKey(year: year, month: 1, day: 1).date(calendar: .app, hour: 12)
        let days = Calendar.app.dateComponents([.day], from: start, to: Date()).day ?? 0
        return await readDesktopNotes(weeksBack: min(60, max(1, days / 7 + 1)))
    }

    @Published private(set) var isReadingDesktop = false
    /// 正在读电脑版页面时，取消它（同步优先：两个隐藏浏览器同时登录网站会互相挤下线）
    private var desktopFetch: (() -> Void)?

    @discardableResult
    private func performDesktopNotesFetch(mayLogin: Bool, weeksBack: Int, input: SyncInputIdentity,
                                          desktop: String) async -> Bool {
        let readStarted = Date()
        settings.lastDesktopNotesAttempt = readStarted
        func current() -> Bool {
            canSync && settings.lastDesktopNotesAttempt == readStarted &&
            input.canCommitDesktop(current: syncInputIdentity, requestedPage: desktop, currentPage: settings.desktopNotesURL,
                                   isCancelled: Task.isCancelled, restricted: AppAccountManager.shared.isExternalRestricted)
        }
        let fetch = Task { () -> SyncService.DesktopNotes? in
            guard current() else { return nil }
            return await SyncService.fetchDesktopGroupNotes(urlString: input.sourceURL,
                                                     overrideURL: desktop,
                                                     username: input.sourceUsername,
                                                     password: mayLogin ? (Keychain.dutyPassword(for: input.sourceURL) ?? "") : "",
                                                     reference: .today,
                                                     matcher: matcher, weeksBack: weeksBack,
                                                     timeBudget: weeksBack == 0 ? 15 : nil)
        }
        desktopFetch = { fetch.cancel() }
        let result = await fetch.value
        desktopFetch = nil
        // 同步要用网站，把这次读取让掉了：不合并读了一半的数据，过一会儿再读
        guard let result, !fetch.isCancelled, current() else {
            if settings.lastDesktopNotesAttempt == readStarted { settings.lastDesktopNotesAttempt = nil }
            return false
        }
        desktopPageText = "网址：\(result.url)\n\n" + (result.pageText.isEmpty ? "（没有内容）" : result.pageText)
        // 读的这半分钟里如果开始了同步，等它做完再合并
        while isSyncing && !Task.isCancelled && canSync {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard current() else { return false }
        if !result.site.isEmpty {
            let freshNotices = applySiteInfo(result.site, applyRestBalance: false)
            await notifyNoticeChange(freshNotices)
            guard current() else { return false }
        }
        if weeksBack > 0 {
            var healthy = false
            // 历史周数分桶归类（desktop-history / desktop-deep），避免不同 weeksBack 各自建桶导致误报
            let healthBucket = weeksBack <= 12 ? "desktop-history" : "desktop-deep"
            if !(result.roster.isEmpty && result.reason != nil) {
                healthy = await checkSyncHealth(result.roster, source: healthBucket, title: "电脑版页面")
            }
            guard current() else { return false }
            if healthy {
                let rosterBefore = roster
                let publishedBefore = publishedDays
                // 之前还没有哪种读取带过休息列（刚装、刚重置、刚恢复后第一次读电脑版）：读到的请假、休息都会像「新变动」，不提醒
                let baseline = settings.nextSyncIsBaseline || rosterBefore.isEmpty || settings.leaveSources.isEmpty
                // 读的途中同步过：电脑版数据比同步的旧，只合并不提醒（变动由同步提醒过了）
                let stale = (settings.lastSync ?? .distantPast) > readStarted
                // 电脑版页面不一定包含出差列，authoritativeLeave: false 保护复合「组A+出差」不被冲掉
                let edits = mergeRoster(result.roster, source: "desktop", authoritativeLeave: false)
                if !baseline && !stale {
                    await notifyRosterEdits(edits, published: publishedBefore)
                    guard current() else { return false }
                    let days = Set(result.roster.values.flatMap(\.keys))
                    await recordTeamChanges(before: rosterBefore, days: days.intersection(publishedBefore))
                    guard current() else { return false }
                }
            }
            mergeRestHistory(result.restByDay)
            await notifyRestWarnings()
            guard current() else { return false }
            await notifyDutyHeadsUp()
            guard current() else { return false }
            // 电脑版抓到的历史待休余额不标为 live: true，防止污染待休对账基线
            if !result.restBalance.isEmpty {
                updateRestBalance(result.restBalance, live: false)
            }
            let days = Set(result.roster.values.flatMap(\.keys))
            if !healthy && !days.isEmpty {
                settings.desktopRosterMessage = "历史班表未通过完整性检查，已保留原班表"
            } else if let lo = days.min(), let hi = days.max() {
                settings.desktopRosterMessage = "读到 \(result.roster.count) 人、\(days.count) 天（\(lo.dateText) – \(hi.dateText)）"
                settings.lastDesktopHistoryFetch = Date()
            } else {
                settings.desktopRosterMessage = "没读到全员排班（\(Date().formatted(date: .omitted, time: .shortened))）"
            }
        }
        if result.notes.isEmpty {
            settings.desktopNotesMessage = "没读到（\(Date().formatted(date: .omitted, time: .shortened))）：\(result.reason ?? "没找到说明")"
            return false
        }
        await applyDesktopNotes(result.notes)
        return current()
    }

    /// 把这个 App 设成某个人用：名字换成他，清掉和上一个人有关的提醒记录，马上按新名字同步
    func setMe(_ name: String) {
        var s = settings
        s.aliases = [name]
        s.warnedRestKeys = []
        s.restAlertNotified = nil
        settings = s
        // 换人：先用全员排班里这个人的班顶上，不留上一个人的；同步后再用网站上「我的分工」更新
        schedule = roster[name] ?? [:]
        covered = publishedDays.union(schedule.keys)
        dutyTurnCache = nil
        scheduleChanged()
        guard canSync else { return }
        Task { await sync(userInitiated: true, source: "换了使用者") }
    }

    // MARK: 网站改版自检

    /// 这次读到的全员排班和平时比：人数、天数、休息条数、组别条数突然少很多就提醒（一天最多推送一次）。
    /// 不正常的结果不记进「平时」，免得把错的当成正常。
    /// 返回读到的是否正常。accept：用户手动确认采用的，这次也记进「平时」，网站真改版了以后就不再一直报
    @discardableResult
    func checkSyncHealth(_ roster: Roster, source: String, title: String, accept: Bool = false, quiet: Bool = false) async -> Bool {
        guard !Self.isDemo else { return true }
        let metrics = SyncHealth.metrics(roster, matcher: matcher)
        var all = settings.syncHealth
        let history = all[source] ?? []
        let problems = SyncHealth.problems(metrics, history: history)
        if problems.isEmpty || accept {
            all[source] = Array((history + [metrics]).suffix(10))
            var s = settings
            s.syncHealth = all
            s.syncHealthWarning = nil
            settings = s
            return true
        }
        if quiet { return false }
        let text = "\(title)读到的全员排班和平时不一样：" + problems.joined(separator: "；")
            + "。可能是网站改版了，工作量统计、休息核对可能不准。"
        settings.syncHealthWarning = text
        guard settings.syncHealthWarnedDay != .today else { return false }
        settings.syncHealthWarnedDay = .today
        await NotificationService.notifyNow(id: "sync-health", title: "⚠️ 值班网站可能改版了", body: text, route: "diagnostics")
        return false
    }

    /// 语音转文字的常用词：同事名字、岗位、组别、各组工作内容里的星名和编号、值班常用词
    var speechVocabulary: [String] {
        var words: [String] = ["遥测", "调度", "值班", "交接班", "交班", "接班", "值班长", "组A", "组B", "组C", "组D", "组E",
                               "数传", "过境", "测控", "上行", "下行", "遥控", "轨道", "卫星", "故障", "应急", "备份", "休息", "调休", "请假", "出差"]
        words += settings.shiftTypes.map(\.name)
        words += roster.keys.sorted()
        // 各组工作内容里的编号（JXGF07A02）、「一号星」这类词
        let notes = groupNotes.values.joined(separator: " ")
        let patterns = [#"[A-Za-z]{2,}[A-Za-z0-9/]*\d[A-Za-z0-9/]*"#, #"[\x{4e00}-\x{9fa5}]{1,4}号星"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = notes as NSString
            words += re.matches(in: notes, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        }
        var seen = Set<String>()
        return words.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 没建档案时自动判断的角色
    func suggestedRole(_ name: String) -> PersonRole {
        PersonDirectory.suggest(name: name, history: roster[name] ?? [:], matcher: matcher)
    }

    /// 某人某天这条排班的来源
    func provenance(_ name: String, _ day: DayKey) -> Provenance? { rosterSources[name]?[day] }

    /// 下次后台同步最早什么时候：微信提醒前、网站常排班的时段前（取较早的）
    var nextBackgroundSync: Date? {
        let hot = PublishPattern.nextHot(after: Date(), times: settings.publishTimes, calendar: .app)
        return [nextWeChatReminder, hot].compactMap { $0 }.min()
    }

    /// 昨天值了遥测、现在是今天接班时间（默认 8:30）到设定的补觉结束时间之间
    func isRestingAfterDuty(now: Date = Date()) -> Bool {
        guard role != .manager else { return false }
        let today = DayKey(date: now, calendar: .app)
        guard let raw = mySchedule[today.adding(days: -1)], DayRules.parts(raw, matcher: matcher).contains(.duty) else { return false }
        let start = today.date(calendar: .app, hour: settings.dutyStart.hour, minute: settings.dutyStart.minute)
        let end = today.date(calendar: .app, hour: settings.restFocusUntil.hour, minute: settings.restFocusUntil.minute)
        return now >= start && now < end
    }

    // MARK: - 自动备份

    /// 在「文件」App 里选一个文件夹（建议 iCloud 云盘），以后每天自动存一份备份；删掉 App 也还在。
    func setBackupFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            settings.backupFolderBookmark = try url.bookmarkData()
            settings.backupFolderName = url.lastPathComponent
            settings.lastAutoBackup = nil
            autoBackupIfNeeded(force: true)
        } catch {
            settings.autoBackupMessage = "没法记住这个文件夹：\(error.localizedDescription)"
        }
    }

    /// 每天最多一次，存「值班提醒备份-日期.json」，只留最近 8 份（非阻塞触发封装）
    func autoBackupIfNeeded(force: Bool = false) {
        Task { @MainActor [weak self] in
            await self?.performAutoBackupIfNeeded(force: force)
        }
    }

    /// 可等待版本的自动备份（编码与 iCloud 写盘在后台线程执行；供后台刷新与快捷指令 await 完成后再交还控制权）
    func performAutoBackupIfNeeded(force: Bool = false) async {
        guard !Self.isDemo, !persistenceBlocked, let bookmark = settings.backupFolderBookmark else { return }
        if !force, let last = settings.lastAutoBackup, Date().timeIntervalSince(last) < 20 * 3600 { return }
        // 主线程仅快照值类型，把 JSON 编码与 iCloud 文件 I/O 移至后台线程
        let payload = BackupFile(
            settings: settings,
            schedule: Dictionary(uniqueKeysWithValues: schedule.map { ($0.key.description, $0.value) }),
            covered: covered.map(\.description).sorted(),
            roster: roster.mapValues { days in Dictionary(uniqueKeysWithValues: days.map { ($0.key.description, $0.value) }) },
            records: records
        )
        let folderName = settings.backupFolderName
        let todayStamp = DayKey.today.description
        let outcome: (message: String, succeeded: Bool, refreshedBookmark: Data?) = await Task.detached(priority: .utility) {
            var stale = false
            guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
                return ("找不到备份文件夹了，请重新选一次", false, nil)
            }
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(payload)
                let file = folder.appendingPathComponent("值班提醒备份-\(todayStamp).json")
                try data.write(to: file, options: .atomic)
                let fm = FileManager.default
                let old = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                for url in old.filter({ $0.lastPathComponent.hasPrefix("值班提醒备份-") && $0.pathExtension == "json" })
                    .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(8) {
                    try? fm.removeItem(at: url)
                }
                let refreshedBookmark = stale ? (try? folder.bookmarkData()) : nil
                let displayName = folderName ?? folder.lastPathComponent
                return ("已备份到「\(displayName)」", true, refreshedBookmark)
            } catch {
                return ("自动备份失败：\(error.localizedDescription)", false, nil)
            }
        }.value
        if let refreshed = outcome.refreshedBookmark { settings.backupFolderBookmark = refreshed }
        if outcome.succeeded { settings.lastAutoBackup = Date() }
        settings.autoBackupMessage = outcome.message
    }

    /// 两天里没有一次快捷指令同步：多半还没设自动化
    var automationLooksMissing: Bool {
        guard canSync else { return false }
        let since = Date().addingTimeInterval(-2 * 86_400)
        return !self.records.syncLog.contains { $0.date > since && $0.source.hasPrefix("快捷指令") }
    }

    /// 我在网站上的名字（全员排班里认出是我的那个）
    /// 全员排班里哪个名字是我（很多页面每行都要问，按数据版本缓存）
    var myRosterName: String? {
        let key = "\(dataRevision)-\(role.rawValue)"
        if let cached = myNameCache, cached.key == key { return cached.value }
        let value = roster.keys.first(where: isMe) ?? settings.restBalance.keys.first(where: isMe)
        myNameCache = (key, value)
        return value
    }
    private var myNameCache: (key: String, value: String?)?
    private var myScheduleCache: (key: String, value: [DayKey: String])?

    /// 我的待休攒到设定的天数时提醒一次，之后再涨才再提醒；休掉了就重新计
    func notifyRestIfNeeded() async {
        guard !Self.isDemo, role != .manager, settings.restAlertThreshold > 0,
              let me = myRosterName, let rest = settings.restBalance[me] else { return }
        if rest < settings.restAlertThreshold {
            if settings.restAlertNotified != nil { settings.restAlertNotified = nil }
            return
        }
        guard rest > (settings.restAlertNotified ?? 0) else { return }
        settings.restAlertNotified = rest
        await NotificationService.notifyNow(id: "rest-balance", title: "🛌 你已经攒了 \(rest) 天待休",
                                            body: "网站上你名字后面的待休是 \(rest) 天，找个时间安排休息吧。",
                                            route: "restTrend")
    }

    /// 合并全员排班：这次读到的日子整天替换（换人、取消的都以新数据为准），
    /// 但不带休息列的读取不会冲掉之前读到的休息、请假（见 RosterExtractor.replacingDays）。
    /// source：「sync」同步、「desktop」电脑版周表。每条记下来源；authoritativeLeave 标记是否带有权威请假/出差列。
    @discardableResult
    func mergeRoster(_ incoming: Roster, source: String = "sync", authoritativeLeave: Bool = false) -> [RosterEdit] {
        guard !incoming.isEmpty else { return [] }
        // 一页里两个名字挨在一起（「张三李四」）、两半是别的页或以前读到过的人：拆开
        let new = RosterExtractor.splitJoinedNames(incoming, known: Set(roster.keys))
        // 这种读取方式带不带休息/请假/出差列：只有带完整列（或实际读出请假/出差）才记入 leaveSources，避免电脑版无出差列误宣称覆盖请假出差
        var s = settings
        let carriedKinds = RosterMerger.leaveKinds(new, matcher: matcher)
        let carries = RosterMerger.hasLeave(new, matcher: matcher)
        let hasLeaveOrTrip = carriedKinds.contains("请假") || carriedKinds.contains("出差")
        if (hasLeaveOrTrip || (source == "sync" && carries)) && !s.leaveSources.contains(source) {
            s.leaveSources.append(source)
        }
        let lastPublished = publishedDays.max()
        // 先在副本上算好，只赋值一次（每次赋值都会重算已排班的日子、刷新界面）
        let result = RosterMerger.merge(old: roster, oldSources: rosterSources, new: new, source: source, at: Date(),
                                        carriesLeave: carries, carriedKinds: carriedKinds,
                                        today: .today, authoritativeLeave: authoritativeLeave, matcher: matcher)
        // 留一年多，全年统计用
        let cutoff = DayKey.today.adding(days: -400)
        // 以前没拆开存下的「张三李四」也一起拆开
        roster = RosterExtractor.splitJoinedNames(result.roster).mapValues { $0.filter { $0.key >= cutoff } }.filter { !$0.value.isEmpty }
        rosterSources = result.sources.mapValues { $0.filter { $0.key >= cutoff } }.filter { !$0.value.isEmpty }
        if !result.edits.isEmpty { rosterLog = Array((rosterLog + result.edits).suffix(3000)) }
        // 网站排出了新的一周：记下时间，学网站一般什么时候排班
        // 重新开始的那次同步（刚恢复备份、改了名字）不算：恢复的旧数据后面接上新读到的，不是网站刚排出来的
        if !settings.nextSyncIsBaseline, let before = lastPublished, let after = publishedDays.max(), after > before.adding(days: 3) {
            s.publishTimes = Array((s.publishTimes + [Date()]).suffix(40))
            let fresh = publishedDays.filter { $0 > before }.sorted()
            Task { [weak self] in await self?.notifyNewWeek(fresh) }
        }
        if s != settings { settings = s }
        saveRoster()
        saveSourcesAndLog()
        // 已排班的日子变了，「未排班」提醒也要跟着变
        requestReschedule()
        return result.edits
    }

    /// 网站排出了新的一周：告诉我这几天我是什么班（有遥测的特别标出来）
    func notifyNewWeek(_ days: [DayKey]) async {
        guard !Self.isDemo, canSync, role != .manager, settings.notifyChanges,
              let first = days.first, let last = days.last else { return }
        let me = myRosterName
        var lines: [String] = []
        var duty: [DayKey] = []
        for d in days {
            guard let raw = (me.flatMap { roster[$0]?[d] }) ?? schedule[d] else { continue }
            let name = matcher.displayName(raw)
            if WorkloadCounter.isDuty(name) { duty.append(d) }
            lines.append("\(d.month)/\(d.day) \(d.weekdayText) \(name)")
        }
        let title = duty.isEmpty ? "📅 新排班出来了（\(first.month)/\(first.day)–\(last.month)/\(last.day)）"
            : "📅 新排班出来了：你 \(duty.map { "\($0.month)/\($0.day)" }.joined(separator: "、")) 值遥测"
        let body = lines.isEmpty ? "这几天没有给你排班。" : lines.joined(separator: "\n")
        await NotificationService.notifyNow(id: "new-week-\(first)", title: title, body: body, route: "day:\(first)")
        if settings.weChatEnabled && settings.weChatChanges { _ = await pushToWeChat(title: title, content: body) }
    }

    /// 保存从电脑版页面读到的各组说明：
    /// - 若旧数据 >= 3 个组而本次只读到 1 个组（页面半截加载），改为合并而非整表清空；
    /// - 按组归一化指纹对比，仅更新真正发生实质变动的组别（不因纯空白微调或单组修改冲毁其它组的 48 小时 Diff）；
    /// - 自动写入每组近 30 条变更历史，并在命中高危要求关键词时推送一条精简提醒。
    func applyDesktopNotes(_ notes: [String: String]) async {
        let finalNotes: [String: String]
        if settings.desktopGroupNotes.count >= 3 && notes.count == 1 {
            finalNotes = settings.desktopGroupNotes.merging(notes) { _, n in n }
        } else {
            finalNotes = notes
        }
        let now = Date()
        let oldNotes = settings.desktopGroupNotes
        var updated = settings
        var anySubstantiveChange = false
        var highPriorityGroups: [(group: String, keywords: [String])] = []

        for (group, newNote) in finalNotes {
            let oldNote = oldNotes[group]
            let newFP = GroupNotes.normalizedFingerprint(newNote)
            let oldFP = oldNote.map(GroupNotes.normalizedFingerprint)
            if let oldNote, oldFP != newFP {
                anySubstantiveChange = true
                updated.previousDesktopGroupNotes[group] = oldNote
                updated.desktopNotesChangedAtByGroup[group] = now
                let cls = GroupNotes.classifyChange(old: oldNote, new: newNote)
                if cls.severity == .highPriority {
                    highPriorityGroups.append((group, cls.keywords))
                }
                updated.groupNoteHistory[group] = GroupNotes.recordHistory(
                    existing: updated.groupNoteHistory[group] ?? [],
                    group: group,
                    old: oldNote,
                    new: newNote,
                    at: now,
                    limit: 30
                )
            } else if oldNote == nil, !newNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // 首次读取到某组：若历史尚空则存一条基线快照，便于后续检索追溯，但不标为「刚更新」
                if (updated.groupNoteHistory[group] ?? []).isEmpty {
                    updated.groupNoteHistory[group] = GroupNotes.recordHistory(
                        existing: [],
                        group: group,
                        old: nil,
                        new: newNote,
                        at: now,
                        limit: 30
                    )
                }
            }
        }
        if anySubstantiveChange {
            updated.desktopNotesChangedAt = now
        }
        updated.desktopGroupNotes = finalNotes
        updated.lastDesktopNotesFetch = now
        updated.desktopNotesMessage = "读到 \(finalNotes.count) 个组：" + finalNotes.keys.sorted().joined(separator: "、")
        // settings.didSet 已在 sameData 变化时自增 dataRevision，此处不再重复自增
        settings = updated
        if !Self.isDemo, settings.notifyChanges, !settings.nextSyncIsBaseline, !highPriorityGroups.isEmpty {
            let sorted = highPriorityGroups.sorted { $0.group < $1.group }
            let groupsLabel = sorted.map(\.group).joined(separator: "、")
            let keywords = Array(Set(sorted.flatMap(\.keywords))).sorted().prefix(4).joined(separator: " / ")
            let title = "⚠️ \(groupsLabel) 工作要求有重要更新"
            let body = keywords.isEmpty
                ? "检测到重点要求变动，点开查看行级对比。"
                : "新增/修改内容涉及：\(keywords)。点开查看行级对比。"
            await NotificationService.notifyNow(id: "group-note-urgent-\(DayKey.today)", title: title, body: body, route: "day:\(DayKey.today)")
        }
        await rescheduleNotifications()
    }

    /// 超过一天没有同步成功（密码改了、网站换了地址或改版）。
    /// 今天页显示红色横幅：上次同步失败、而且超过 6 小时没成功过（以前要等 24 小时）
    var syncLooksBroken: Bool {
        guard canSync else { return false }
        if syncIsStale { return true }
        guard let last = settings.lastSync, settings.syncState?.isFailure == true else { return false }
        return Date().timeIntervalSince(last) > 6 * 3600
    }

    var syncIsStale: Bool {
        guard canSync else { return false }
        guard let last = settings.lastSync else { return settings.syncState?.isFailure ?? false }
        return Date().timeIntervalSince(last) > 24 * 3600
    }

    /// 很久没同步成功时提醒一次（iPhone 通知 + 微信），同步成功后恢复。
    private func notifyIfSyncStale() async {
        guard syncIsStale, !settings.syncStaleNotified else { return }
        settings.syncStaleNotified = true
        let since = settings.lastSync.map { "从 " + $0.formatted(date: .abbreviated, time: .shortened) + " 起" } ?? ""
        let title = "⚠️ 排班\(since)一直没同步成功"
        let body = "\(settings.lastSyncMessage ?? "同步失败")\n现在的提醒可能不是最新排班。打开值班提醒下拉刷新，或到「设置 › 自检与诊断」查看原因。"
        await NotificationService.notifyNow(id: "sync-stale", title: title, body: body, route: "diagnostics")
        await pushToWeChat(title: title, content: body)
    }

    /// 排班变动的补充说明：新组原来是谁的、我原来的组现在是谁（一天一人一组，多半就是和他换的）。
    /// before：同步前的全员排班；fresh：这次重新读到全员排班的日子（只有这些日子的「现在是谁」可信）。
    func swapDetail(_ change: ScheduleChange, before: Roster, fresh: Set<DayKey>) -> String? {
        SwapExplainer.describe(change, before: before, after: roster, fresh: fresh.contains(change.day),
                               matcher: matcher, isMe: isMe)
    }

    /// 打开 App 时，距离上次同步超过 3 分钟就自动同步一次；即使排班刚同步过，若各组工作内容超过 15 分钟未刷新也自动快刷一次。
    func syncIfStale() async {
        guard canSync else { return }
        let now = Date()
        // 3 分钟内成功过不再同步；连续失败时隔得越来越久（2、4、8 分钟……最多 2 小时）；手动下拉不受影响
        if SyncPolicy.shouldAutoSync(now: now, lastSync: settings.lastSync, lastAttempt: settings.lastSyncAttempt,
                                     failures: settings.syncFailureCount) {
            await sync(full: true)
            return
        }
        if settings.syncViaWeb,
           now.timeIntervalSince(settings.lastDesktopNotesFetch ?? .distantPast) > 15 * 60,
           now.timeIntervalSince(settings.lastDesktopNotesAttempt ?? .distantPast) > 180 {
            let mayLogin = !settings.loginExpiredNotified
            await readDesktopNotes(mayLogin: mayLogin, weeksBack: 0)
        }
    }

    /// 系统在后台唤醒 App 时调用（时间由 iOS 决定，不保证准时）。
    func backgroundRefresh() async {
        guard !Self.isDemo else { return }
        BackgroundRefresh.schedule(notBefore: nextBackgroundSync)   // 先约好下一次，万一这次被系统打断
        settings.lastBackgroundWake = Date()
        await withTaskCancellationHandler {
            // 先发到点的微信（只需要几秒），再同步；同步用完后台时间也不耽误微信
            await sendDueWeChatReminders()
            if canSync {
                await sync(full: false, source: "后台刷新")
                // 同步前还没有数据、没发出去的，同步后再试一次
                await sendDueWeChatReminders()
            }
            await rescheduleNotifications()
            await performAutoBackupIfNeeded()
        } onCancel: {
            // 系统收回后台时间：让正在进行的同步马上停下（等待中的网页会抛出取消），不被系统强行杀掉
            Task { @MainActor in AppStore.shared.cancelRunningSync() }
        }
        BackgroundRefresh.schedule(notBefore: nextBackgroundSync)
        flushSave(wait: true)   // 后台时间随时会被收回，写完再交还
    }

    func cancelRunningSync() { syncTask?.cancel() }

    // 微信推送、日报周报月报在 AppStore+WeChat.swift
    /// 正在补发排班变动的微信（不重复发）
    var isSendingWeChatChange = false
    /// 早、晚、下周预告的发送占位只放内存，成功后才保存已发日期。
    var weChatReminderGate = WeChatReminderGate()

    // MARK: - 收藏的同事

    /// 设置里另加的「只按排班算」的人（调度自动算在内）
    var rotationMembers: Set<String>? {
        settings.scheduleOnlyMembers.isEmpty ? nil : Set(settings.scheduleOnlyMembers)
    }

    /// asOf：按哪一天往前三个月判断是不是调度的人（统计哪个月就传那个月最后一天，和列表一致）
    func isRotating(_ name: String, asOf: DayKey? = nil) -> Bool {
        WorkloadCounter.isRotating(name: name, history: roster[name] ?? [:], members: rotationMembers, matcher: matcher,
                                   asOf: asOf)
    }

    func isFavorite(_ name: String) -> Bool { settings.favorites.contains(name) }

    func toggleFavorite(_ name: String) {
        if let i = settings.favorites.firstIndex(of: name) {
            settings.favorites.remove(at: i)
        } else {
            settings.favorites.append(name)
        }
    }

    // MARK: - 月度统计

    /// 某月的统计文字，可复制或发到微信（走 mySchedule 与日历/今天页完全一致）。
    func monthReport(year: Int, month: Int) -> String {
        let cal = Calendar.app
        let first = DayKey(year: year, month: month, day: 1)
        let count = cal.range(of: .day, in: .month, for: first.date(calendar: cal, hour: 12))?.count ?? 30
        let days = (1...count).map { DayKey(year: year, month: month, day: $0) }
        let mine = mySchedule
        var tally: [String: Int] = [:]
        var order: [String] = []
        var unassigned = 0, unknown = 0
        var lines: [String] = []
        for day in days {
            if let raw = mine[day] {
                let rawName = matcher.displayName(raw)
                let name = (rawName == "未排班" || rawName == "未排") ? "无分工" : rawName
                if tally[name] == nil { order.append(name) }
                tally[name, default: 0] += 1
                lines.append("\(day.dateText)  \(name)")
            } else if isCovered(day) {
                unassigned += 1
                lines.append("\(day.dateText)  无分工")
            } else {
                unknown += 1
            }
        }
        var text = "\(year)年\(month)月排班统计\n"
        if unassigned > 0 {
            if tally["无分工"] == nil { order.append("无分工") }
            tally["无分工", default: 0] += unassigned
        }
        for name in order.sorted(by: { tally[$0]! > tally[$1]! }) { text += "\(name)：\(tally[name]!) 天\n" }
        if unknown > 0 { text += "暂无数据：\(unknown) 天\n" }
        text += "\n" + lines.joined(separator: "\n")
        return text
    }

    // MARK: - 备份

    func backupData() throws -> Data {
        let file = BackupFile(settings: settings,
                              schedule: Dictionary(uniqueKeysWithValues: schedule.map { ($0.key.description, $0.value) }),
                              covered: covered.map(\.description).sorted(),
                              roster: roster.mapValues { days in Dictionary(uniqueKeysWithValues: days.map { ($0.key.description, $0.value) }) },
                              records: records)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }

    /// 写到临时文件，用来分享 / 存到「文件」App。
    func backupFileURL() throws -> URL {
        let stamp = DayKey.today.description
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("值班提醒备份-\(stamp).json")
        try backupData().write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// 从备份恢复：设置、排班、全员排班整体替换。返回恢复了多少天。
    func restore(from data: Data) throws -> Int {
        guard canEdit else { throw NSError(domain: "role", code: 1, userInfo: [NSLocalizedDescriptionKey: "只有管理员能从备份恢复"]) }
        // 在改动任何内存状态或文件前校验全部核心数据；缺失、损坏的排班不能被当作空排班覆盖现有数据。
        let archive = try BackupArchive(data: data)
        // 一段一段容错地读：哪一项坏了只有那一项用默认值（备份里的日期是 ISO 8601）
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 记录：新备份单独一段；旧备份在设置那一段里（历史备份中的旧版 meeting 字段静默忽略）
        let recordsSource = archive.records ?? LegacySettings.extract(LegacySettings.records, from: archive.settings)
        let restoredRecords = recordsSource.map {
            TolerantCoding.decode(RecordsState.self, from: $0, defaults: RecordsState(), encoder: encoder, decoder: decoder)
        }
        var newSettings = AppSettings.load(from: archive.settings, encoder: encoder, decoder: decoder)
        // 旧格式的全员排班可能读错过，清掉，同步时重新读
        let restoredRoster = newSettings.rosterVersion < Self.rosterVersion ? [:] : archive.roster
        newSettings.rosterVersion = Self.rosterVersion
        // 备份时的同步状态已经过时：清掉，马上重新同步（也会重新尝试登录）
        newSettings.lastSync = nil
        newSettings.lastSyncMessage = nil
        newSettings.syncState = nil
        newSettings.syncFailureCount = 0
        newSettings.loginExpiredNotified = false
        newSettings.syncStaleNotified = false
        newSettings.nextSyncIsBaseline = true
        newSettings.leaveSources = []
        // 重装后日历权限要重新给，没给就先关掉
        if newSettings.calendarSync && !CalendarSync.authorized { newSettings.calendarSync = false }
        // 自动备份的文件夹是这台手机上选的，不用备份里的
        // 工作留痕的面容 ID 锁跟着这台手机上的文件放在哪，不用备份里的（否则文件夹对不上，记录全显示丢失）
        newSettings.workLogLock = settings.workLogLock
        newSettings.backupFolderBookmark = settings.backupFolderBookmark
        newSettings.backupFolderName = settings.backupFolderName
        newSettings.lastAutoBackup = settings.lastAutoBackup
        newSettings.autoBackupMessage = settings.autoBackupMessage
        // 「今天的微信发过没有」这些是这台手机上的记号：用备份里的旧记号会把今天已经发过的再发一遍
        newSettings.weChatMorningSent = settings.weChatMorningSent
        newSettings.weChatEveningSent = settings.weChatEveningSent
        newSettings.weChatWeekSent = settings.weChatWeekSent
        newSettings.lastPersonalWeekly = settings.lastPersonalWeekly
        newSettings.lastWeeklyDigest = settings.lastWeeklyDigest
        newSettings.lastMonthlyReport = settings.lastMonthlyReport
        newSettings.dutyHeadsUpSent = settings.dutyHeadsUpSent
        // 备份里没发出去的变动早就过时了，不再发
        newSettings.pendingWeChatChange = nil
        // 全部校验、转换完成后才提交；上面任何校验失败都保留当前数据和磁盘文件。
        // 同名、同来源的恢复也必须使旧请求失效；坏备份在上方抛错，不会打断当前正常同步。
        if !Self.isDemo {
            guard !persistenceBlocked, !rosterBlocked, !recordsBlocked, !sourcesBlocked, !logBlocked else {
                throw CocoaError(.fileReadNoPermission)
            }
            // Match the normal on-disk encoders, not the ISO dates of the exchange format.
            let next = PersistedState(settings: newSettings,
                schedule: Dictionary(uniqueKeysWithValues: archive.schedule.map { ($0.key.description, $0.value) }),
                covered: archive.covered.map(\.description).sorted())
            let nextRoster = restoredRoster.mapValues { days in
                Dictionary(uniqueKeysWithValues: days.map { ($0.key.description, $0.value) })
            }
            let disk = JSONEncoder()
            let files = try [
                "state.json": disk.encode(next), "records.json": disk.encode(restoredRecords ?? records),
                "roster.json": disk.encode(nextRoster), "roster-sources.json": disk.encode(RosterSources()),
                "roster-log.json": disk.encode([RosterEdit]())
            ]
            flushSave(wait: true)
            Self.activeFolder = try Self.restoreStore.install(files)
        }
        scheduleReview = nil
        cancelRunningSync()
        desktopFetch?()
        if !newSettings.calendarSync && settings.calendarSync { CalendarSync.removeRecentManagedEvents() }
        schedule = archive.schedule
        covered = archive.covered
        roster = restoredRoster
        saveRoster()
        if let restoredRecords { records = restoredRecords }
        rosterSources = [:]
        rosterLog = []
        saveSourcesAndLog()
        settings = newSettings
        scheduleChanged()
        Task { [weak self] in await self?.sync(userInitiated: true) }
        return archive.schedule.count
    }

    // MARK: - 工作量统计

    struct Workload: Sendable {
        var days: [DayKey]
        var people: [PersonWorkload]
        var text: String
    }

    /// 某月每个人的工作量（来自全员排班），按上班天数从多到少。
    /// month 为 nil 时统计全年（App 里留着的全员排班，最多一年多）
    /// 统计结果缓存：全员排班、我的排班、设置变了就清掉（全年统计不用每次重算）
    var workloadCache: [String: Workload] = [:]

    func invalidateWorkloadCache() { workloadCache = [:] }

    /// 统计用的数据（全员排班、我的排班、设置）每变一次加一，页面用它判断要不要重算
    /// 上次换主屏幕图标没成功的原因（诊断页显示）
    var appIconError: String?

    // 遥测推算、下次遥测、待休对账、休息预警的缓存（AppStore+Duty.swift 用）
    var rotationCache: [String: SchedulePatterns.Rotation?] = [:]
    var rotationWarmup: (key: String, task: Task<Void, Never>)?
    var dutyTurnCache: (key: String, value: DutyTurn?)?
    var auditCache: (revision: Int, value: RestBalanceAudit.Result?)?
    var restWarningsCache: (key: String, value: [SchedulePatterns.Warning])?

    /// 只有当某组当前展示的说明来自「电脑版页面同步」时，才返回上次电脑版快照与该组独立变动时间，避免手动兜底说明和电脑版历史误对比
    func desktopNoteDiffContext(for group: String) -> (previous: String?, changedAt: Date?) {
        let key = group.filter { !$0.isWhitespace }.uppercased()
        guard let currentDesktop = settings.desktopGroupNotes[key], !currentDesktop.isEmpty else {
            return (nil, nil)
        }
        return (
            previous: settings.previousDesktopGroupNotes[key],
            changedAt: settings.desktopNotesChangedAtByGroup[key] ?? settings.desktopNotesChangedAt
        )
    }

    @Published private(set) var dataRevision = 0

    // 工作量统计、表格导出在 AppStore+Stats.swift
}


/// 在后台串行写 state.json：按先后顺序写，后面的覆盖前面的（都在一个串行队列里，可以跨线程用）
final class StateWriter: @unchecked Sendable {
    static let shared = StateWriter()
    private let queue = DispatchQueue(label: "state-writer", qos: .utility)

    fileprivate func write(_ state: PersistedState, to url: URL) {
        queue.async {
            do {
                let data = try JSONEncoder().encode(state)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                // 写不进去（比如锁屏时文件受保护）：记一笔，下次改动时会再写
                NSLog("state.json 写入失败：\(error.localizedDescription)")
            }
        }
    }

    /// 别的文件（全员排班、来源、变动历史）：在后台编码再写
    func write(to url: URL, encode: @escaping @Sendable () -> Data?) {
        queue.async {
            guard let data = encode() else { return }
            do {
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                NSLog("\(url.lastPathComponent) 写入失败：\(error.localizedDescription)")
            }
        }
    }

    /// 等前面排着的都写完
    func waitUntilDone() { queue.sync {} }
}
