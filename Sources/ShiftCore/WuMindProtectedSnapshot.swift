import Foundation

/// Only an unlocked, confirmed missing file permits first use or legacy migration.
/// Keep data-protection, I/O and decoding failures distinct from that case.
enum WuMindProtectedSnapshot {
    enum Source<Value> {
        case current(Value)
        case legacy(Value)
        case missing
    }

    static func read<Value: Decodable>(
        _ type: Value.Type, at url: URL, available: () -> Bool,
        readData: (URL) throws -> Data = { try Data(contentsOf: $0) }
    ) throws -> Value? {
        guard available() else { throw CocoaError(.fileReadNoPermission) }
        let data: Data
        do {
            data = try readData(url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            guard available() else { throw CocoaError(.fileReadNoPermission) }
            return nil
        }
        let value = try JSONDecoder().decode(type, from: data)
        guard available() else { throw CocoaError(.fileReadNoPermission) }
        return value
    }

    static func startup<Value: Decodable>(
        _ type: Value.Type, settings: URL, legacy: URL, available: () -> Bool,
        readData: (URL) throws -> Data = { try Data(contentsOf: $0) }
    ) throws -> Source<Value> {
        if let current = try read(type, at: settings, available: available, readData: readData) {
            return .current(current)
        }
        if let previous = try read(type, at: legacy, available: available, readData: readData) {
            return .legacy(previous)
        }
        return .missing
    }
}
