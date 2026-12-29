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

    struct Differences {
        let added: Int
        let removed: Int
        let changed: Int
    }

    func compare(_ book: DutyHoursWorkbook) -> Differences {
        let baseline = Dictionary(grouping: previous.participants, by: \.employeeID)
        let next = Dictionary(grouping: book.lines, by: \.employeeID)
        let before = Set(baseline.keys), after = Set(next.keys)
        let changed = before.intersection(after).filter { id in
            guard let old = baseline[id]?.first, let profile = previous.profiles?[old.id],
                  let lines = next[id], let first = lines.first else { return true }
            return first.name != old.name || previous.departure(old) != first.departure ||
                Set(profile.projects.map { Item.codeKey($0.code) }) != Set(lines.map { Item.codeKey($0.projectID) })
        }
        return Differences(added: after.subtracting(before).count, removed: before.subtracting(after).count,
                           changed: changed.count)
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
            let list = profile.projects + row.additions
            guard list.count == values.count else { continue }
            var codes: [String] = []
            for (index, project) in list.enumerated() where values[index].indices.contains(month) && values[index][month] > 0 {
                guard let group = projects[Item.codeKey(project.code)], group.count == 1,
                      let match = group.first, match.title == project.title,
                      current.months.contains(where: {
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
