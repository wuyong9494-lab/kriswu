import Foundation

/// Declarative forms only. No script, endpoint, formula or action can be embedded in a field.
enum DepartmentToolError: String, LocalizedError, Equatable {
    case permission = "请先用值班管理员身份登录，并核对部门账号审批状态。"
    case field = "字段名和选项各不超过 60 字、不可重复。单选题需要 2 至 30 个选项。"
    case schema = "请填写 80 字以内的应用名称，并设置 1 至 20 个字段，至少一个必填。"
    case expired = "收集已结束。已有记录仍可审批和导出。"
    case invalidDate = "请选择有效的日期，结束或归还日期不能早于开始日期。"
    case deadline = "请将截止时间设在未来 180 天以内。"
    case invalidNumber = "请输入 0 到 999999.99 之间的数字，最多两位小数。"
    case invalidText = "请检查必填项、字符长度和单选内容。"
    case stale = "当前版本已变化，请返回重新核对。"
    case duplicate = "本次回执已登记，请核对原记录。"
    case mismatch = "记录与该版本不匹配，已保留原数据。"
    case capacity = "当前版本已达到容量上限，请新建版本。"
    case storage = "无法安全读写本机文件。请检查可用空间，解锁后重试。"
    case network = "尚未收到服务回执。请检查网络或联系管理员，稍后重试同一操作。"
    case notConfigured = "管理员尚未启用在线收集。本机登记、审批和导出仍可使用。"
    var errorDescription: String? { rawValue }
}

private extension String {
    var cleanToolText: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func validToolText(max: Int) -> Bool {
        !isEmpty && utf16.count <= max && cleanToolText == self &&
        !unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.value == 0xFFFE || $0.value == 0xFFFF }
    }
    var validToolID: Bool { UUID(uuidString: self)?.uuidString.lowercased() == self }
}

struct DepartmentToolField: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case text, number, date, choice
        var label: String {
            switch self {
            case .text: return "文字"
            case .number: return "数字"
            case .date: return "日期"
            case .choice: return "单选"
            }
        }
        var symbol: String {
            switch self {
            case .text: return "textformat"
            case .number: return "number"
            case .date: return "calendar"
            case .choice: return "checklist"
            }
        }
    }
    var id = UUID().uuidString.lowercased()
    var label: String
    var kind: Kind
    var required: Bool
    var options: [String]

    init(_ label: String, _ kind: Kind = .text, required: Bool = true, options: [String] = []) {
        self.label = label
        self.kind = kind
        self.required = required
        self.options = options
    }

    func validate() throws {
        guard id.validToolID, label.validToolText(max: 60) else { throw DepartmentToolError.field }
        if kind == .choice {
            guard (2...30).contains(options.count), Set(options).count == options.count,
                  options.allSatisfy({ $0.validToolText(max: 60) }) else { throw DepartmentToolError.field }
        } else if !options.isEmpty { throw DepartmentToolError.field }
    }

    func checked(_ raw: String?) throws -> String {
        let value = (raw ?? "").cleanToolText
        if value.isEmpty && !required { return "" }
        guard value.validToolText(max: 500) else { throw DepartmentToolError.invalidText }
        switch kind {
        case .text: break
        case .choice:
            guard options.contains(value) else { throw DepartmentToolError.invalidText }
        case .number:
            guard value.range(of: #"^(0|[1-9][0-9]{0,5})(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else {
                throw DepartmentToolError.invalidNumber
            }
        case .date:
            guard value.range(of: #"^(19|20|21)[0-9]{2}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else {
                throw DepartmentToolError.invalidDate
            }
            let components = value.split(separator: "-").compactMap { Int($0) }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            guard components.count == 3, let day = cal.date(from: .init(year: components[0], month: components[1], day: components[2])),
                  cal.component(.month, from: day) == components[1], cal.component(.day, from: day) == components[2] else {
                throw DepartmentToolError.invalidDate
            }
        }
        return value
    }
}

enum DepartmentToolTemplate: String, CaseIterable, Codable, Sendable {
    case overtime = "加班统计"
    case leave = "请假登记"
    case training = "培训签到"
    case equipment = "设备借用"
    case signup = "会议报名"
    case progress = "项目进展"
    case survey = "意见收集"
    case custom = "自定义"
    var icon: String {
        switch self {
        case .overtime: return "clock.badge.checkmark"
        case .leave: return "sun.max"
        case .training: return "graduationcap"
        case .equipment: return "shippingbox"
        case .signup: return "person.3"
        case .progress: return "chart.bar"
        case .survey: return "text.bubble"
        case .custom: return "square.and.pencil"
        }
    }

    static func matching(_ request: String) -> Self {
        if request.contains("加班") { return .overtime }
        if ["请假","调休","年假"].contains(where: request.contains) { return .leave }
        if ["设备","借用","归还"].contains(where: request.contains) { return .equipment }
        if ["培训","签到","考勤"].contains(where: request.contains) { return .training }
        if ["报名","会议","参会"].contains(where: request.contains) { return .signup }
        if ["项目","进度","进展"].contains(where: request.contains) { return .progress }
        if ["建议","意见","调查","问卷"].contains(where: request.contains) { return .survey }
        return .custom
    }

    func fields(request: String = "") -> [DepartmentToolField] {
        typealias F = DepartmentToolField
        var fields = [F("姓名")]
        switch self {
        case .overtime: fields += [F("日期", .date), F("项目"), F("时长（小时）", .number), F("事由")]
        case .leave: fields += [F("假别", .choice, options: ["年假","调休","其他"]), F("开始日期", .date), F("结束日期", .date), F("天数", .number)]
        case .training: fields += [F("培训名称"), F("日期", .date), F("参加方式", .choice, options: ["现场","线上"])]
        case .equipment: fields += [F("设备名称"), F("设备编号"), F("借用日期", .date), F("归还日期", .date)]
        case .signup: fields += [F("参会方式", .choice, options: ["现场","线上","请假"])]
        case .progress: fields += [F("项目"), F("阶段", .choice, options: ["准备","进行中","已完成","需协调"]), F("本周进展"), F("后续计划", required: false)]
        case .survey: fields = [F("意见"), F("建议", required: false)]
        case .custom: fields += [F("事项")]
        }
        // The user's request stays on the device. Only selected schema fields can be shared.
        if request.contains("匿名") { fields.removeAll { $0.label == "姓名" } }
        if request.contains("工号") && !request.contains("匿名") { fields.insert(F("工号"), at: min(1, fields.count)) }
        if request.contains("部门名称") { fields.append(F("部门名称")) }
        if request.contains("备注") { fields.append(F("备注", required: false)) }
        if request.contains("人数") { fields.append(F("人数", .number)) }
        return fields
    }
}

/// This is the only payload an organizer may publish. No owner identifier, past
/// response, comment or original text request is included.
struct DepartmentToolForm: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString.lowercased()
    var title: String
    var fields: [DepartmentToolField]
    var deadline: Int

    init(template: DepartmentToolTemplate, request: String = "", now: Date = Date()) {
        title = template == .custom ? "" : template.rawValue
        fields = template.fields(request: request)
        deadline = Int(now.timeIntervalSince1970) + 7 * 86400
    }

    var end: Date { Date(timeIntervalSince1970: TimeInterval(deadline)) }

    func validate(openingAt now: Int? = nil) throws {
        guard id.validToolID, title.validToolText(max: 80), (1...20).contains(fields.count),
              fields.contains(where: \.required), deadline > 0,
              Set(fields.map(\.id)).count == fields.count,
              Set(fields.map(\.label)).count == fields.count else { throw DepartmentToolError.schema }
        for field in fields { try field.validate() }
        if let now, !(deadline > now && deadline <= now + 180 * 86400) { throw DepartmentToolError.deadline }
    }

    func newRevision(now: Date = Date()) -> Self {
        var copy = self
        copy.id = UUID().uuidString.lowercased()
        if end <= now { copy.deadline = Int(now.timeIntervalSince1970) + 7 * 86400 }
        return copy
    }

    func checked(_ values: [String:String]) throws -> [String:String] {
        guard Set(values.keys).isSubset(of: Set(fields.map(\.id))) else { throw DepartmentToolError.mismatch }
        var result = [String:String]()
        for field in fields { result[field.id] = try field.checked(values[field.id]) }
        for (first, second) in [("开始日期","结束日期"),("借用日期","归还日期")] {
            if let a = fields.first(where: { $0.label == first && $0.kind == .date }),
               let b = fields.first(where: { $0.label == second && $0.kind == .date }),
               let start = result[a.id], !start.isEmpty, let end = result[b.id], !end.isEmpty, start > end {
                throw DepartmentToolError.invalidDate
            }
        }
        return result
    }
}

struct DepartmentToolSubmission: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var values: [String:String]
    var createdAt: Int
    init(id: String = UUID().uuidString.lowercased(), values: [String:String], createdAt: Int) {
        self.id = id
        self.values = values
        self.createdAt = createdAt
    }
}

struct DepartmentToolRecord: Identifiable, Codable, Equatable, Sendable {
    enum Status: String, Codable, CaseIterable, Sendable {
        case pending = "待审批"
        case approved = "已通过"
        case declined = "未通过"
    }
    enum Channel: String, Codable, Sendable {
        case remote = "在线"
        case local = "本机"
        case returned = "回执导入"
    }
    struct Decision: Codable, Equatable, Sendable {
        let status: Status
        let comment: String
        let at: Date
    }
    let entry: DepartmentToolSubmission
    let channel: Channel
    var decisions: [Decision] = []
    var id: String { entry.id }
    var status: Status { decisions.last?.status ?? .pending }
}

struct DepartmentToolRevision: Identifiable, Codable, Equatable, Sendable {
    typealias Record = DepartmentToolRecord
    struct Snapshot: Decodable, Sendable {
        let id: String
        let items: [DepartmentToolSubmission]
        let closed: Bool
    }
    enum State: String, Codable, Sendable {
        case local, online, closed
    }
    let form: DepartmentToolForm
    var state: State = .local
    var records: [Record] = []
    var synced: Date?
    var id: String { form.id }
    var pending: Int { records.filter { $0.status == .pending }.count }
    var approved: Int { records.filter { $0.status == .approved }.count }
    var expired: Bool { Date() >= form.end }
    var open: Bool { !expired && (state == .local || state == .online) }
    // A test collector drops snapshots thirty days after the deadline.
    // Preserve downloaded records and allow a new version in that case.
    var canArchive: Bool {
        state == .local || (state == .online && Date().timeIntervalSince(form.end) >= 30 * 86400)
    }

    mutating func archive() throws {
        guard canArchive else { throw DepartmentToolError.stale }
        state = .closed
    }

    var stateLabel: String {
        switch state {
        case .local: return expired ? "已截止" : "仅本机"
        case .online: return expired ? "已截止 · 可同步" : "在线收集中"
        case .closed: return "已封存"
        }
    }

    mutating func enter(values: [String:String], channel: Record.Channel = .local,
                        id: String = UUID().uuidString.lowercased(), at now: Date = Date()) throws {
        guard channel != .remote, id.validToolID else { throw DepartmentToolError.mismatch }
        guard !records.contains(where: { $0.id == id }) else { throw DepartmentToolError.duplicate }
        guard now < form.end, state == .local || state == .online else { throw DepartmentToolError.expired }
        guard records.filter({ $0.channel != .remote }).count < 200 else { throw DepartmentToolError.capacity }
        let entry = DepartmentToolSubmission(id: id, values: try form.checked(values), createdAt: Int(now.timeIntervalSince1970))
        records.insert(Record(entry: entry, channel: channel), at: 0)
    }

    mutating func review(_ original: Record, status: Record.Status, comment: String, at now: Date = Date()) throws {
        guard let index = records.firstIndex(of: original), original.status != status else { throw DepartmentToolError.stale }
        let note = comment.cleanToolText
        guard note.isEmpty || note.validToolText(max: 240) else { throw DepartmentToolError.invalidText }
        guard records[index].decisions.count < 100 else { throw DepartmentToolError.capacity }
        records[index].decisions.append(.init(status: status, comment: note, at: now))
    }

    /// Remote entries are immutable. An incomplete or changed snapshot may never remove
    /// an existing row, resurrect a collection, or discard a local review decision.
    mutating func merge(_ snapshot: Snapshot, closing: Bool = false, now: Date = Date()) throws {
        guard snapshot.id == id, state == .online, !closing || snapshot.closed,
              snapshot.items.count <= 200 else { throw DepartmentToolError.mismatch }
        var pendingInsert = [Record]()
        var seen = Set<String>()
        for item in snapshot.items {
            guard item.id.validToolID, seen.insert(item.id).inserted, item.createdAt > 0,
                  item.createdAt <= form.deadline else { throw DepartmentToolError.mismatch }
            var entry = item
            entry.values = try form.checked(item.values)
            if let old = records.first(where: { $0.id == entry.id }) {
                guard old.channel == .remote && old.entry == entry else { throw DepartmentToolError.mismatch }
            } else {
                pendingInsert.append(Record(entry: entry, channel: .remote))
            }
        }
        guard records.filter({ $0.channel == .remote }).allSatisfy({ seen.contains($0.id) }) else {
            throw DepartmentToolError.mismatch
        }
        records += pendingInsert
        records.sort { a, b in
            if a.entry.createdAt == b.entry.createdAt { return a.id < b.id }
            return a.entry.createdAt > b.entry.createdAt
        }
        if snapshot.closed { state = .closed }
        synced = now
    }

    struct Statistic: Equatable {
        var label: String
        var value: String
    }

    var totals: [Statistic] {
        let accepted = records.filter { $0.status == .approved }
        var rows = [Statistic(label: "登记总数", value: "\(records.count)"),
                    .init(label: "待审批", value: "\(pending)"),
                    .init(label: "未通过", value: "\(records.count - approved - pending)"),
                    .init(label: "已通过", value: "\(approved)")]
        for field in form.fields {
            let values = accepted.compactMap { $0.entry.values[field.id] }.filter { !$0.isEmpty }
            switch field.kind {
            case .number:
                let sum = values.compactMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }.reduce(0,+)
                rows.append(Statistic(label: field.label, value: values.isEmpty ? "—" : NSDecimalNumber(decimal: sum).stringValue))
            case .choice:
                for value in field.options {
                    rows.append(Statistic(label: field.label + " · " + value, value: String(values.filter { $0 == value }.count)))
                }
            default: break
            }
        }
        return rows
    }
}

struct DepartmentTool: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let template: DepartmentToolTemplate
    private(set) var versions: [DepartmentToolRevision]
    var current: DepartmentToolRevision { versions[versions.count - 1] }

    init(template: DepartmentToolTemplate, form: DepartmentToolForm, now: Date = Date()) throws {
        try form.validate(openingAt: Int(now.timeIntervalSince1970))
        self.template = template
        versions = [DepartmentToolRevision(form: form)]
    }

    func validate() throws {
        guard (1...60).contains(versions.count), Set(versions.map(\.id)).count == versions.count else { throw DepartmentToolError.storage }
        for (index, revision) in versions.enumerated() {
            try revision.form.validate()
            guard revision.records.count <= 400, Set(revision.records.map(\.id)).count == revision.records.count,
                  index == versions.count - 1 || revision.state == .closed else { throw DepartmentToolError.storage }
            for row in revision.records {
                guard row.id.validToolID, row.entry.createdAt > 0, row.entry.createdAt <= revision.form.deadline,
                      row.decisions.count <= 100, row.decisions.allSatisfy({ $0.comment.isEmpty || $0.comment.validToolText(max: 240) }),
                      try revision.form.checked(row.entry.values) == row.entry.values else { throw DepartmentToolError.storage }
            }
        }
    }

    mutating func revise(_ form: DepartmentToolForm, replacing id: String, now: Date = Date()) throws {
        guard current.id == id, current.state == .local || current.state == .closed,
              !versions.contains(where: { $0.id == form.id }) else { throw DepartmentToolError.stale }
        guard versions.count < 60 else { throw DepartmentToolError.capacity }
        try form.validate(openingAt: Int(now.timeIntervalSince1970))
        versions[versions.count - 1].state = .closed
        versions.append(DepartmentToolRevision(form: form))
    }

    mutating func change(_ id: String, _ edit: (inout DepartmentToolRevision) throws -> Void) throws {
        guard let i = versions.firstIndex(where: { $0.id == id }) else { throw DepartmentToolError.stale }
        var next = versions[i]
        try edit(&next)
        guard next.form == versions[i].form, i == versions.count - 1 || next.state == .closed else { throw DepartmentToolError.stale }
        versions[i] = next
    }
}
