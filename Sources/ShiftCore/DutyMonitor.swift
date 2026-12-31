import Foundation

/// Validates the read-only, rolling five-minute telemetry feed. The caller owns
/// authorization and must keep separate ledgers for each account and endpoint.
/// Silence never closes an incident. Only an explicit newer revision may do so.
public enum DutyMonitor {
    public enum Level: String, Codable, Sendable { case warning, critical }
    public enum State: String, Codable, Sendable { case active, recovered }

    public struct Event: Codable, Sendable, Equatable {
        public let id: String
        public let revision: Int
        public let level: Level
        public let state: State
        public let occurredAt: Date
        public let code: String

        public init(id: String, revision: Int, level: Level, state: State, occurredAt: Date, code: String) {
            self.id = id
            self.revision = revision
            self.level = level
            self.state = state
            self.occurredAt = occurredAt
            self.code = code
        }
    }

    public struct Packet: Codable, Sendable, Equatable {
        public let version: Int
        public let generatedAt: Date
        public let events: [Event]

        public init(version: Int, generatedAt: Date, events: [Event]) {
            self.version = version
            self.generatedAt = generatedAt
            self.events = events
        }
    }

    fileprivate struct Observation: Codable, Sendable, Equatable {
        let latest: Event
        /// Nil until the active alert was emitted, and after emitting recovery.
        var notified: Level?
    }

    public struct Ledger: Codable, Sendable, Equatable {
        fileprivate var lastGeneration: Date?
        fileprivate var observed: [String: Observation] = [:]
        fileprivate var notifications: [Date] = []
        public init() {}
    }

    public enum Failure: Error, LocalizedError, Equatable, Sendable {
        case tooLarge, invalidFormat, unsupportedVersion, stale, replay, conflict, capacity
        public var errorDescription: String? {
            switch self {
            case .tooLarge: return "监控响应超出大小或条数限制。"
            case .invalidFormat: return "监控数据格式不正确，请核对接口规范。"
            case .unsupportedVersion: return "监控接口版本不受支持。"
            case .stale: return "监控数据不在有效时间内，请核对服务与设备时间。"
            case .replay: return "收到早于上次更新的监控数据，已保留原记录。"
            case .conflict: return "监控事件编号、版本或时间冲突，请核对来源。"
            case .capacity: return "监控事件数量超出本机处理上限，请检查服务范围。"
            }
        }
    }

    public static let maximumBytes = 65_536
    public static let maximumEvents = 128
    private static let window: TimeInterval = 300
    private static let retention: TimeInterval = 86_400
    private static let maximumIDs = 4_096

    /// Wire dates are ISO 8601 with a mandatory zone. Unknown fields and
    /// provider prose are not accepted as material for a local announcement.
    public static func parse(_ data: Data, now: Date) throws -> Packet {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        guard !data.isEmpty, String(data: data, encoding: .utf8) != nil,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["version", "generatedAt", "events"],
              let rows = root["events"] as? [[String: Any]] else { throw Failure.invalidFormat }
        guard rows.count <= maximumEvents else { throw Failure.tooLarge }
        let fields: Set<String> = ["id", "revision", "level", "state", "occurredAt", "code"]
        guard rows.allSatisfy({ Set($0.keys) == fields }) else { throw Failure.invalidFormat }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { input in
            let raw = try input.singleValueContainer().decode(String.self)
            guard let date = timestamp(raw) else { throw Failure.invalidFormat }
            return date
        }
        guard let packet = try? decoder.decode(Packet.self, from: data) else { throw Failure.invalidFormat }
        _ = try validated(packet, now: now)
        return packet
    }

    /// Updates atomically. Revalidation here covers direct Packet construction and
    /// the time elapsed while a parsed response was queued. Missing IDs stay open.
    public static func consume(_ packet: Packet, ledger: inout Ledger, now: Date) throws -> [Event] {
        let latest = try validated(packet, now: now)
        if let last = ledger.lastGeneration, packet.generatedAt < last { throw Failure.replay }
        var next = ledger
        next.observed = next.observed.filter { now.timeIntervalSince($0.value.latest.occurredAt) < retention }
        next.notifications.removeAll { now.timeIntervalSince($0) >= 60 }
        var changes = [Event]()
        for event in latest {
            let prior = next.observed[event.id]
            if let old = prior?.latest {
                if event.revision < old.revision { continue }
                guard old.id == event.id, old.code == event.code, old.occurredAt <= event.occurredAt,
                      event.revision > old.revision || old == event else { throw Failure.conflict }
                if old == event && ledger.lastGeneration == packet.generatedAt { continue }
            }
            // The server window may have moved past this row while in transit.
            guard now.timeIntervalSince(event.occurredAt) <= window else { continue }
            var notified = prior?.notified
            if event.state == .active && prior?.latest.state == .recovered { notified = nil }
            next.observed[event.id] = Observation(latest: event, notified: notified)
            if event.state == .active ? notified != event.level : notified != nil {
                changes.append(event)
            }
        }
        guard next.observed.count <= maximumIDs else { throw Failure.capacity }
        next.lastGeneration = packet.generatedAt
        // A throttled change can be reconsidered only if the service includes it
        // in another fresh packet. Never drain old queued alarms on an empty poll.
        let limit = min(4, max(0, 8 - next.notifications.count))
        let alerts = Array(changes.sorted(by: priority).prefix(limit))
        for event in alerts {
            next.observed[event.id]?.notified = event.state == .active ? event.level : nil
            next.notifications.append(now)
        }
        ledger = next
        return alerts
    }

    private static func priority(_ left: Event, _ right: Event) -> Bool {
        if left.state != right.state { return left.state == .active }
        if left.level != right.level { return left.level == .critical }
        if left.occurredAt != right.occurredAt { return left.occurredAt > right.occurredAt }
        return left.id < right.id
    }

    private static func validated(_ packet: Packet, now: Date) throws -> [Event] {
        guard packet.version == 1 else { throw Failure.unsupportedVersion }
        guard packet.events.count <= maximumEvents else { throw Failure.tooLarge }
        let age = now.timeIntervalSince(packet.generatedAt)
        guard age.isFinite, (-5...60).contains(age) else { throw Failure.stale }
        var versions: [String: [Int: Event]] = [:]
        for event in packet.events {
            guard (1...2_147_483_647).contains(event.revision),
                  validToken(event.id, maxLength: 64), validToken(event.code, maxLength: 48) else {
                throw Failure.invalidFormat
            }
            let elapsed = packet.generatedAt.timeIntervalSince(event.occurredAt)
            guard elapsed.isFinite, (0...window).contains(elapsed) else { throw Failure.stale }
            if let duplicate = versions[event.id]?[event.revision], duplicate != event { throw Failure.conflict }
            versions[event.id, default: [:]][event.revision] = event
        }
        var newest = [Event]()
        for group in versions.values {
            let ordered = group.values.sorted { $0.revision < $1.revision }
            for (old, new) in zip(ordered, ordered.dropFirst()) {
                guard old.code == new.code, old.occurredAt <= new.occurredAt else { throw Failure.conflict }
            }
            if let event = ordered.last { newest.append(event) }
        }
        return newest
    }

    private static func validToken(_ value: String, maxLength: Int) -> Bool {
        let bytes = value.utf8
        guard (1...maxLength).contains(bytes.count) else { return false }
        for (index, byte) in bytes.enumerated() {
            switch byte {
            case 48...57, 65...90, 97...122: continue
            case 45, 46, 58, 95: if index == 0 { return false }
            default: return false
            }
        }
        return true
    }

    /// YYYY-MM-DDTHH:mm:ss[.1–9 digits](Z|±HH:mm). Check the calendar fields
    /// explicitly so invalid days such as February 30 cannot roll into March.
    private static func timestamp(_ text: String) -> Date? {
        guard (20...35).contains(text.utf8.count) else { return nil }
        let bytes = Array(text.utf8)
        func number(_ start: Int, _ count: Int) -> Int? {
            var value = 0
            for byte in bytes[start..<(start + count)] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard bytes[4] == 45, bytes[7] == 45, bytes[10] == 84, bytes[13] == 58, bytes[16] == 58,
              let year = number(0, 4), year >= 1, let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
              hour < 24, minute < 60, second < 60 else { return nil }
        let zone = bytes.last == 90 ? bytes.count - 1 : bytes.count - 6
        guard zone >= 19 else { return nil }
        var offset = 0
        if bytes.last != 90 {
            guard bytes[zone] == 43 || bytes[zone] == 45, bytes[zone + 3] == 58,
                  let h = number(zone + 1, 2), let m = number(zone + 4, 2), m < 60, h * 60 + m <= 840 else { return nil }
            offset = (h * 60 + m) * (bytes[zone] == 43 ? 60 : -60)
        }
        var fraction = 0.0
        if zone > 19 {
            let count = zone - 20
            guard bytes[19] == 46, (1...9).contains(count), let digits = number(20, count) else { return nil }
            fraction = Double(digits) / pow(10.0, Double(count))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(from: parts), calendar.date(date, matchesComponents: parts) else { return nil }
        return date.addingTimeInterval(fraction - Double(offset))
    }
}
