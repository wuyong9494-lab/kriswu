import Foundation

/// A verified archive may be kept in the *read-only* history of the current
/// device. It has no link, authentication material or live task operations.
struct DutyHoursSavedHistory: Codable, Identifiable, Sendable {
    let archivedAt: Date
    let snapshot: DutyHoursCollection
    var id: String { snapshot.id }

    init(archivedAt: Date, snapshot: DutyHoursCollection) throws {
        guard snapshot.id.utf8.count == 32, snapshot.id.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }) else { throw DutyHoursCollection.Failure.mismatch }
        let item = try snapshot.archivalCopy()
        _ = try item.tableRows()
        self.archivedAt = archivedAt
        self.snapshot = item
    }

    /// Do not count the same task twice. Independent files covering one
    /// period remain separate so the annual summary flags the ambiguity.
    static func timeline(live: [DutyHoursCollection], saved: [Self]) -> [DutyHoursCollection] {
        var seen = Set(live.map(\.id))
        return live + saved.compactMap { seen.insert($0.id).inserted ? $0.snapshot : nil }
    }
}

/// Only compares workbooks within the already authorized organizer's timeline.
/// A different checksum may reflect formatting, hidden data, or a revised
/// workbook. Never silently merge, replace, or copy values between them.
struct DutyHoursIntake: Sendable {
    typealias TaskFile = DutyHoursCollection

    struct Conflict: Identifiable, Sendable {
        enum Kind: Int, Sendable {
            case identical, matchingRows, revision, overlap
        }
        let id: String
        let kind: Kind
        let months: [String]
        let sharedPeople: Int
        let differentLimits: [String]
        let source: TaskFile

        var heading: String {
            switch kind {
            case .identical: return "同一份原表"
            case .matchingRows: return "人员、项目行和月份一致"
            case .revision: return "存在重复人员和月份"
            case .overlap: return "同月其他名单"
            }
        }
    }

    let conflicts: [Conflict]
    let departures: [String]
    let repeatedCodes: [String]

    init(_ book: DutyHoursWorkbook, digest: String, timeline: [TaskFile]) {
        let people = Dictionary(grouping: book.lines, by: \.employeeID)
        let current = Dictionary(uniqueKeysWithValues: book.months.map { ($0.key, $0.days) })
        var departed = [String](), repeated = [String]()
        for employee in people.keys.sorted() {
            guard let lines = people[employee], let row = lines.first else { continue }
            let label = row.name + " · " + employee
            if !row.departure.isEmpty { departed.append(label + "　" + row.departure) }
            let codes = Dictionary(grouping: lines, by: { TaskFile.codeKey($0.projectID) })
            for code in codes.keys.sorted() {
                guard let duplicates = codes[code], duplicates.count > 1 else { continue }
                let numbers = duplicates.map { String($0.row) }.joined(separator: "、")
                repeated.append("\(label)　\(code) · 第 \(numbers) 行")
            }
        }
        departures = departed
        repeatedCodes = repeated
        conflicts = timeline.compactMap { source -> Conflict? in
            let months = source.months.filter { current[$0.key] != nil }
            guard !months.isEmpty else { return nil }
            let shared = source.participants.filter { people[$0.employeeID] != nil }
            let limits = months.compactMap { month -> String? in
                guard let next = current[month.key], next != month.days else { return nil }
                return "\(month.key)　\(month.days) 天 → \(next) 天"
            }
            let kind: Conflict.Kind
            if !digest.isEmpty && source.digest == digest {
                kind = .identical
            } else if shared.isEmpty {
                kind = .overlap
            } else if source.months == book.months, shared.count == people.count,
                      shared.count == source.participants.count,
                      shared.allSatisfy({ person in
                          guard let lines = people[person.employeeID], let first = lines.first,
                                let profile = source.profiles?[person.id], first.name == person.name,
                                profile.departure == first.departure, profile.joined == first.joined,
                                person.rows == lines.map(\.row), lines.count == profile.projects.count else { return false }
                          return zip(lines, profile.projects).allSatisfy { line, project in
                              line.projectID == project.code && line.projectName == project.title &&
                              line.start == project.start && line.end == project.end
                          }
                      }) {
                kind = .matchingRows
            } else {
                kind = .revision
            }
            return Conflict(id: source.id, kind: kind, months: months.map(\.key),
                            sharedPeople: shared.count, differentLimits: limits, source: source)
        }.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            if lhs.source.created != rhs.source.created { return lhs.source.created > rhs.source.created }
            return lhs.id < rhs.id
        }
    }

    var requiresConfirmation: Bool { conflicts.contains { $0.kind != .overlap } || !repeatedCodes.isEmpty }
}

extension DutyHoursCollection {
    var departedPeople: [Participant] {
        participants.filter { !departure($0).isEmpty }
    }

    var peopleWithNewProjects: [Participant] {
        participants.filter { submission($0)?.additions.isEmpty == false }
    }

    var overLimitPeople: [Participant] {
        participants.filter { submission($0).map(exceedsLimit) == true }
    }

    func matchesRoster(_ person: Participant, term: String) -> Bool {
        if term.isEmpty || person.name.localizedStandardContains(term) ||
            person.employeeID.localizedStandardContains(term) { return true }
        func includes(_ project: Project) -> Bool {
            project.title.localizedStandardContains(term) || project.code.localizedStandardContains(term)
        }
        return profiles?[person.id]?.projects.contains(where: includes) == true ||
            submission(person)?.additions.contains(where: includes) == true
    }
}
