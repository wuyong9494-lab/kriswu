import Foundation

extension DutyHoursCollection {
    var deliveryContents: [String: Delivery.Content] {
        var result = [String: Delivery.Content]()
        for person in participants {
            guard let entry = submission(person), entry.accepted, let values = entry.values else { continue }
            result[person.id] = .init(values: values, departure: entry.changes?.departure ?? "", additions: entry.additions)
        }
        return result
    }

    struct CellChange: Sendable, Equatable {
        let member: String
        let project: String
        let field: String
        let address: String
        let previous: String
        let current: String
    }

    // Match original rows by immutable Excel address. Appended rows instead
    // follow employee + project, since another employee's addition can move
    // an unchanged value. In this case display both addresses.
    func cellChanges(in workbook: DutyHoursWorkbook) throws -> [CellChange]? {
        guard let previous = lastDelivery?.contents else { return nil }
        var checked = try restored()
        try checked.index(workbook)
        let current = checked.deliveryContents
        let columns = Array("JKLMNOPQRSTU")
        struct Row {
            let number: Int
            let project: Project
            let exit: String
            let values: [Double]?
        }
        func projection(_ data: [String: Delivery.Content], person: Participant, profile: Profile,
                        next: inout Int) throws -> [String: Row] {
            let entry = data[person.id]
            let exit = entry?.departure ?? ""
            let projects = profile.projects + (entry?.additions ?? [])
            guard entry == nil || entry?.values.count == projects.count else { throw Failure.mismatch }
            var result = [String: Row]()
            for (index, project) in projects.enumerated() {
                let original = person.rows.indices.contains(index)
                let number = original ? person.rows[index] : next
                if !original { next += 1 }
                let key = original ? "r" + String(number) : "a" + Self.codeKey(project.code)
                let values = entry?.values[index]
                guard result[key] == nil, values == nil || values?.count == months.count else { throw Failure.mismatch }
                result[key] = Row(number: number, project: project, exit: exit.isEmpty ? profile.departure : exit,
                                  values: values)
            }
            return result
        }
        var changes = [CellChange]()
        var a = workbook.lastRow + 1, b = a
        for person in checked.participants {
            guard let profile = checked.profiles?[person.id] else { throw Failure.mismatch }
            let left = try projection(previous, person: person, profile: profile, next: &a)
            let right = try projection(current, person: person, profile: profile, next: &b)
            for key in Set(left.keys).union(right.keys).sorted() {
                let lhs = left[key], rhs = right[key]
                guard let project = (rhs ?? lhs)?.project else { continue }
                let moved = lhs != nil && rhs != nil && lhs?.number != rhs?.number
                func record(_ column: String, _ field: String, _ old: String?, _ new: String?) {
                    guard old != new || (moved && new != nil) else { return }
                    let from = lhs.map { column + String($0.number) }
                    let to = rhs.map { column + String($0.number) }
                    let address = moved ? [from, to].compactMap { $0 }.joined(separator: " → ") : to ?? from ?? ""
                    changes.append(CellChange(member: person.name + " · " + person.employeeID,
                                              project: project.code + " · " + project.title, field: field,
                                              address: address, previous: old ?? (lhs == nil ? "无此行" : "空白"),
                                              current: new ?? (rhs == nil ? "无此行" : "空白")))
                }
                if key.hasPrefix("a") {
                    record("D", "项目编号", lhs?.project.code, rhs?.project.code)
                    record("E", "项目名称", lhs?.project.title, rhs?.project.title)
                    record("F", "项目开始", lhs?.project.start.nonemptyDate, rhs?.project.start.nonemptyDate)
                    record("G", "项目结束", lhs.map { $0.project.end.nonemptyDate ?? "进行中" },
                           rhs.map { $0.project.end.nonemptyDate ?? "进行中" })
                }
                record("I", "离职日期", lhs?.exit.nonemptyDate, rhs?.exit.nonemptyDate)
                for i in months.indices {
                    func value(_ row: Row?) -> String? {
                        guard let amount = row?.values?[i] else { return nil }
                        return ((amount * 100).rounded() / 100).formatted() + " 天"
                    }
                    record(String(columns[i]), months[i].key, value(lhs), value(rhs))
                }
            }
        }
        return changes
    }
}

private extension String {
    var nonemptyDate: String? { isEmpty ? nil : self }
}
