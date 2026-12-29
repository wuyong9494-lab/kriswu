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
    }

    struct Participant: Codable, Identifiable, Sendable {
        let id: String
        let name: String
        let employeeID: String
        let rows: [Int]
    }

    struct Submission: Codable, Sendable {
        let ref: String
        let version: Int
        let submittedAt: Int
        let returned: Bool
        let values: [[Double]]?
        var accepted: Bool { !returned && submittedAt > 0 && values != nil }
        func hundredths(_ month: Int) -> Int {
            (values ?? []).reduce(0) { $0 + Int(($1[month] * 100).rounded()) }
        }
    }

    struct Status: Codable, Sendable {
        let id: String
        let deadline: Int
        let closed: Bool
        let members: [Submission]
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
        var errorDescription: String? { rawValue }
    }

    let invitation: Invitation
    let participants: [Participant]
    let created: Date
    let digest: String
    let originalName: String
    private(set) var status: Status?
    private(set) var lastSync: Date?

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
    func submission(_ person: Participant) -> Submission? {
        status?.members.first { $0.ref == person.id }
    }
    func needsReview(_ person: Participant) -> Bool {
        guard let item = submission(person), item.accepted else { return false }
        return months.indices.contains { item.hundredths($0) != months[$0].days * 100 }
    }
    func total(_ month: Int) -> Double {
        let amount = status?.members.filter(\.accepted).reduce(0) { $0 + $1.hundredths(month) } ?? 0
        return Double(amount) / 100
    }

    /// Reject partial, stale or misaligned reports as a unit. Never sum two
    /// versions of someone's response or align rows by their display name.
    mutating func receive(_ incoming: Status) throws {
        guard incoming.id == id, incoming.deadline >= (status?.deadline ?? invitation.deadline),
              incoming.members.count == participants.count,
              Set(incoming.members.map(\.ref)) == Set(participants.map(\.id)),
              status?.closed != true || incoming.closed else { throw Failure.mismatch }
        for member in participants {
            guard let item = incoming.members.first(where: { $0.ref == member.id }),
                  item.version >= (submission(member)?.version ?? 0), item.submittedAt >= 0
            else { throw Failure.mismatch }
            guard let values = item.values else {
                guard item.submittedAt == 0, !item.returned else { throw Failure.mismatch }
                continue
            }
            guard values.count == member.rows.count, item.submittedAt > 0 || item.returned,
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
        let groups = Dictionary(grouping: workbook.lines, by: \.employeeID)
        guard groups.count == participants.count,
              Set(participants.map(\.employeeID)).count == participants.count,
              Set(participants.map(\.id)).count == participants.count,
              invitation.members.count == participants.count else { throw Failure.mismatch }
        for (person, entry) in zip(participants, invitation.members) {
            guard person.id == entry.ref, person.rows.count == entry.count,
                  let lines = groups[person.employeeID], lines.first?.name == person.name,
                  lines.map(\.row) == person.rows else { throw Failure.mismatch }
        }
        // A task decoded from disk must pass the same checks as a live response.
        var verified = self
        try verified.receive(status)
        return try workbook.export(values: verified.mappedValues(allowPartial: kind != .full))
    }

    func mappedValues(allowPartial: Bool = false) throws -> [Int: [Double]] {
        guard status != nil, complete || allowPartial else { throw Failure.unfinished }
        var result: [Int: [Double]] = [:]
        for person in participants {
            guard let item = submission(person) else { throw Failure.mismatch }
            if allowPartial && !item.accepted { continue }
            guard item.accepted, let values = item.values, values.count == person.rows.count else {
                throw Failure.mismatch
            }
            for (row, fields) in zip(person.rows, values) {
                guard result.updateValue(fields, forKey: row) == nil else { throw Failure.mismatch }
            }
        }
        return result
    }
}
