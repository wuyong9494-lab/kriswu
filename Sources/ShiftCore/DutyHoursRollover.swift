import Foundation

/// The caller supplies only tasks loaded from the organizer's current account and department.
struct DutyHoursRollover: Sendable {
    typealias Item = DutyHoursCollection
    let previous: Item
    private let month: Int

    init?(_ history: [Item], before months: [DutyHoursWorkbook.Month]) {
        guard let first = months.map(\.key).min(),
              let year = Int(first.prefix(4)), let number = Int(first.suffix(2)), (1...12).contains(number) else { return nil }
        let last = String(format: "%04d-%02d", number == 1 ? year - 1 : year, number == 1 ? 12 : number - 1)
        // Ambiguous duplicates may be separate teams. Do not mix their rosters.
        let candidates = history.filter {
            $0.status?.closed == true && $0.months.map(\.key).max() == last && $0.profiles != nil
        }
        guard candidates.count == 1, let item = candidates.first,
              let index = item.months.firstIndex(where: { $0.key == last }) else { return nil }
        previous = item
        month = index
    }

    struct Differences: Sendable {
        let added: Int
        let removed: Int
        let changed: Int
        let details: [String]
        let baseline: String
    }

    func compare(_ book: DutyHoursWorkbook) -> Differences {
        let baseline = Dictionary(grouping: previous.participants, by: \.employeeID)
        let next = Dictionary(grouping: book.lines, by: \.employeeID)
        let before = Set(baseline.keys), after = Set(next.keys)
        var details = [String]()
        var changedCount = 0
        for id in before.union(after).sorted() {
            guard let old = baseline[id]?.first else {
                if let name = next[id]?.first?.name { details.append("新增　\(name) · \(id)") }
                continue
            }
            guard let lines = next[id], let first = lines.first else {
                details.append("移出　\(old.name) · \(id)")
                continue
            }
            var reasons = [String]()
            func compareField(_ label: String, _ from: String, _ to: String) {
                guard from != to else { return }
                reasons.append("\(label) \(from.isEmpty ? "未填" : from) → \(to.isEmpty ? "未填" : to)")
            }
            compareField("姓名", old.name, first.name)
            compareField("离职日期", previous.departure(old), first.departure)
            if let profile = previous.profiles?[old.id] {
                compareField("入职日期", profile.joined, first.joined)
                // Compare against the sealed export. Returned or unreadable rows
                // have no accepted additions and must not alter the baseline.
                let prior = profile.projects + (previous.submission(old)?.additions ?? [])
                let projects = lines.map { Item.Project(code: $0.projectID, title: $0.projectName, start: $0.start, end: $0.end) }
                let priorGroups = Dictionary(grouping: prior, by: { Item.codeKey($0.code) })
                let currentGroups = Dictionary(grouping: projects, by: { Item.codeKey($0.code) })
                let oldIDs = Set(priorGroups.keys)
                let newIDs = Set(currentGroups.keys)
                let additions = newIDs.subtracting(oldIDs).sorted()
                let removals = oldIDs.subtracting(newIDs).sorted()
                if !additions.isEmpty { reasons.append("增加 " + additions.joined(separator: "、")) }
                if !removals.isEmpty { reasons.append("移除 " + removals.joined(separator: "、")) }
                for key in oldIDs.intersection(newIDs).sorted() {
                    guard let earlier = priorGroups[key], let later = currentGroups[key], earlier != later else { continue }
                    guard earlier.count == 1, later.count == 1, let a = earlier.first, let b = later.first else {
                        reasons.append("\(key) 编号重复，请核对各行")
                        continue
                    }
                    compareField("项目编号", a.code, b.code)
                    compareField("\(key) 项目名称", a.title, b.title)
                    compareField("\(key) 开始日期", a.start, b.start)
                    compareField("\(key) 结束日期", a.end, b.end)
                }
                if additions.isEmpty && removals.isEmpty &&
                    prior.map({ Item.codeKey($0.code) }) != projects.map({ Item.codeKey($0.code) }) {
                    reasons.append("项目行序")
                }
            } else { reasons.append("上期资料缺失") }
            if !reasons.isEmpty {
                changedCount += 1
                details.append("\(first.name) · \(id)　" + reasons.joined(separator: "，"))
            }
        }
        let prev = previous.months[month]
        return Differences(added: after.subtracting(before).count, removed: before.subtracting(after).count,
                           changed: changedCount, details: details,
                           baseline: "\(prev.key) · 标准 \(prev.days) 天 · 上期 \(previous.months.count) 列，本期 \(book.months.count) 列")
    }

    // Only codes that are already available in the CURRENT catalog, with the same
    // unambiguous identifier and title. Never include prior day values or dates.
    func suggestions(for current: Item, catalog: [Item.Project]) -> [String: [String]] {
        let projects = Dictionary(grouping: catalog, by: { Item.codeKey($0.code) })
        let roster = Dictionary(grouping: previous.participants, by: \.employeeID)
        var result: [String: [String]] = [:]
        for person in current.participants {
            guard let matches = roster[person.employeeID], matches.count == 1, let prior = matches.first,
                  prior.name == person.name, let profile = previous.profiles?[prior.id],
                  let next = current.profiles?[person.id], profile.joined == next.joined,
                  let row = previous.submission(prior), row.accepted, !previous.needsReview(prior),
                  let values = row.values else { continue }
            // A departure recorded on last month's sealed form may have been
            // omitted from the new template. Never suggest a former employee's
            // projects after that date or before the new employee joins.
            let priorDeparture = previous.departure(prior)
            let list = profile.projects + row.additions
            guard list.count == values.count else { continue }
            var codes: [String] = []
            for (index, project) in list.enumerated() where values[index].indices.contains(month) && values[index][month] > 0 {
                guard let group = projects[Item.codeKey(project.code)], group.count == 1,
                      let match = group.first, match.title == project.title,
                      current.months.contains(where: {
                          $0.key >= String(next.joined.prefix(7)) &&
                          (priorDeparture.isEmpty || $0.key <= String(priorDeparture.prefix(7))) &&
                          (next.departure.isEmpty || $0.key <= String(next.departure.prefix(7))) &&
                          (match.start.isEmpty || $0.key >= String(match.start.prefix(7))) &&
                          (match.end.isEmpty || $0.key <= String(match.end.prefix(7)))
                      }), !codes.contains(match.code) else { continue }
                codes.append(match.code)
                if codes.count == 20 { break }
            }
            if !codes.isEmpty { result[person.id] = codes }
        }
        return result
    }
}

extension DutyHoursCollection {
    var deliveryName: String {
        guard exportKind == .full, !readyForDelivery else { return exportName }
        let suffix = "_待核对.xlsx"
        var base = URL(fileURLWithPath: originalName).deletingPathExtension().lastPathComponent
        while base.utf8.count + suffix.utf8.count > 255 && !base.isEmpty { base.removeLast() }
        return base + suffix
    }
}
