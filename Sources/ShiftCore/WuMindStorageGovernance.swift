import Foundation

/// Storage governance shared by every WUMIND / Duty / Duel store.
///
/// iOS Data Storage Guidelines (App Store Review Guideline 2.23): only user-created data that
/// cannot be re-created may be included in iCloud / device backups. Derived indexes, re-downloadable
/// asset packs, re-generable exports and media already safely mirrored to WUMIND cloud storage must
/// be flagged with `isExcludedFromBackup`. Local-only user creations stay backed up.
///
/// Note: `Data.write(options: .atomic)` replaces the inode and therefore drops resource values, so
/// callers re-apply the policy after rewriting a file (directories keep their flag).
public enum WuMindStorageGovernance {

    // MARK: - Backup exclusion

    /// Sets / clears `isExcludedFromBackup` on an existing file or directory.
    /// Returns `true` when the flag was applied. Missing paths are ignored.
    @discardableResult
    public static func setExcludedFromBackup(_ excluded: Bool, at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        #if canImport(Darwin)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        do {
            try target.setResourceValues(values)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// The SQLite database plus every sidecar SQLite may create next to it.
    public static func sqliteFamilyURLs(for databaseURL: URL) -> [URL] {
        let path = databaseURL.path
        return [databaseURL] + ["-wal", "-shm", "-journal"].map { URL(fileURLWithPath: path + $0) }
    }

    /// Derived full-text indexes are fully rebuilt from source records, so never back them up.
    public static func excludeSQLiteFamilyFromBackup(_ databaseURL: URL) {
        for url in sqliteFamilyURLs(for: databaseURL) {
            setExcludedFromBackup(true, at: url)
        }
    }

    /// Generated media is excluded from backup only once a verified cloud copy exists;
    /// local-only, pending or failed uploads remain in the user's backup.
    public static func shouldExcludeWorkAssetFromBackup(syncStateRawValue: String?) -> Bool {
        syncStateRawValue == "synced"
    }

    // MARK: - Reclaimable cache accounting

    /// Total regular-file bytes beneath the given directories (missing directories count as 0).
    public static func reclaimableBytes(in directories: [URL]) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for dir in directories where fm.fileExists(atPath: dir.path) {
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let file as URL in enumerator {
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true {
                    total += Int64(values?.fileSize ?? 0)
                }
            }
        }
        return total
    }

    /// Removes the *contents* of each directory (the directories themselves are kept so
    /// running subsystems never lose their root). Entries modified within `minimumAge`
    /// are preserved to avoid racing in-flight downloads / exports. Returns bytes freed.
    @discardableResult
    public static func purgeContents(
        of directories: [URL],
        minimumAge: TimeInterval = 0,
        now: Date = Date()
    ) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for dir in directories {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: []
            ) else { continue }
            for child in children {
                if minimumAge > 0,
                   let modified = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   now.timeIntervalSince(modified) < minimumAge {
                    continue
                }
                var isDirectory: ObjCBool = false
                _ = fm.fileExists(atPath: child.path, isDirectory: &isDirectory)
                let bytes = isDirectory.boolValue ? reclaimableBytes(in: [child]) : regularFileSize(child)
                if (try? fm.removeItem(at: child)) != nil {
                    freed += bytes
                }
            }
        }
        return freed
    }

    private static func regularFileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else { return 0 }
        return Int64(values?.fileSize ?? 0)
    }

    /// Human readable byte count for settings rows ("12.4 MB").
    public static func formattedBytes(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(max(bytes, 0))
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0 ? "\(Int(value)) B" : String(format: "%.1f", value) + " " + units[index]
    }
}
