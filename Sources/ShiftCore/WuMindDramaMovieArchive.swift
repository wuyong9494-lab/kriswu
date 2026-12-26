import Foundation

/// A private, file-backed copy. The caller owns the finished file until the index commits.
public struct WuMindDramaMovieArchive: Sendable {
    public let url: URL
    public let bytes: Int

    public static func copy(from source: URL, into directory: URL) throws -> Self {
        let manager = FileManager.default
        let name = "movie-" + UUID().uuidString
        let partial = directory.appendingPathComponent("." + name + ".part")
        let destination = directory.appendingPathComponent(name + ".mp4")
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { try? manager.removeItem(at: partial) }
        try manager.copyItem(at: source, to: partial)
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: partial.path)
        #endif
        guard try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
            throw CocoaError(.fileWriteUnknown)
        }
        try manager.moveItem(at: partial, to: destination)
        return Self(url: destination, bytes: size)
    }
}
