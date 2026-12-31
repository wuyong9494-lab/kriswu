import Foundation

/// Cross-device hand-off of the user's own checklist. No roster or shared group
/// text is transferable. An absent item never implies deletion on the receiver.
public enum DutyDeviceTransfer {
    public struct Item: Codable, Hashable, Sendable, Identifiable {
        public let day: DayKey
        public let text: String
        public let done: Bool
        public var id: String { "\(day)|\(text)" }
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        public let version: Int
        public let scope: String
        public let created: Date
        public let items: [Item]
    }

    public struct Change: Identifiable, Equatable, Sendable {
        public let incoming: Item
        public let previous: Bool?
        public var id: String { incoming.id }
    }

    public enum Problem: Error { case account, invalid, outdated, changed, ambiguous }
    public static let group = "本班自建"
    public static func capture(scope: String, tasks: [String: [String]], checks: [String: [String]],
                               now: Date) throws -> Snapshot {
        let today = DayKey(date: now, calendar: .dayMath)
        let start = today.adding(days: -14, calendar: .dayMath)
        var items: [Item] = []
        for date in tasks.keys.sorted() {
            guard let day = DayKey(string: date), day >= start, day <= today, day.description == date else { continue }
            let checked = Set(checks["\(date)|\(group)"] ?? [])
            for text in tasks[date] ?? [] {
                let key = TaskList.stableKey(group: group, item: text)
                items.append(Item(day: day, text: text, done: checked.contains(key)))
            }
        }
        let result = Snapshot(version: 1, scope: scope, created: now, items: items)
        try validate(result, scope: scope, now: now)
        return result
    }

    private static func validate(_ value: Snapshot, scope: String, now: Date) throws {
        guard !scope.isEmpty, value.scope == scope else { throw Problem.account }
        guard value.version == 1, value.items.count <= 1000 else { throw Problem.invalid }
        let today = DayKey(date: now, calendar: .dayMath)
        let first = today.adding(days: -14, calendar: .dayMath)
        guard value.created <= now.addingTimeInterval(300), now.timeIntervalSince(value.created) < 15 * 86400 else {
            throw Problem.outdated
        }
        var keys = Set<String>()
        for item in value.items {
            guard DayKey.isValid(year: item.day.year, month: item.day.month, day: item.day.day),
                  item.text.utf8.count <= 4096, !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw Problem.invalid }
            guard (first...today).contains(item.day) else { throw Problem.outdated }
            guard keys.insert("\(item.day)|" + TaskList.stableKey(group: group, item: item.text)).inserted
            else { throw Problem.ambiguous }
        }
    }

    public static func preview(local: Snapshot, remote: Snapshot, now: Date) throws -> [Change] {
        try validate(local, scope: local.scope, now: now)
        try validate(remote, scope: local.scope, now: now)
        let byID = Dictionary(uniqueKeysWithValues: local.items.map { ($0.id, $0.done) })
        var merged = local.items
        var changes: [Change] = []
        for item in remote.items {
            if byID[item.id] == nil { merged.append(item) }
            if byID[item.id] != item.done { changes.append(Change(incoming: item, previous: byID[item.id])) }
        }
        // Stable check keys ignore spacing and case. Never let a different
        // spelling change the completion flag on an unrelated local task.
        try validate(.init(version: 1, scope: local.scope, created: now, items: merged), scope: local.scope, now: now)
        return changes
    }

    public static func selected(_ ids: Set<String>, reviewed: [Change], local: Snapshot,
                                remote: Snapshot, now: Date) throws -> [Item] {
        let current = try preview(local: local, remote: remote, now: now)
        guard current == reviewed, ids.isSubset(of: Set(current.map(\.id))) else { throw Problem.changed }
        return current.filter { ids.contains($0.id) }.map(\.incoming)
    }
}

#if canImport(CryptoKit)
import CryptoKit

/// Each exported file has a new 256-bit key. The two types cannot be
/// interchanged even if renamed. No credentials in file names or metadata.
public enum DutySealedFile: String, Sendable {
    case checklist = "DutyChecklist.v1"
    case backup = "DutyBackup.v1"
    public var header: Data { Data((rawValue + "\n").utf8) }
    public enum Failure: Error { case invalid, size }

    public func seal(_ payload: Data) throws -> (bytes: Data, code: String) {
        guard !payload.isEmpty, payload.count < 64 * 1024 * 1024 else { throw Failure.size }
        let key = SymmetricKey(size: .bits256)
        guard let sealed = try AES.GCM.seal(payload, using: key, authenticating: header).combined else {
            throw Failure.invalid
        }
        return (header + sealed, key.withUnsafeBytes { Data($0).base64EncodedString() })
    }

    public func open(_ bytes: Data, code: String) throws -> Data {
        guard bytes.starts(with: header), let raw = Data(base64Encoded: code.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw.count == 32, let box = try? AES.GCM.SealedBox(combined: Data(bytes.dropFirst(header.count))),
              let clear = try? AES.GCM.open(box, using: SymmetricKey(data: raw), authenticating: header)
        else { throw Failure.invalid }
        return clear
    }
}
#endif
