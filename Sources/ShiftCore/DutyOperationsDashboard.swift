import Foundation

extension DutyOperations {
    /// Exactly one source for the whole board. No mixing sample rows into a
    /// partial, stale or still-connecting feed. No cached data after revocation.
    enum Dashboard: Equatable, Sendable {
        case preview
        case connecting
        case eventsOnly
        case unavailable
        case active(Snapshot, offline: Bool)

        init(running: Bool, authorized: Bool, failed: Bool, received: Bool, packet: Snapshot?) {
            if !running {
                self = failed ? .unavailable : .preview
            } else if !authorized {
                self = .unavailable
            } else if let packet, packet.version == 2 {
                self = .active(packet, offline: failed)
            } else if failed || packet != nil {
                self = .unavailable
            } else {
                self = received ? .eventsOnly : .connecting
            }
        }

        var simulated: Bool {
            if case .preview = self { return true }
            return false
        }

        var packet: Snapshot? {
            switch self {
            case .preview: return DutyOperations.example
            case let .active(snapshot, _): return snapshot
            default: return nil
            }
        }

        var offline: Bool {
            if case let .active(_, offline) = self { return offline }
            return self == .unavailable
        }

        func asOf(_ now: Date) -> Date {
            simulated ? DutyOperations.example.generatedAt : now
        }

        func total(_ channel: Channel, now: Date) -> Int? {
            guard !offline else { return nil }
            return packet?.total(channel, now: asOf(now))
        }
    }

    /// Frozen training example for the UI only. The version and shift ID
    /// cannot be received from the v2 parser. All times are relative to a
    /// fixed instant and do not move when the device clock changes.
    static let example: Snapshot = {
        let anchor = Date(timeIntervalSince1970: 1_767_240_000)
        func at(_ minutes: Int) -> Date { anchor.addingTimeInterval(Double(minutes * 60)) }
        let passes: [Pass] = [
            Pass(id: "SIM-01", revision: 1, changedAt: at(-150), satellite: "模拟星 A", orbit: "101",
                 station: "示例东站", start: at(-92), end: at(-83)),
            Pass(id: "SIM-02", revision: 1, changedAt: at(-150), satellite: "模拟星 B", orbit: "202",
                 station: "示例南站", start: at(-48), end: at(-36)),
            Pass(id: "SIM-03", revision: 1, changedAt: at(-150), satellite: "模拟星 C", orbit: "303",
                 station: "示例西站", start: at(-5), end: at(6))
        ]
        let alarms: [Alarm] = [
            Alarm(id: "T3", revision: 1, changedAt: at(-2), passID: "SIM-03", code: "电压偏低",
                  level: .warning, state: .active, firstAt: at(-2)),
            Alarm(id: "T2", revision: 2, changedAt: at(-40), passID: "SIM-02", code: "温度越限",
                  level: .warning, state: .recovered, firstAt: at(-45)),
            Alarm(id: "T1", revision: 1, changedAt: at(-87), passID: "SIM-01", code: "遥测帧中断",
                  level: .critical, state: .active, firstAt: at(-87))
        ]
        let attempts: [Uplink] = [
            Uplink(id: "U3", revision: 1, changedAt: at(-1), passID: "SIM-03", batch: "示例批次 C", attempt: 2, status: .sent),
            Uplink(id: "U3-1", revision: 1, changedAt: at(-4), passID: "SIM-03", batch: "示例批次 C", attempt: 1, status: .failed),
            Uplink(id: "U2", revision: 2, changedAt: at(-42), passID: "SIM-02", batch: "示例批次 B", attempt: 1, status: .confirmed),
            Uplink(id: "U1", revision: 2, changedAt: at(-88), passID: "SIM-01", batch: "示例批次 A", attempt: 1, status: .confirmed)
        ]
        let jobs: [Job] = [
            Job(id: "P-12", revision: 1, changedAt: at(-22), passIDs: ["SIM-01", "SIM-02"], stage: "影像拼接",
                reason: "部分输入文件待补齐", state: .active, firstAt: at(-22)),
            Job(id: "P-08", revision: 2, changedAt: at(-27), passIDs: ["SIM-02"], stage: "质检",
                reason: "已重新校验", state: .recovered, firstAt: at(-33))
        ]
        let receipts: [Receipt] = [
            Receipt(id: "R2", revision: 2, changedAt: at(-30), passID: "SIM-02", status: .late,
                    dueAt: at(-32), completeAt: at(-30)),
            Receipt(id: "R1", revision: 2, changedAt: at(-70), passID: "SIM-01", status: .overduePartial,
                    dueAt: at(-70), completeAt: nil)
        ]
        let equipment: [Device] = [
            Device(id: "D1", revision: 1, changedAt: at(-3), deviceID: "SIM-POWER-B", device: "供电柜 B",
                   station: "示例南站", code: "温度越限", level: .warning, state: .active, firstAt: at(-3), passIDs: []),
            Device(id: "D2", revision: 1, changedAt: at(-87), deviceID: "SIM-RX-A", device: "接收机 A",
                   station: "示例东站", code: "信号中断", level: .critical, state: .active, firstAt: at(-87), passIDs: ["SIM-01"])
        ]
        return Snapshot(version: 0, generatedAt: anchor, shiftID: "#local-example", startsAt: at(-210), endsAt: at(510),
                        passes: Source(asOf: anchor, complete: true, rows: passes),
                        telemetry: Source(asOf: anchor, complete: true, rows: alarms),
                        uplinks: Source(asOf: anchor, complete: true, rows: attempts),
                        production: Source(asOf: anchor, complete: true, rows: jobs),
                        returns: Source(asOf: anchor, complete: true, rows: receipts),
                        devices: Source(asOf: anchor, complete: true, rows: equipment))
    }()
}
