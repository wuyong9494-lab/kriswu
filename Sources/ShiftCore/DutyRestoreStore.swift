import Foundation

/// Only an explicit restore switches generations. An upgrade with no restore keeps the
/// original files in place. The active generation is never reused as the staging area.
public struct DutyRestoreStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }
    private var pointer: URL { root.appendingPathComponent("duty-restore-slot") }
    public static let files: Set<String> = [
        "state.json", "records.json", "roster.json", "roster-log.json", "roster-sources.json"
    ]
    private func activeSlot() throws -> String? {
        guard FileManager.default.fileExists(atPath: pointer.path) else { return nil }
        let value = try String(contentsOf: pointer, encoding: .utf8)
        guard value == "a" || value == "b" else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
    private func directory(_ slot: String) -> URL {
        root.appendingPathComponent("duty-restore-" + slot, isDirectory: true)
    }
    public func current() throws -> URL {
        guard let slot = try activeSlot() else { return root }
        let folder = directory(slot)
        guard Self.files.allSatisfy({ FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
        else { throw CocoaError(.fileReadCorruptFile) }
        return folder
    }
    @discardableResult
    public func install(_ files: [String: Data], beforeCommit: () throws -> Void = {}) throws -> URL {
        guard Set(files.keys) == Self.files else { throw CocoaError(.fileWriteUnknown) }
        _ = try current()
        let slot = try activeSlot() == "a" ? "b" : "a"
        let next = directory(slot)
        let manager = FileManager.default
        try manager.createDirectory(at: next, withIntermediateDirectories: true)
        for (name, bytes) in files {
            _ = try JSONSerialization.jsonObject(with: bytes)
            let url = next.appendingPathComponent(name)
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            guard try Data(contentsOf: url) == bytes else { throw CocoaError(.fileWriteUnknown) }
        }
        try beforeCommit()
        try Data(slot.utf8).write(to: pointer, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return next
    }
}
