import Foundation

/// A rehearsal uses the existing .progress template storage format and the existing
/// CloudBase choice-field protocol. No directory, work item or free text is copied.
enum DepartmentToolProgress {
    private static let title = "任务进度演练"
    private static func fields(tasks: Int, members: Int) -> [DepartmentToolField] {
        let taskCodes = (1...tasks).map { String(format: "模拟任务 %02d", $0) }
        let memberCodes = (1...members).map { String(format: "模拟成员 %02d", $0) }
        return [
            DepartmentToolField("任务代号", .choice, options: taskCodes),
            DepartmentToolField("成员代号", .choice, options: memberCodes),
            DepartmentToolField("进度", .choice, options: (0...10).map { "\($0 * 10)%" }),
            DepartmentToolField("需要协助", .choice, options: ["否", "是"])
        ]
    }

    static func form(tasks: Int, members: Int, deadline: Date, now: Date = Date()) throws -> DepartmentToolForm {
        guard (2...30).contains(tasks), (2...30).contains(members) else { throw DepartmentToolError.schema }
        guard deadline.timeIntervalSince(now) > 0, deadline.timeIntervalSince(now) <= 180 * 86400 else {
            throw DepartmentToolError.deadline
        }
        var form = DepartmentToolForm(template: .progress, now: now)
        form.title = title
        form.deadline = Int(deadline.timeIntervalSince1970)
        form.fields = fields(tasks: tasks, members: members)
        try form.validate(openingAt: Int(now.timeIntervalSince1970))
        return form
    }

    static func recognizes(_ form: DepartmentToolForm) -> Bool {
        guard form.title == title, form.fields.count == 4 else { return false }
        let tasks = form.fields[0].options.count
        let members = form.fields[1].options.count
        guard (2...30).contains(tasks), (2...30).contains(members) else { return false }
        let expected = fields(tasks: tasks, members: members)
        return zip(form.fields, expected).allSatisfy {
            $0.label == $1.label && $0.kind == $1.kind && $0.options == $1.options && $0.required
        }
    }

    struct Report: Identifiable, Equatable {
        let record: DepartmentToolRecord
        let task: String
        let member: String
        let percent: Int
        let needsHelp: Bool
        var id: String { record.id }
    }

    struct Task: Identifiable, Equatable {
        let id: String
        let reports: [Report]
        var completed: Int { reports.filter { $0.percent == 100 }.count }
    }

    struct Summary: Equatable {
        let tasks: [Task]
        let conflicts: [Report]
        var latest: [Report] { tasks.flatMap(\.reports) }
        var unreported: [String] { tasks.filter { $0.reports.isEmpty }.map(\.id) }
        var needsHelp: [Report] { latest.filter(\.needsHelp) }
    }

    /// Order by submitted time, never by download or approval time. Two reports
    /// within the same second are ambiguous: both need human resolution.
    static func summarize(_ revision: DepartmentToolRevision) -> Summary? {
        guard recognizes(revision.form) else { return nil }
        let fields = revision.form.fields
        var byPair = [String: [Report]]()
        for row in revision.records where row.status == .approved {
            let values = row.entry.values
            guard let task = values[fields[0].id], let member = values[fields[1].id],
                  let raw = values[fields[2].id], let percent = Int(raw.dropLast()),
                  let help = values[fields[3].id],
                  zip(fields, [task, member, raw, help]).allSatisfy({ $0.options.contains($1) }) else { return nil }
            let report = Report(record: row, task: task, member: member, percent: percent, needsHelp: help == "是")
            byPair[task + "/" + member, default: []].append(report)
        }
        var accepted = [String: [Report]]()
        var conflicts = [Report]()
        for pair in byPair.values {
            let last = pair.map(\.record.entry.createdAt).max()
            let newest = pair.filter { $0.record.entry.createdAt == last }
            if newest.count == 1, let row = newest.first {
                accepted[row.task, default: []].append(row)
            } else {
                conflicts.append(contentsOf: newest)
            }
        }
        let tasks = fields[0].options.map { task in
            Task(id: task, reports: (accepted[task] ?? []).sorted { $0.member < $1.member })
        }
        return Summary(tasks: tasks, conflicts: conflicts.sorted { $0.id < $1.id })
    }
}
