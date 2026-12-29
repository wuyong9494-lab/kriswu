import Foundation

/// A read-only projection of one calendar year. The date belongs to a workbook
/// column, not the collection's creation date. Never infer a "winning" file.
struct DutyHoursHistorySummary: Sendable {
    struct Month: Identifiable, Sendable {
        enum State: Equatable, Sendable {
            case multiple(Int)
            case unsynced
            case snapshot(submitted: Int, people: Int, hundredths: Int)
        }
        let id: String
        let state: State

        init(_ key: String, files: [DutyHoursCollection]) {
            id = key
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

    let months: [Month]
    let reportedMonths: Int
    let reportedHundredths: Int?

    init(_ history: DutyHoursHistory, year: String) {
        let months = history.months(in: year).map { Month($0, files: history.tasks(in: $0)) }
        self.months = months
        let amounts = months.compactMap(\.reportedHundredths)
        reportedMonths = amounts.count
        reportedHundredths = amounts.isEmpty ? nil : amounts.reduce(0, +)
    }
}
