import Foundation

/// A read-only projection of one calendar year. The date belongs to a workbook
/// column, not the collection's creation date. Never infer a "winning" file.
struct DutyHoursHistorySummary: Sendable {
    struct Month: Identifiable, Sendable {
        enum State: Equatable, Sendable {
            case missing
            case multiple(Int)
            case unsynced
            case snapshot(submitted: Int, people: Int, hundredths: Int)
        }
        let id: String
        let state: State

        init(_ key: String, files: [DutyHoursCollection]) {
            id = key
            if files.isEmpty {
                state = .missing
                return
            }
            if files.count > 1 {
                state = .multiple(files.count)
                return
            }
            guard let task = files.first, let index = task.monthIndex(key),
                  let status = task.status, task.lastSync != nil else {
                state = .unsynced
                return
            }
            var submitted = 0, amount = 0
            for member in status.members where member.accepted {
                submitted += 1
                amount += member.hundredths(index)
            }
            state = .snapshot(submitted: submitted, people: task.participants.count, hundredths: amount)
        }

        /// A submitted zero is a measurement. A blank, unconfirmed or
        /// overlapping month cannot contribute a measurement.
        var reportedHundredths: Int? {
            guard case let .snapshot(submitted, _, value) = state, submitted > 0 else { return nil }
            return value
        }
    }

    // Calendar slots are navigation only. Missing months never contribute to
    // an annual total and must not be confused with a submitted zero.
    let calendar: [Month]
    let months: [Month]
    let reportedMonths: Int
    let reportedHundredths: Int?

    static func currentMonth(at date: Date = Date()) -> String {
        var china = Calendar(identifier: .gregorian)
        china.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 28800)!
        return String(format: "%04d-%02d", china.component(.year, from: date), china.component(.month, from: date))
    }

    static func yearChoices(known: [String], selected: String, today: Date = Date()) -> [String] {
        let now = String(currentMonth(at: today).prefix(4))
        let adjacent = [selected, now].compactMap(Int.init).flatMap { [$0 - 1, $0, $0 + 1] }
        let years = adjacent.filter { (2000...2099).contains($0) }.map { String($0) }
        return Set(known + years).sorted(by: >)
    }

    /// Offer a shortcut only when the newest period has a single sealed
    /// template. A later open period or an ambiguous team requires an
    /// explicit choice in the calendar. Never fabricate a new workbook.
    static func nextImportMonth(in documents: [DutyHoursCollection]) -> String? {
        let history = DutyHoursHistory(documents)
        guard let latest = history.keys.first, latest.count == 7,
              let year = Int(latest.prefix(4)), let month = Int(latest.suffix(2)),
              (2000...2099).contains(year), (1...12).contains(month),
              latest == String(format: "%04d-%02d", year, month),
              year < 2099 || month < 12 else { return nil }
        let candidates = history.tasks(in: latest)
        guard candidates.count == 1, candidates.first?.status?.closed == true else { return nil }
        return String(format: "%04d-%02d", month == 12 ? year + 1 : year, month == 12 ? 1 : month + 1)
    }

    static func allowsImport(months: [DutyHoursWorkbook.Month], requested: String?) -> Bool {
        guard let requested else { return true }
        return months.contains { $0.key == requested }
    }

    init(_ history: DutyHoursHistory, year: String) {
        let months = history.months(in: year).map { Month($0, files: history.tasks(in: $0)) }
        self.months = months
        let snapshots = Dictionary(uniqueKeysWithValues: months.map { ($0.id, $0) })
        calendar = (1...12).map { ordinal in
            let id = year + String(format: "-%02d", ordinal)
            return snapshots[id] ?? Month(id, files: [])
        }
        let amounts = months.compactMap(\.reportedHundredths)
        reportedMonths = amounts.count
        reportedHundredths = amounts.isEmpty ? nil : amounts.reduce(0, +)
    }
}
