import Foundation

/// A v2 response is a collection of independently dated, authorized shift snapshots.
/// No values in this model come from operator files, orbit forecasts or the roster.
enum DutyOperations {
    typealias Failure = DutyMonitor.Failure

    enum Channel: String, CaseIterable, Sendable {
        case telemetry, production, uplinks, returns, devices
        var name: String {
            switch self {
            case .telemetry: return "遥测异常"
            case .production: return "生产异常"
            case .uplinks: return "上注异常"
            case .returns: return "回传异常"
            case .devices: return "设备异常"
            }
        }
    }

    protocol Row: Decodable, Identifiable, Equatable, Sendable where ID == String {
        var revision: Int { get }
        var changedAt: Date { get }
        var valid: Bool { get }
        var links: [String] { get }
        var requiresAttention: Bool { get }
        var alertState: DutyMonitor.State? { get }
        var level: DutyMonitor.Level { get }
    }

    struct Source<T: Row>: Decodable, Equatable, Sendable {
        let asOf: Date
        let complete: Bool
        let rows: [T]

        func current(_ now: Date) -> Bool {
            complete && (-5...120).contains(now.timeIntervalSince(asOf))
        }
    }

    struct Pass: Row {
        let id: String
        let revision: Int
        let changedAt: Date
        let satellite, orbit, station: String
        let start, end: Date
        var valid: Bool { start < end && [satellite, orbit, station].allSatisfy(label) }
        var links: [String] { [id] }
        var requiresAttention: Bool { false }
        var alertState: DutyMonitor.State? { nil }
    }

    struct Alarm: Row {
        let id: String
        let revision: Int
        let changedAt: Date
        let passID: String
        let code: String
        let level: DutyMonitor.Level
        let state: DutyMonitor.State
        let firstAt: Date
        var valid: Bool { label(code) && firstAt <= changedAt }
        var links: [String] { [passID] }
        var requiresAttention: Bool { state == .active }
        var alertState: DutyMonitor.State? { state }
    }

    struct Uplink: Row {
        enum Status: String, Decodable, Sendable {
            case notRequired, pending, running, sent, confirmed, failed, unknown
        }
        let id: String
        let revision: Int
        let changedAt: Date
        let passID, batch: String
        let attempt: Int
        let status: Status
        var valid: Bool { label(batch) && (1...9999).contains(attempt) }
        var links: [String] { [passID] }
        var unconfirmed: Bool { status == .unknown || status == .sent }
        var requiresAttention: Bool { status == .failed || unconfirmed }
        var alertState: DutyMonitor.State? {
            switch status {
            case .failed: return .active
            case .confirmed: return .recovered
            default: return nil
            }
        }
    }

    struct Job: Row {
        let id: String
        let revision: Int
        let changedAt: Date
        let passIDs: [String]
        let stage, reason: String
        let state: DutyMonitor.State
        let firstAt: Date
        var valid: Bool {
            firstAt <= changedAt && label(stage) && label(reason) &&
            passIDs.count <= 128 && Set(passIDs).count == passIDs.count
        }
        var links: [String] { passIDs }
        var requiresAttention: Bool { state == .active }
        var alertState: DutyMonitor.State? { state }
    }

    struct Receipt: Row {
        enum Status: String, Decodable, Sendable {
            case pending, partial, overdue, overduePartial, complete, late, unknown
        }
        let id: String
        let revision: Int
        let changedAt: Date
        let passID: String
        let status: Status
        let dueAt, completeAt: Date?
        var valid: Bool {
            switch status {
            case .complete, .late:
                guard let done = completeAt, done <= changedAt else { return false }
                return dueAt.map { (done > $0) == (status == .late) } ?? true
            case .overdue, .overduePartial:
                return completeAt == nil && (dueAt.map { $0 <= changedAt } ?? true)
            default: return completeAt == nil
            }
        }
        var links: [String] { [passID] }
        var overdue: Bool { status == .overdue || status == .overduePartial }
        var requiresAttention: Bool { overdue || status == .unknown }
        var alertState: DutyMonitor.State? {
            if overdue { return .active }
            return status == .late || status == .complete ? .recovered : nil
        }
        // Display only the delay attested by the source. A local clock cannot
        // promote a pending or partial return into an overdue one.
        func delay(asOf: Date) -> TimeInterval? {
            guard let dueAt, overdue || status == .late else { return nil }
            return max(0, (completeAt ?? asOf).timeIntervalSince(dueAt))
        }
    }

    /// A device may have multiple simultaneous incidents. `id` identifies the
    /// incident, `deviceID` identifies the equipment. Never join by a label.
    struct Device: Row {
        let id: String
        let revision: Int
        let changedAt: Date
        let deviceID, device, station, code: String
        let level: DutyMonitor.Level
        let state: DutyMonitor.State
        let firstAt: Date
        let passIDs: [String]
        var valid: Bool {
            token(deviceID) && [device, station, code].allSatisfy(label) &&
            firstAt <= changedAt && passIDs.count <= 128 && Set(passIDs).count == passIDs.count
        }
        var links: [String] { passIDs }
        var requiresAttention: Bool { state == .active }
        var alertState: DutyMonitor.State? { state }
    }

    struct Snapshot: Decodable, Equatable, Sendable {
        let version: Int
        let generatedAt: Date
        let shiftID: String
        let startsAt, endsAt: Date
        var passes: Source<Pass>?
        var telemetry: Source<Alarm>?
        var uplinks: Source<Uplink>?
        var production: Source<Job>?
        var returns: Source<Receipt>?
        var devices: Source<Device>?

        /// Supplementary status only. Present this alongside a non-nil
        /// total(.uplinks, now:) so missing/expired data is never shown as zero.
        var unconfirmedUplinkCount: Int {
            uplinks?.rows.filter(\.unconfirmed).count ?? 0
        }

        var channels: [Channel] { Channel.allCases.filter { stamp($0) != nil } }

        func stamp(_ channel: Channel) -> Date? {
            switch channel {
            case .telemetry: return telemetry?.asOf
            case .uplinks: return uplinks?.asOf
            case .production: return production?.asOf
            case .returns: return returns?.asOf
            case .devices: return devices?.asOf
            }
        }

        func current(_ channel: Channel, now: Date) -> Bool {
            guard now < endsAt && now >= startsAt else { return false }
            switch channel {
            case .telemetry: return telemetry?.current(now) == true
            case .uplinks: return uplinks?.current(now) == true
            case .production: return production?.current(now) == true
            case .returns: return returns?.current(now) == true
            case .devices: return devices?.current(now) == true
            }
        }

        func total(_ channel: Channel, now: Date) -> Int? {
            guard current(channel, now: now) else { return nil }
            switch channel {
            case .telemetry: return telemetry?.rows.filter(\.requiresAttention).count
            case .uplinks: return uplinks?.rows.filter { $0.status == .failed }.count
            case .production: return production?.rows.filter(\.requiresAttention).count
            case .returns:
                guard let returns, !returns.rows.contains(where: { $0.status == .unknown }) else { return nil }
                return Set(returns.rows.filter(\.overdue).map(\.passID)).count
            case .devices:
                guard let devices else { return nil }
                return Set(devices.rows.filter(\.requiresAttention).map(\.deviceID)).count
            }
        }

        func rows(_ channel: Channel) -> [any Row] {
            switch channel {
            case .telemetry: return telemetry?.rows ?? []
            case .uplinks: return uplinks?.rows ?? []
            case .production: return production?.rows ?? []
            case .returns: return returns?.rows ?? []
            case .devices: return devices?.rows ?? []
            }
        }

        /// Unknown pass references remain visible once, even for partial or
        /// unavailable pass feeds. No name/date joins. Jobs count only once.
        func unlinked(_ channel: Channel) -> [any Row] {
            let known = Set(passes?.rows.map(\.id) ?? [])
            return rows(channel).filter { $0.links.isEmpty || !Set($0.links).isSubset(of: known) }
        }

        func orderedPasses(channel: Channel?, pending: Bool) -> [Pass] {
            let channels = channel.map { [$0] } ?? self.channels
            var affected = Set<String>(), known = Set<String>()
            for item in channels {
                for row in rows(item) {
                    known.formUnion(row.links)
                    if row.requiresAttention { affected.formUnion(row.links) }
                }
            }
            let matching = (passes?.rows ?? []).filter {
                pending ? affected.contains($0.id) : (channel == nil || known.contains($0.id))
            }
            return matching.sorted { a, b in
                if affected.contains(a.id) != affected.contains(b.id) { return affected.contains(a.id) }
                if a.start != b.start { return a.start < b.start }
                return a.id < b.id
            }
        }
    }

    private static func label(_ text: String) -> Bool {
        // Short, redacted platform labels only. No URLs, free-form messages,
        // control characters, invisible text or directional overrides.
        (1...48).contains(text.utf8.count) && !text.trimmingCharacters(in: .whitespaces).isEmpty &&
        text.unicodeScalars.allSatisfy { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (scalar.isASCII &&
                (CharacterSet.alphanumerics.contains(scalar) || " ._()-".unicodeScalars.contains(scalar)))
        }
    }

    private static func token(_ text: String) -> Bool {
        DutyMonitor.validToken(text, maxLength: 48)
    }

    /// Same revision with distinct contents is a protocol error. Never infer a
    /// resolution from a missing record, even if the server reports completeness.
    private static func reconcile<T>(_ next: Source<T>?, _ old: Source<T>?, at date: Date,
                                     entity: (T) -> String = { $0.id }) throws -> Source<T>? {
        guard let next else { return nil }
        guard next.asOf <= date, next.rows.count <= 512 else { throw Failure.invalidFormat }
        let byID = Dictionary(grouping: next.rows, by: \.id)
        var latest: [String: T] = [:]
        for (id, records) in byID {
            guard token(id) else { throw Failure.invalidFormat }
            var prior: T?
            for row in records.sorted(by: { $0.revision < $1.revision }) {
                guard row.valid, row.links.allSatisfy(token), (1...2_147_483_647).contains(row.revision),
                      row.changedAt <= next.asOf else { throw Failure.invalidFormat }
                if let prior {
                    guard entity(row) == entity(prior),
                          row.changedAt >= prior.changedAt,
                          row.revision != prior.revision || row == prior else { throw Failure.conflict }
                }
                prior = row
            }
            latest[id] = prior
        }
        var complete = next.complete
        if let old {
            if next.asOf < old.asOf { return Source(asOf: old.asOf, complete: false, rows: old.rows) }
            for previous in old.rows {
                guard let updated = latest[previous.id], updated.revision >= previous.revision else {
                    complete = false
                    latest[previous.id] = previous
                    continue
                }
                guard entity(updated) == entity(previous),
                      updated.changedAt >= previous.changedAt,
                      previous.revision != updated.revision || previous == updated else { throw Failure.conflict }
            }
        }
        guard latest.count <= 512 else { throw Failure.capacity }
        let sorted = latest.values.sorted { a, b in
            a.changedAt == b.changedAt ? a.id < b.id : a.changedAt > b.changedAt
        }
        return Source(asOf: next.asOf, complete: complete, rows: sorted)
    }

    static func parse(_ data: Data, now: Date, previous: Snapshot? = nil) throws -> Snapshot {
        guard data.count <= DutyMonitor.maximumBytes else { throw Failure.tooLarge }
        guard String(data: data, encoding: .utf8) != nil,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.invalidFormat }
        let columns: [String: Set<String>] = [
            "passes": ["satellite","orbit","station","start","end"],
            "telemetry": ["passID","code","level","state","firstAt"],
            "uplinks": ["passID","batch","attempt","status"],
            "production": ["passIDs","stage","reason","state","firstAt"],
            "returns": ["passID","status","dueAt","completeAt"],
            "devices": ["deviceID","device","station","code","level","state","firstAt","passIDs"]
        ]
        guard Set(root.keys).isSubset(of: Set(columns.keys).union(["version","generatedAt","shiftID","startsAt","endsAt"]))
        else { throw Failure.invalidFormat }
        for (key, fields) in columns {
            guard let value = root[key], !(value is NSNull) else { continue }
            guard let source = value as? [String: Any], Set(source.keys) == ["asOf","complete","rows"],
                  let rows = source["rows"] as? [[String: Any]], rows.count <= 512 else { throw Failure.invalidFormat }
            let allowed = fields.union(["id","revision","changedAt"])
            guard rows.allSatisfy({ Set($0.keys).isSubset(of: allowed) }) else { throw Failure.invalidFormat }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { input in
            let value = try input.singleValueContainer().decode(String.self)
            guard let time = DutyMonitor.timestamp(value) else { throw Failure.invalidFormat }
            return time
        }
        guard var packet = try? decoder.decode(Snapshot.self, from: data),
              token(packet.shiftID), !packet.channels.isEmpty else { throw Failure.invalidFormat }
        guard packet.version == 2 else { throw Failure.unsupportedVersion }
        guard (-5...60).contains(now.timeIntervalSince(packet.generatedAt)),
              packet.startsAt <= packet.generatedAt, packet.generatedAt < packet.endsAt,
              packet.endsAt.timeIntervalSince(packet.startsAt) <= 172_800 else { throw Failure.stale }
        if let previous {
            guard packet.generatedAt >= previous.generatedAt else { throw Failure.replay }
            if packet.shiftID == previous.shiftID {
                guard packet.startsAt == previous.startsAt, packet.endsAt == previous.endsAt else { throw Failure.conflict }
            } else if packet.startsAt < previous.endsAt { throw Failure.conflict }
        }
        let old = packet.shiftID == previous?.shiftID ? previous : nil
        let time = packet.generatedAt
        packet.passes = try reconcile(packet.passes, old?.passes, at: time)
        packet.telemetry = try reconcile(packet.telemetry, old?.telemetry, at: time)
        packet.uplinks = try reconcile(packet.uplinks, old?.uplinks, at: time)
        packet.production = try reconcile(packet.production, old?.production, at: time)
        packet.returns = try reconcile(packet.returns, old?.returns, at: time)
        packet.devices = try reconcile(packet.devices, old?.devices, at: time, entity: { $0.deviceID })
        return packet
    }
}

extension DutyOperations.Row {
    var level: DutyMonitor.Level { .warning }
}

extension DutyOperations.Snapshot {
    /// Translate authorized, fresh changes into anonymous v1 alert categories.
    /// Operator annotations, satellite labels and server reasons are never spoken.
    func announcements(now: Date, ledger: inout DutyMonitor.Ledger) throws -> String? {
        guard version == 2 else { return nil }
        var changes: [DutyMonitor.Event] = []
        for channel in channels where current(channel, now: now) {
            for item in rows(channel) {
                guard let state = item.alertState,
                      (0...300).contains(generatedAt.timeIntervalSince(item.changedAt)) else { continue }
                changes.append(.init(id: channel.rawValue + "." + item.id, revision: item.revision,
                                     level: item.level, state: state, occurredAt: item.changedAt, code: channel.rawValue))
            }
        }
        changes.sort {
            if $0.state != $1.state { return $0.state == .active }
            if $0.level != $1.level { return $0.level == .critical }
            if $0.occurredAt != $1.occurredAt { return $0.occurredAt > $1.occurredAt }
            return $0.id < $1.id
        }
        let packet = DutyMonitor.Packet(version: 1, generatedAt: generatedAt,
                                        events: Array(changes.prefix(DutyMonitor.maximumEvents)))
        let alerts = try DutyMonitor.consume(packet, ledger: &ledger, now: now)
        var lines: [String] = []
        for channel in channels {
            let open = alerts.filter { $0.code == channel.rawValue && $0.state == .active }
            if channel == .telemetry {
                let urgent = open.filter { $0.level == .critical }.count
                if urgent > 0 { lines.append("紧急遥测异常 \(urgent) 条") }
                if open.count > urgent { lines.append("遥测异常 \(open.count - urgent) 条") }
            } else if channel == .devices, let devices, !open.isEmpty {
                let ids = Set(open.map(\.id))
                let affected = Set(devices.rows.filter {
                    ids.contains(channel.rawValue + "." + $0.id)
                }.map(\.deviceID))
                let urgent = Set(devices.rows.filter {
                    $0.requiresAttention && $0.level == .critical && affected.contains($0.deviceID)
                }.map(\.deviceID)).count
                if urgent > 0 { lines.append("紧急设备异常 \(urgent) 台") }
                if affected.count > urgent { lines.append("设备异常 \(affected.count - urgent) 台") }
            } else if !open.isEmpty {
                let kind = channel == .uplinks ? "上注失败" : channel.name
                lines.append("\(kind) \(open.count) 条")
            }
        }
        let closed = alerts.filter { $0.state == .recovered }.count
        if closed > 0 { lines.append("已恢复 \(closed) 条") }
        return lines.isEmpty ? nil : lines.joined(separator: "，") + "。请核对监控平台。"
    }
}
