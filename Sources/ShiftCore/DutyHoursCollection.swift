import Foundation

/// Only Invitation is sent when creating a task. People, original rows and
/// employee numbers remain with the workbook on the collecting device.
struct DutyHoursCollection: Codable, Identifiable, Sendable {
    struct Invitation: Codable, Sendable {
        struct Entry: Codable, Sendable {
            let ref: String
            let proof: String
            let box: String
            let count: Int
        }
        let id: String
        let months: [DutyHoursWorkbook.Month]
        let deadline: Int
        let members: [Entry]
        var format: Int? = 2
    }

    struct Participant: Codable, Identifiable, Sendable {
        let id: String
        let name: String
        let employeeID: String
        let rows: [Int]
    }

    typealias Project = DutyHoursWorkbook.Project

    struct Profile: Codable, Sendable {
        let joined: String
        let departure: String
        let projects: [Project]
    }

    struct Changes: Codable, Sendable {
        let departure: String
        let additions: [Project]
    }

    struct Submission: Codable, Sendable {
        let ref: String
        let version: Int
        let submittedAt: Int
        let returned: Bool
        let values: [[Double]]?
        var addedCount: Int?
        var extrasBox: String?
        // Derived on the organizer's device. Never accepted from the network.
        var changes: Changes?
        var reviewNotes: [String]?
        var unreadable: Bool?
        var accepted: Bool { !returned && submittedAt > 0 && values != nil && unreadable != true }
        var additions: [Project] { accepted ? (changes?.additions ?? []) : [] }
        func hundredths(_ month: Int) -> Int {
            (values ?? []).reduce(0) { $0 + Int(($1[month] * 100).rounded()) }
        }
    }

    struct Status: Codable, Sendable {
        let id: String
        let deadline: Int
        let closed: Bool
        var members: [Submission]
        var enhanced: Bool?
    }

    enum Failure: String, LocalizedError {
        case mismatch = "汇总结果和原表不一致，已停止导出。请刷新并核对原表。"
        case badFile = "请使用上级下发的空白 .xlsx 文件，大小不要超过 8 MB。"
        case limit = "超出填报范围，请按部门分表。每份最多 200 人、3000 行，每人 200 行。"
        case account = "请先在 WuMind 登录本机内置通道，再用原部门账号打开。"
        case server = "当前版本未连接工时填报服务，请联系管理员。"
        case local = "本机原表或凭据不可用，请解锁设备并检查剩余空间。"
        case network = "暂时无法确认结果，请检查网络并刷新。重试创建会沿用同一任务。"
        case unfinished = "仍有未填报或退回的成员，请先催报。"
        case deadline = "请选择未来 180 天内的截止时间。"
        case upgrade = "项目清单尚未启用，请刷新后在原任务中重试。原链接和已交数据不变。"
        var errorDescription: String? { rawValue }
    }

    let invitation: Invitation
    let participants: [Participant]
    let created: Date
    let digest: String
    let originalName: String
    private(set) var status: Status?
    private(set) var lastSync: Date?
    private(set) var profiles: [String: Profile]?
    private(set) var catalogCount: Int?

    var id: String { invitation.id }
    var deadline: Date { Date(timeIntervalSince1970: TimeInterval(status?.deadline ?? invitation.deadline)) }
    var months: [DutyHoursWorkbook.Month] { invitation.months }
    var title: String { months.map(\.key).joined(separator: "、") + " 工时填报" }
    var closed: Bool { status?.closed == true || deadline <= Date() }
    var expired: Bool { deadline.addingTimeInterval(30 * 86400) <= Date() }
    var count: Int { status?.members.filter(\.accepted).count ?? 0 }
    var complete: Bool { !participants.isEmpty && count == participants.count }
    var pending: [Participant] { participants.filter { submission($0)?.accepted != true } }
    var exceptions: [Participant] { participants.filter { needsReview($0) } }
    var enhanced: Bool { status?.enhanced == true }
    var additionCount: Int { status?.members.reduce(0) { $0 + $1.additions.count } ?? 0 }

    /// Only the reporting period and Beijing deadline belong in a group preview.
    /// Keep the original address (including the fragment) on its own final line.
    var invitationPeriod: String {
        let keys = months.map(\.key).sorted()
        guard let first = keys.first, let last = keys.last else { return "" }
        let year = first.prefix(4)
        let numbers = keys.compactMap { Int($0.suffix(2)) }
        guard let start = numbers.first, let end = numbers.last,
              numbers.count == keys.count else { return "" }
        if last.prefix(4) != year {
            if keys.count == 2 {
                return "\(year).\(first.suffix(2))、\(last.prefix(4)).\(last.suffix(2))"
            }
            return "跨年 · 共 \(keys.count) 个月"
        }
        if numbers.count == 1 { return "\(year)年\(start)月" }
        if end - start + 1 == numbers.count { return "\(year)年\(start)–\(end)月" }
        if numbers.count <= 3 { return "\(year)年" + numbers.map(String.init).joined(separator: "、") + "月" }
        return "\(year)年 · 共 \(keys.count) 个月"
    }

    var invitationDeadline: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: deadline)
    }

    func invitationMessage(address: String, reminder: Bool) -> String {
        let heading = invitationPeriod + "工时填报"
        let detail = reminder ? "未交或已退回，请于\(invitationDeadline)前提交" : "\(invitationDeadline) 截止"
        return "\(heading)\n\(detail)\n\(address)"
    }

    func departure(_ person: Participant) -> String {
        if let item = submission(person), item.accepted, let date = item.changes?.departure, !date.isEmpty {
            return date
        }
        return profiles?[person.id]?.departure ?? ""
    }
    func submission(_ person: Participant) -> Submission? {
        status?.members.first { $0.ref == person.id }
    }
    func needsReview(_ person: Participant) -> Bool {
        guard let item = submission(person), !item.returned else { return false }
        if item.unreadable == true { return true }
        guard item.accepted else { return false }
        return item.reviewNotes?.isEmpty == false ||
            months.indices.contains { item.hundredths($0) != months[$0].days * 100 }
    }
    func total(_ month: Int) -> Double {
        let amount = status?.members.filter(\.accepted).reduce(0) { $0 + $1.hundredths(month) } ?? 0
        return Double(amount) / 100
    }

    mutating func index(_ workbook: DutyHoursWorkbook) throws {
        let groups = Dictionary(grouping: workbook.lines, by: \.employeeID)
        guard workbook.months == months, groups.count == participants.count,
              Set(participants.map(\.employeeID)).count == participants.count,
              Set(participants.map(\.id)).count == participants.count,
              invitation.members.count == participants.count else { throw Failure.mismatch }
        var indexed = [String: Profile]()
        for (person, entry) in zip(participants, invitation.members) {
            guard person.id == entry.ref, person.rows.count == entry.count,
                  let lines = groups[person.employeeID], let first = lines.first,
                  first.name == person.name, lines.map(\.row) == person.rows else { throw Failure.mismatch }
            let projects = lines.map { Project(code: $0.projectID, title: $0.projectName, start: $0.start, end: $0.end) }
            indexed[person.id] = Profile(joined: first.joined, departure: first.departure, projects: projects)
        }
        profiles = indexed
        catalogCount = workbook.catalog.count
    }

    static func codeKey(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.uppercased()
    }

    private static func validDate(_ text: String) -> Bool {
        if text.isEmpty { return true }
        let parts = text.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1900...2099).contains(y), (1...12).contains(m), (1...31).contains(d),
              text == String(format: "%04d-%02d-%02d", y, m, d) else { return false }
        return DateComponents(year: y, month: m, day: d).isValidDate(in: Calendar(identifier: .gregorian))
    }

    /// Never trust the browser's project names, row order or dates just because
    /// the numeric totals were accepted. Compare with the original on device.
    func review(_ item: Submission, catalog: [String: Project]) throws -> [String] {
        guard let profile = profiles?[item.ref], let change = item.changes, let values = item.values,
              change.additions.count == item.addedCount, change.additions.count <= 20,
              profile.projects.count + change.additions.count == values.count,
              values.allSatisfy({ $0.count == months.count }),
              Self.validDate(change.departure),
              profile.departure.isEmpty || profile.departure == change.departure,
              change.departure.isEmpty || change.departure >= profile.joined else { throw Failure.mismatch }
        var notes: [String] = []
        if !change.departure.isEmpty && profile.departure.isEmpty { notes.append("新增离职日期") }
        var codes = Set(profile.projects.map { Self.codeKey($0.code) })
        for (index, project) in change.additions.enumerated() {
            let key = Self.codeKey(project.code)
            guard !key.isEmpty, codes.insert(key).inserted,
                  !project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  project.code.count <= 64, project.title.count <= 120,
                  (project.code + project.title).rangeOfCharacter(from: .controlCharacters) == nil,
                  Self.validDate(project.start), Self.validDate(project.end),
                  project.end.isEmpty || project.start <= project.end,
                  values[profile.projects.count + index].contains(where: { $0 > 0 }) else { throw Failure.mismatch }
            if let canonical = catalog[key] {
                guard canonical == project else { throw Failure.mismatch }
            } else {
                notes.append("手填项目 \(project.code)")
            }
        }
        let projects = profile.projects + change.additions
        for (index, row) in values.enumerated() {
            let project = projects[index]
            for month in months.indices where row[month] > 0 {
                let key = months[month].key
                guard key >= String(profile.joined.prefix(7)),
                      change.departure.isEmpty || key <= String(change.departure.prefix(7))
                else { throw Failure.mismatch }
                if key < String(project.start.prefix(7)) || (!project.end.isEmpty && key > String(project.end.prefix(7))) {
                    notes.append("\(key) 超出项目 \(project.code) 周期")
                }
            }
        }
        return notes
    }

    /// Reject partial, stale or misaligned reports as a unit. Never sum two
    /// versions of someone's response or align rows by their display name.
    mutating func receive(_ incoming: Status) throws {
        guard incoming.id == id, incoming.deadline >= (status?.deadline ?? invitation.deadline),
              incoming.members.count == participants.count,
              Set(incoming.members.map(\.ref)) == Set(participants.map(\.id)),
              status?.closed != true || incoming.closed,
              !enhanced || incoming.enhanced == true else { throw Failure.mismatch }
        for member in participants {
            guard let item = incoming.members.first(where: { $0.ref == member.id }),
                  item.version >= (submission(member)?.version ?? 0), item.submittedAt >= 0
            else { throw Failure.mismatch }
            let extra = item.addedCount ?? 0
            guard (0...20).contains(extra) else { throw Failure.mismatch }
            guard let values = item.values else {
                guard item.submittedAt == 0, !item.returned, extra == 0, item.extrasBox == nil else { throw Failure.mismatch }
                continue
            }
            guard values.count == member.rows.count + extra, item.submittedAt > 0 || item.returned,
                  item.returned || item.unreadable == true ||
                    (item.changes?.additions.count ?? 0) == extra && (item.extrasBox == nil || item.changes != nil),
                  values.allSatisfy({ row in
                      row.count == months.count && row.allSatisfy {
                          $0.isFinite && (0...31).contains($0) && abs(($0 * 100).rounded() - $0 * 100) < 0.000001
                      }
                  }), months.indices.allSatisfy({ item.hundredths($0) <= 3100 })
            else { throw Failure.mismatch }
        }
        status = incoming
        lastSync = Date()
    }

    enum ExportKind { case progress, full, cached }

    var exportKind: ExportKind {
        if expired && status?.closed != true { return .cached }
        return complete ? .full : .progress
    }

    var exportName: String {
        let url = URL(fileURLWithPath: originalName)
        if exportKind == .full { return url.lastPathComponent }
        let label = exportKind == .cached ? "本机记录" : "进度"
        let suffix = "_\(label)_\(count)人共\(participants.count)人.xlsx"
        var stem = url.deletingPathExtension().lastPathComponent
        while stem.utf8.count + suffix.utf8.count > 255 && !stem.isEmpty { stem.removeLast() }
        return stem + suffix
    }

    /// Check the whole roster against the original, even for blank rows.
    /// Only the accepted submissions can contribute values to a progress file.
    func exportWorkbook(_ workbook: DutyHoursWorkbook, kind: ExportKind) throws -> Data {
        guard let status, workbook.months == months, kind == exportKind else { throw Failure.mismatch }
        // A task decoded from disk must pass the same checks as a live response.
        var verified = self
        try verified.index(workbook)
        try verified.receive(status)
        let catalog = Self.lookup(workbook.catalog)
        var departures: [Int: String] = [:]
        var additions: [DutyHoursWorkbook.Addition] = []
        for person in participants {
            guard let item = verified.submission(person), item.accepted, let change = item.changes,
                  let source = person.rows.first, let values = item.values else { continue }
            _ = try verified.review(item, catalog: catalog)
            if !change.departure.isEmpty && verified.profiles?[person.id]?.departure == "" {
                for row in person.rows { departures[row] = change.departure }
            }
            for (index, project) in change.additions.enumerated() {
                additions.append(.init(sourceRow: source, project: project, values: values[person.rows.count + index]))
            }
        }
        return try workbook.export(values: verified.mappedValues(allowPartial: kind != .full),
                                   departures: departures, additions: additions)
    }

    static func lookup(_ projects: [Project]) -> [String: Project] {
        Dictionary(projects.map { (codeKey($0.code), $0) }, uniquingKeysWith: { first, _ in first })
    }

    struct TableRow: Identifiable, Sendable {
        let id: String
        let person: Participant
        let joined: String
        let departure: String
        let project: Project
        let added: Bool
        let days: [Double]?
        let review: Bool
        let state: String

        func matches(_ query: String) -> Bool {
            query.isEmpty || [person.name, person.employeeID, project.code, project.title].contains {
                $0.localizedStandardContains(query)
            }
        }
    }

    // Independent of Excel visibility flags. A hidden source row can still be
    // the only project the employee spent time on.
    func tableRows() throws -> [TableRow] {
        var result: [TableRow] = []
        for person in participants {
            guard let profile = profiles?[person.id], let item = submission(person) else { throw Failure.mismatch }
            let projects = profile.projects + item.additions
            guard !item.accepted || item.values?.count == projects.count else { throw Failure.mismatch }
            let review = needsReview(person)
            let state = item.returned ? "已退回" : review ? "需核对" : item.accepted ? "已交" : "未交"
            let exit = departure(person)
            for (index, project) in projects.enumerated() {
                result.append(.init(id: person.id + "-" + String(index), person: person, joined: profile.joined,
                                    departure: exit, project: project, added: index >= profile.projects.count,
                                    days: item.accepted ? item.values?[index] : nil, review: review, state: state))
            }
        }
        return result
    }

    func mappedValues(allowPartial: Bool = false) throws -> [Int: [Double]] {
        guard status != nil, complete || allowPartial else { throw Failure.unfinished }
        var result: [Int: [Double]] = [:]
        for person in participants {
            guard let item = submission(person) else { throw Failure.mismatch }
            if allowPartial && !item.accepted { continue }
            guard item.accepted, let values = item.values, values.count == person.rows.count + item.additions.count else {
                throw Failure.mismatch
            }
            for (row, fields) in zip(person.rows, values) {
                guard result.updateValue(fields, forKey: row) == nil else { throw Failure.mismatch }
            }
        }
        return result
    }
}
