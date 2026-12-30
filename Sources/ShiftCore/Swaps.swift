import Foundation

/// 换班账本里的一条：某天谁替谁上了班。
/// effect：+1 他欠我一天（我替他上了），-1 我欠他一天（他替我上了），0 当天对换、两清。
public struct SwapRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var detected: Date
    public var day: DayKey
    public var person: String
    /// 这天我原来 → 现在
    public var myOld: String
    public var myNew: String
    public var effect: Int
    /// 已经还清（手动标记）
    public var settled: Bool
    /// 手动添加的
    public var manual: Bool
    /// 由换班助手创建的一笔安排。旧版明细保持 nil，绝不按姓名和接近日期猜配对。
    public var transactionID: UUID?

    public init(id: UUID = UUID(), detected: Date = Date(), day: DayKey, person: String, myOld: String, myNew: String,
                effect: Int, settled: Bool = false, manual: Bool = false) {
        self.id = id
        self.detected = detected
        self.day = day
        self.person = person
        self.myOld = myOld
        self.myNew = myNew
        self.effect = effect
        self.settled = settled
        self.manual = manual
    }

    public var summary: String {
        switch effect {
        case 1: return "我替\(person)上了\(myNew)（\(person)欠我一天）"
        case -1: return "\(person)替我上了\(myOld)（我欠\(person)一天）"
        default: return "和\(person)对换：我\(myOld)→\(myNew)"
        }
    }
}

public enum SwapLedger {
    static func key(_ s: String) -> String { s.filter { !$0.isWhitespace }.uppercased() }

    /// 真正要上的岗位（不含休息、请假、出差、未排班；规则在 DayRules）
    static func posts(_ raw: String?, matcher: ShiftMatcher) -> [String] {
        DayRules.posts(raw, matcher: matcher)
    }

    /// 从一处排班变动推断换班：我丢掉的岗位现在是谁上（他替我），我新接的岗位原来是谁的（我替他）。
    /// 两件事是同一个人就是当天对换。只在这一天的全员排班是这次刚读到的时候（fresh）才判断。
    public static func detect(_ change: ScheduleChange, before: Roster, after: Roster, fresh: Bool,
                              matcher: ShiftMatcher, isMe: (String) -> Bool, now: Date = Date()) -> [SwapRecord] {
        let day = change.day
        // 之前没读到过这天的全员排班，就分不出谁是新接手的
        guard fresh, before.values.contains(where: { $0[day] != nil }) else { return [] }
        let oldPosts = posts(change.old, matcher: matcher), newPosts = posts(change.new, matcher: matcher)
        let gained = newPosts.filter { g in !oldPosts.contains { key($0) == key(g) } }
        let lost = oldPosts.filter { g in !newPosts.contains { key($0) == key(g) } }
        func has(_ name: String, _ post: String, in r: Roster) -> Bool {
            posts(r[name]?[day], matcher: matcher).contains { key($0) == key(post) }
        }
        let people = Set(before.keys).union(after.keys).filter { !isMe($0) }
        // 替我上的：现在有我丢掉的岗位，之前没有
        let coveredMe = Set(people.filter { p in lost.contains { has(p, $0, in: after) && !has(p, $0, in: before) } })
        // 我替他的：之前有我新接的岗位，现在没有
        let iCovered = Set(people.filter { p in gained.contains { has(p, $0, in: before) && !has(p, $0, in: after) } })
        let myOld = change.old.map(matcher.displayName) ?? "没排班"
        let myNew = change.new.map(matcher.displayName) ?? "没排班"
        return coveredMe.union(iCovered).sorted().map { p in
            let effect = coveredMe.contains(p) && iCovered.contains(p) ? 0 : (coveredMe.contains(p) ? -1 : 1)
            return SwapRecord(detected: now, day: day, person: p, myOld: myOld, myNew: myNew, effect: effect)
        }
    }

    public enum Registration: Equatable, Sendable {
        case insert
        case unchanged
        case reschedule(previous: DayKey?)
        case conflict
    }

    public static func registration(day: DayKey, person: String, returning: DayKey?,
                                    records: [SwapRecord]) -> Registration {
        guard day != returning else { return .conflict }
        let samePerson = records.filter { $0.person == person }
        let starts = samePerson.filter { $0.day == day }
        if starts.isEmpty {
            return samePerson.contains(where: { $0.day == returning }) ? .conflict : .insert
        }
        guard starts.count == 1, let start = starts.first, start.effect == -1, start.manual,
              let id = start.transactionID, start.id == id else { return .conflict }
        let parts = records.filter { $0.transactionID == id }
        let returns = parts.filter { $0.effect == 1 }
        guard parts.count == 1 + returns.count, returns.count <= 1,
              parts.allSatisfy({ $0.manual && $0.person == person }) else { return .conflict }
        let previous = returns.first?.day
        if previous == returning { return .unchanged }
        guard !parts.contains(where: \.settled),
              !samePerson.contains(where: { $0.transactionID != id && $0.day == returning }) else { return .conflict }
        return .reschedule(previous: previous)
    }

    /// 先检查新旧计划，再整体替换；保留原始换出记录 ID，改期沿用还班记录 ID。
    @discardableResult
    public static func register(day: DayKey, person: String, post: String, returning: DayKey?,
                                returnPost: String?, expected: Registration, into records: inout [SwapRecord]) -> Bool {
        let action = registration(day: day, person: person, returning: returning, records: records)
        guard action == expected, action != .conflict else { return false }
        if action == .unchanged { return true }
        var start = records.first { $0.day == day && $0.person == person }
            ?? SwapRecord(day: day, person: person, myOld: post, myNew: "休息", effect: -1, manual: true)
        start.transactionID = start.id
        let oldReturn = records.first { $0.transactionID == start.id && $0.effect == 1 }
        var next = records.filter { $0.transactionID != start.id }
        next.append(start)
        if let returning {
            var repayment = SwapRecord(id: oldReturn?.id ?? UUID(), day: returning, person: person,
                                       myOld: "休息", myNew: returnPost ?? "班", effect: 1, manual: true)
            repayment.transactionID = start.id
            next.append(repayment)
        }
        records = next.sorted { ($0.day, $0.detected) > ($1.day, $1.detected) }
        return true
    }

    public static func relatedIDs(_ id: UUID, in records: [SwapRecord]) -> Set<UUID> {
        guard let entry = records.first(where: { $0.id == id }) else { return [] }
        guard let transaction = entry.transactionID else { return [id] }
        return Set(records.filter { $0.transactionID == transaction && $0.person == entry.person }.map(\.id))
    }

    public static func toggleSettled(_ id: UUID, in records: inout [SwapRecord]) {
        guard let entry = records.first(where: { $0.id == id }) else { return }
        let ids = relatedIDs(id, in: records)
        for i in records.indices where ids.contains(records[i].id) { records[i].settled = !entry.settled }
    }

    public static func cancel(_ id: UUID, in records: inout [SwapRecord]) {
        let ids = relatedIDs(id, in: records)
        records.removeAll { ids.contains($0.id) }
    }

    /// 每个人的账：正数他欠我几天，负数我欠他几天（已还清的不算）
    public static func balances(_ records: [SwapRecord]) -> [String: Int] {
        var result: [String: Int] = [:]
        for r in records where !r.settled { result[r.person, default: 0] += r.effect }
        return result
    }

    /// 加入新记录：同一天、同一个人、同样结果的不重复记。
    public static func merge(_ new: [SwapRecord], into records: inout [SwapRecord]) {
        for r in new where !records.contains(where: { $0.day == r.day && $0.person == r.person && $0.effect == r.effect }) {
            records.append(r)
        }
        records.sort { ($0.day, $0.detected) > ($1.day, $1.detected) }
    }
}

/// 换班助手：我想把某天的班换出去，谁能替我。
public struct SwapCandidate: Equatable, Sendable {
    public var name: String
    /// 他那天在干什么（没排班、休息、调休…）
    public var thatDay: String
    /// 他欠我几天（负数我欠他）
    public var owesMe: Int
    /// 以前和我换过几次
    public var pastSwaps: Int
    /// 近 30 天（含出差）他上了几天班
    public var recentWork: Int
    /// 近 30 天他值了几次遥测
    public var recentDutyCount: Int = 0
    /// 如果替我上这天，他会连续上班几天（>= 5 天时界面给负荷预警）
    public var consecutiveStreak: Int = 0
    /// 目标日期尚未正式发布排班（仅按近期活跃成员供提前沟通参考）
    public var isUnpublishedDay: Bool = false
    /// 换班前后两周里他有班、我正好有空且无规则冲突的日子（优先同级别岗位）
    public var returnDays: [DayKey]
    /// 为什么排在前面
    public var reasons: [String]

    public init(name: String, thatDay: String, owesMe: Int, pastSwaps: Int, recentWork: Int,
                recentDutyCount: Int = 0, consecutiveStreak: Int = 0, isUnpublishedDay: Bool = false,
                returnDays: [DayKey], reasons: [String]) {
        self.name = name
        self.thatDay = thatDay
        self.owesMe = owesMe
        self.pastSwaps = pastSwaps
        self.recentWork = recentWork
        self.recentDutyCount = recentDutyCount
        self.consecutiveStreak = consecutiveStreak
        self.isUnpublishedDay = isUnpublishedDay
        self.returnDays = returnDays
        self.reasons = reasons
    }
}

public enum SwapFinder {
    /// day：要换出去的那天；myPost：我那天的岗位；mine：我的排班；roster：全员排班；records：换班账本。
    /// today：当前日期（用于锚定近期活跃同事与滚动 30 天负荷，避免选 14 天后的未来班次时返回 0 人）。
    /// publishedDays：网站已正式发布排班的日期集合（非空且不含 day 时标记为未发布预沟通）。
    /// profiles：人员档案（用于过滤已离职、未入职或领导角色）。
    public static func candidates(day: DayKey, myPost: String, mine: [DayKey: String], roster: Roster,
                                  records: [SwapRecord], matcher: ShiftMatcher, isMe: (String) -> Bool,
                                  calendar: Calendar = .current, today: DayKey? = nil,
                                  publishedDays: Set<DayKey> = [], profiles: [PersonProfile] = [],
                                  sitePeople: [String: SiteAPI.Person] = [:]) -> [SwapCandidate] {
        let myDisplay = matcher.displayName(myPost)
        let myParts = DayRules.parts(myPost, matcher: matcher)
        let wantDuty = myParts.contains(.duty)
        let wantDispatch = myDisplay.split(separator: "+").contains { String($0).contains("调度") }
        let wantGroup = myDisplay.split(separator: "+").contains { GroupNotes.isGroup(String($0)) }
        let balances = SwapLedger.balances(records)
        let anchor = today ?? day
        let activeWindowA = anchor.adding(days: -21, calendar: calendar)...anchor.adding(days: 14, calendar: calendar)
        let activeWindowB = day.adding(days: -14, calendar: calendar)...day.adding(days: 14, calendar: calendar)
        let unpublished = !publishedDays.isEmpty && !publishedDays.contains(day)
        let profileMap = Dictionary(profiles.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

        // 有空：没排，或者只是普通休息（调休、请假、出差、值班交接前都不算有空）
        func free(_ raw: String?) -> Bool { DayRules.canCover(raw, matcher: matcher) }
        func works(_ raw: String?) -> Bool { !DayRules.posts(raw, matcher: matcher).isEmpty }
        func busyOrTrip(_ raw: String?) -> Bool { DayRules.isWorking(raw, matcher: matcher) }
        func isDutyDay(_ raw: String?) -> Bool { DayRules.parts(raw, matcher: matcher).contains(.duty) }
        func isDispatchDay(_ raw: String?) -> Bool {
            guard let raw else { return false }
            return matcher.displayName(raw).split(separator: "+").contains { String($0).contains("调度") }
        }
        func isGroupDay(_ raw: String?) -> Bool {
            guard let raw else { return false }
            return matcher.displayName(raw).split(separator: "+").contains { GroupNotes.isGroup(String($0)) }
        }
        func inMandatoryRest(on target: DayKey, in history: [DayKey: String]) -> Bool {
            (1...3).contains { back in
                let d = target.adding(days: -back, calendar: calendar)
                return isDutyDay(history[d]) && SchedulePatterns.expectedRest(after: d, calendar: calendar).contains(target)
            }
        }
        func hasForwardDutyConflict(takingDutyOn target: DayKey, in history: [DayKey: String]) -> Bool {
            let restWindow = SchedulePatterns.expectedRest(after: target, calendar: calendar)
            let nextDay = target.adding(days: 1, calendar: calendar)
            // 次日 08:30 才交班：次日有岗、出差、请假或调休都会撞上
            if let rawNext = history[nextDay] {
                let parts = DayRules.parts(rawNext, matcher: matcher)
                if parts.contains(.duty) || parts.contains(.post) || parts.contains(.trip)
                    || parts.contains(.leave) || parts.contains(.compLeave) {
                    return true
                }
            }
            // 整个 2–3 天强制休息期不得有岗位或出差
            for restDay in restWindow where busyOrTrip(history[restDay]) {
                return true
            }
            return false
        }

        // 把目标日换出去后，我自己剩余的排班（用于检验我能否接对方的还班日，不再被自己即将换出的遥测误伤）
        var myAfterSwap = mine
        myAfterSwap.removeValue(forKey: day)

        // 我的历史岗位资质（用于校验双向互换日我能否顶对方的班：遥测/调度需同资质，遥测人员可兼顶常规组别）
        let myAllPosts = Array(mine.values)
        let myHasHistory = !myAllPosts.isEmpty
        let iCanDoDuty = !myHasHistory || myAllPosts.contains(where: isDutyDay) || wantDuty
        let iCanDoDispatch = !myHasHistory || myAllPosts.contains(where: isDispatchDay) || wantDispatch
        let iCanDoGroup = !myHasHistory || myAllPosts.contains(where: isGroupDay) || myAllPosts.contains(where: isDutyDay) || wantGroup || wantDuty

        func iCanCover(_ theirRaw: String, on r: DayKey) -> Bool {
            guard works(theirRaw), free(myAfterSwap[r]) else { return false }
            guard !inMandatoryRest(on: r, in: myAfterSwap) else { return false }
            let theirDuty = isDutyDay(theirRaw)
            let theirDispatch = isDispatchDay(theirRaw)
            let theirGroup = isGroupDay(theirRaw)
            if theirDuty && (!iCanDoDuty || hasForwardDutyConflict(takingDutyOn: r, in: myAfterSwap)) { return false }
            if theirDispatch && !iCanDoDispatch { return false }
            if theirGroup && !iCanDoGroup { return false }
            return true
        }

        // 校验同事替我值遥测后的 2–3 天强制休息冲突：
        // - 次日（day+1）尚未交班，任何岗位/出差/请假/调休均为硬冲突；
        // - day+2/day+3 若对方是常规班且我正好有空且有资质可双向互换接走，则互换后对方仍可完整休息，不判硬冲突。
        func hasUnresolvableDutyRestConflict(for history: [DayKey: String]) -> Bool {
            let restWindow = SchedulePatterns.expectedRest(after: day, calendar: calendar)
            let nextDay = day.adding(days: 1, calendar: calendar)
            if let rawNext = history[nextDay] {
                let parts = DayRules.parts(rawNext, matcher: matcher)
                if parts.contains(.duty) || parts.contains(.post) || parts.contains(.trip)
                    || parts.contains(.leave) || parts.contains(.compLeave) {
                    return true
                }
            }
            for restDay in restWindow where restDay != nextDay {
                guard let rawRest = history[restDay], busyOrTrip(rawRest) else { continue }
                let parts = DayRules.parts(rawRest, matcher: matcher)
                // 出差、请假、调休或另一天遥测无法通过普通互换消解
                if parts.contains(.trip) || parts.contains(.leave) || parts.contains(.compLeave) || parts.contains(.duty) {
                    return true
                }
                // 常规岗位只有在「我能接手做双向互换」时才不算冲突
                if !iCanCover(rawRest, on: restDay) {
                    return true
                }
            }
            return false
        }

        // 滚动 30 天窗口：消除每月 1–3 号全员 0 天的断崖
        let loadEnd = min(day, anchor)
        let loadDays = (0..<30).map { loadEnd.adding(days: -$0, calendar: calendar) }

        var result: [SwapCandidate] = []
        for (name, history) in roster where !isMe(name) {
            // 过滤网站人员表标记不参加值班的人员
            if sitePeople[name]?.onDuty == false { continue }
            // 过滤档案中已离职、未入职或领导
            if let profile = profileMap[name] {
                if profile.role(on: day) == .leader { continue }
                if let left = profile.left, left < day { continue }
                if let joined = profile.joined, joined > day { continue }
            }
            // 最近活跃（锚定当前日期，同时兼容历史测试日期）
            guard history.keys.contains(where: { activeWindowA.contains($0) || activeWindowB.contains($0) }) else { continue }
            let raw = history[day]
            // 那天要有空：没排岗位，也不是调休、请假、出差
            guard free(raw) else { continue }
            // 还在值完遥测后的 2–3 天强制休息里，不打扰
            guard !inMandatoryRest(on: day, in: history) else { continue }

            let allRaw = Array(history.values)
            if wantDuty && !allRaw.contains(where: isDutyDay) { continue }
            if wantDispatch && !allRaw.contains(where: isDispatchDay) { continue }
            if wantGroup && !allRaw.contains(where: isGroupDay) { continue }

            // 我值遥测换给他：完整校验随后 2–3 天强制休息期与次日出差/请假冲突（支持 day+2/day+3 双向互换消解）
            if wantDuty && hasUnresolvableDutyRestConflict(for: history) { continue }

            // 计算替班后产生的连续上班天数
            var streak = 1
            var back = 1
            while back <= 10 && busyOrTrip(history[day.adding(days: -back, calendar: calendar)]) {
                streak += 1
                back += 1
            }
            var fwd = 1
            while fwd <= 10 && busyOrTrip(history[day.adding(days: fwd, calendar: calendar)]) {
                streak += 1
                fwd += 1
            }

            let past = records.filter { $0.person == name }.count
            let recent = loadDays.filter { busyOrTrip(history[$0]) }.count
            let recentDuties = loadDays.filter { isDutyDay(history[$0]) }.count

            // 双向互换日：同时搜索换班前（today+1..<day）和换班后（day+1...day+14）
            let minReturn = anchor.adding(days: 1, calendar: calendar)
            let beforeCandidates = (-14 ... -1).map { day.adding(days: $0, calendar: calendar) }.filter { $0 >= minReturn }
            let afterCandidates = (1...14).map { day.adding(days: $0, calendar: calendar) }
            let returnPool = (beforeCandidates + afterCandidates).filter { r in
                guard let theirRaw = history[r] else { return false }
                return iCanCover(theirRaw, on: r)
            }
            // 同级别岗位互换优先（遥测↔遥测、调度↔调度、组↔组），其次距离目标日更近的日期
            let sortedBack = returnPool.sorted { a, b in
                let aSame = (wantDuty && isDutyDay(history[a]))
                    || (wantDispatch && isDispatchDay(history[a]))
                    || (wantGroup && isGroupDay(history[a]))
                let bSame = (wantDuty && isDutyDay(history[b]))
                    || (wantDispatch && isDispatchDay(history[b]))
                    || (wantGroup && isGroupDay(history[b]))
                if aSame != bSame { return aSame }
                return a < b
            }

            var reasons: [String] = []
            let owes = balances[name] ?? 0
            if owes > 0 { reasons.append("欠你 \(owes) 天") }
            if owes < 0 { reasons.append("你欠他 \(-owes) 天") }
            if past > 0 { reasons.append("换过 \(past) 次") }
            if !sortedBack.isEmpty { reasons.append("可双向互换") }
            if streak >= 5 { reasons.append("替班后连上 \(streak) 天") }
            result.append(SwapCandidate(name: name, thatDay: raw.map(matcher.displayName) ?? "没排班", owesMe: owes,
                                        pastSwaps: past, recentWork: recent, recentDutyCount: recentDuties,
                                        consecutiveStreak: streak, isUnpublishedDay: unpublished,
                                        returnDays: Array(sortedBack.prefix(5)), reasons: reasons))
        }
        // 欠我的优先，其次无高连班风险、换过的、能双向互换的、近 30 天上班少的
        return result.sorted {
            let aOk = $0.consecutiveStreak < 5 ? 1 : 0
            let bOk = $1.consecutiveStreak < 5 ? 1 : 0
            return ($0.owesMe, aOk, $0.pastSwaps, $0.returnDays.isEmpty ? 0 : 1, -$0.recentWork, $1.name)
                > ($1.owesMe, bOk, $1.pastSwaps, $1.returnDays.isEmpty ? 0 : 1, -$1.recentWork, $0.name)
        }
    }
}

/// 全员排班里某天某个岗位换了人（谁和谁换了班）
public struct TeamChange: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var detected: Date
    public var day: DayKey
    public var post: String
    public var from: [String]
    public var to: [String]

    public init(id: UUID = UUID(), detected: Date = Date(), day: DayKey, post: String, from: [String], to: [String]) {
        self.id = id
        self.detected = detected
        self.day = day
        self.post = post
        self.from = from
        self.to = to
    }

    public var summary: String {
        "\(post)：\(from.isEmpty ? "（没人）" : from.joined(separator: "、")) → \(to.isEmpty ? "（没人）" : to.joined(separator: "、"))"
    }

    public func involves(_ name: String) -> Bool { from.contains(name) || to.contains(name) }
}

public enum RosterDiff {
    /// 某天每个岗位（组别、遥测、调度等，不含休息）是谁
    static func holders(_ roster: Roster, day: DayKey, matcher: ShiftMatcher) -> [String: (post: String, names: [String])] {
        var result: [String: (post: String, names: [String])] = [:]
        for (name, days) in roster {
            for post in SwapLedger.posts(days[day], matcher: matcher) {
                let key = SwapLedger.key(post)
                result[key, default: (post, [])].names.append(name)
            }
        }
        return result.mapValues { ($0.post, $0.names.sorted()) }
    }

    /// days：这次重新读到、之前也读到过的日子
    public static func changes(before: Roster, after: Roster, days: Set<DayKey>, matcher: ShiftMatcher,
                               now: Date = Date()) -> [TeamChange] {
        var result: [TeamChange] = []
        for day in days.sorted() {
            // 这次读到的人比上次少一半以上：多半是没读全，不比
            let countBefore = before.values.filter { $0[day] != nil }.count
            let countAfter = after.values.filter { $0[day] != nil }.count
            guard countAfter * 2 >= countBefore else { continue }
            let b = holders(before, day: day, matcher: matcher), a = holders(after, day: day, matcher: matcher)
            for key in Set(b.keys).union(a.keys).sorted() {
                // 岗位之前没人或现在没人（第一次排出来、取消了）不算换班
                guard let from = b[key]?.names, let to = a[key]?.names, Set(from) != Set(to) else { continue }
                result.append(TeamChange(detected: now, day: day, post: a[key]?.post ?? b[key]?.post ?? key,
                                         from: from.filter { !to.contains($0) }, to: to.filter { !from.contains($0) }))
            }
        }
        return result
    }
}
