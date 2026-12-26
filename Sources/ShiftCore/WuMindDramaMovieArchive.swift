import Foundation

/// A private, file-backed copy. The caller owns the finished file until the index commits.
public struct WuMindDramaMovieArchive: Sendable {
    public let url: URL
    public let bytes: Int

    // AVFoundation may finish or replace an export at a previously inspected URL.
    // URL resource values can still describe the old file on Apple platforms.
    private static func currentSize(of url: URL, using manager: FileManager) throws -> Int {
        guard url.isFileURL, !url.hasDirectoryPath else { throw CocoaError(.fileReadCorruptFile) }
        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return size.intValue
    }

    public static func copy(from source: URL, into directory: URL) throws -> Self {
        let manager = FileManager.default
        guard directory.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let name = "movie-" + UUID().uuidString
        let partial = directory.appendingPathComponent("." + name + ".part")
        let destination = directory.appendingPathComponent(name + ".mp4")
        let size = try currentSize(of: source, using: manager)
        defer { try? manager.removeItem(at: partial) }
        try manager.copyItem(at: source, to: partial)
        guard try currentSize(of: partial, using: manager) == size,
              try currentSize(of: source, using: manager) == size else {
            throw CocoaError(.fileWriteUnknown)
        }
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: partial.path)
        #endif
        try manager.moveItem(at: partial, to: destination)
        return Self(url: destination, bytes: size)
    }
}
