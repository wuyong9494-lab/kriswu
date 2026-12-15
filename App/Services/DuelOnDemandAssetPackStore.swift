import Foundation

/// Thread-safe storage + Apple On-Demand Resources (ODR) / verified cached pack manager
/// for the 3D Shadow Arena fighter, weapon, prop, HDR, and Sanctuary stage assets.
///
/// Lookup priority:
/// 1. Verified SHA-256 cached pack under `Application Support/DuelCharactersPack/active`
/// 2. Bundled `DuelCharacters/` (or bundle root) fallback, ensuring zero regressions for
///    offline builds and existing CI suites while enabling IPA size reduction via ODR or CDN packs.
@MainActor
final class DuelOnDemandAssetPackStore: ObservableObject {
    enum PackState: Equatable {
        case bundledReady
        case cachedPackReady(version: String)
        case downloading(progress: Double)
        case failed(String)
    }

    static let shared = DuelOnDemandAssetPackStore()

    @Published private(set) var state: PackState = .bundledReady
    @Published private(set) var activeManifest: DuelOnDemandPackManifest?

    private final class ODRRequestHandle: @unchecked Sendable {
        let request: NSBundleResourceRequest
        init(tag: String) {
            let req = NSBundleResourceRequest(tags: [tag])
            req.loadingPriority = NSBundleResourceRequestLoadingPriorityUrgent
            self.request = req
        }
        func endAccess() {
            request.endAccessingResources()
        }
    }

    private var odrHandle: ODRRequestHandle?

    private final class VerifiedDirectoryBox: @unchecked Sendable {
        private let lock = NSLock()
        private var activeDirectory: URL?

        func get() -> URL? {
            lock.lock()
            defer { lock.unlock() }
            return activeDirectory
        }

        func set(_ url: URL?) {
            lock.lock()
            defer { lock.unlock() }
            activeDirectory = url
        }
    }

    private nonisolated static let verifiedBox = VerifiedDirectoryBox()

    private static var packRootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DuelCharactersPack", isDirectory: true)
    }

    static var activeCachedDirectory: URL {
        packRootDirectory.appendingPathComponent("active", isDirectory: true)
    }

    private static var manifestFileURL: URL {
        packRootDirectory.appendingPathComponent("manifest.json", isDirectory: false)
    }

    private static func setExcludedFromBackup(_ excluded: Bool, at url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        try? mutable.setResourceValues(values)
    }

    private init() {
        restoreVerifiedCachedPackIfPresent()
        Self.setExcludedFromBackup(true, at: Self.packRootDirectory)
    }

    /// Thread-safe asset resolution usable from background GLB loader tasks and digest hashing.
    nonisolated static func resolveAssetURL(
        name: String,
        ext: String,
        bundle: Bundle = .main
    ) -> URL? {
        let cachedDir = (bundle == .main) ? verifiedBox.get() : nil
        return DuelOnDemandPackManifest.resolveAssetFile(
            name: name,
            ext: ext,
            cachedDirectory: cachedDir,
            fallbackURL: {
                bundle.url(forResource: name, withExtension: ext, subdirectory: "DuelCharacters")
                    ?? bundle.url(forResource: name, withExtension: ext)
            }
        )
    }

    /// Verifies any previously installed cached pack on disk; falls back gracefully to bundled resources if absent or damaged.
    func restoreVerifiedCachedPackIfPresent() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.manifestFileURL.path),
              let data = try? Data(contentsOf: Self.manifestFileURL),
              let manifest = try? JSONDecoder().decode(DuelOnDemandPackManifest.self, from: data) else {
            Self.verifiedBox.set(nil)
            activeManifest = nil
            state = .bundledReady
            return
        }
        switch manifest.verifyDirectory(at: Self.activeCachedDirectory) {
        case .success:
            Self.verifiedBox.set(Self.activeCachedDirectory)
            activeManifest = manifest
            state = .cachedPackReady(version: manifest.version)
        case .failure:
            Self.verifiedBox.set(nil)
            activeManifest = nil
            state = .bundledReady
        }
    }

    private nonisolated static func acquireODRHandle(tag: String) async throws -> ODRRequestHandle {
        let handle = ODRRequestHandle(tag: tag)
        let alreadyAvailable: Bool = await withCheckedContinuation { continuation in
            handle.request.conditionallyBeginAccessingResources { available in
                continuation.resume(returning: available)
            }
        }
        if alreadyAvailable {
            return handle
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            handle.request.beginAccessingResources { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        return handle
    }

    /// Ensures the Apple On-Demand Resources (ODR) tag is resident when assets are delivered via ODR.
    /// When the pack is already bundled locally, returns `true` immediately without network traffic.
    @discardableResult
    func ensureOnDemandResourcesAvailable(tag: String = DuelOnDemandPackManifest.defaultODRTag) async -> Bool {
        if Bundle.main.url(forResource: "DuelChar_wuYong", withExtension: "glb", subdirectory: "DuelCharacters") != nil
            || Self.verifiedBox.get() != nil {
            return true
        }
        state = .downloading(progress: 0.05)
        do {
            let handle = try await Self.acquireODRHandle(tag: tag)
            odrHandle = handle
            state = .bundledReady
            await DuelShadowArenaResourceDigest.invalidateCache()
            return true
        } catch {
            state = .failed("3D 格斗资源包下载失败：\(error.localizedDescription)")
            return false
        }
    }

    /// Verifies a staged download directory against a pinned SHA-256 manifest and atomically activates it.
    func installVerifiedPack(
        from stagingDirectory: URL,
        manifest: DuelOnDemandPackManifest
    ) throws {
        switch manifest.verifyDirectory(at: stagingDirectory) {
        case .success:
            break
        case .failure(let error):
            state = .failed("资源包校验失败：\(error)")
            throw error
        }

        let fm = FileManager.default
        try fm.createDirectory(at: Self.packRootDirectory, withIntermediateDirectories: true)
        // Re-downloadable On-Demand pack: never inflate the user's iCloud backup (Guideline 2.23).
        Self.setExcludedFromBackup(true, at: Self.packRootDirectory)
        let activeDir = Self.activeCachedDirectory
        let backupDir = Self.packRootDirectory.appendingPathComponent("active_prev_\(UUID().uuidString)", isDirectory: true)
        var movedBackup = false

        if fm.fileExists(atPath: activeDir.path) {
            try fm.moveItem(at: activeDir, to: backupDir)
            movedBackup = true
        }
        do {
            try fm.copyItem(at: stagingDirectory, to: activeDir)
            let encoded = try JSONEncoder().encode(manifest)
            try encoded.write(to: Self.manifestFileURL, options: .atomic)
            if movedBackup {
                try? fm.removeItem(at: backupDir)
            }
            Self.verifiedBox.set(activeDir)
            activeManifest = manifest
            state = .cachedPackReady(version: manifest.version)
            Task { await DuelShadowArenaResourceDigest.invalidateCache() }
        } catch {
            if movedBackup {
                try? fm.removeItem(at: activeDir)
                try? fm.moveItem(at: backupDir, to: activeDir)
            }
            state = .failed("资源包安装失败：\(error.localizedDescription)")
            throw error
        }
    }

    /// Removes downloaded cached pack files to reclaim device storage (falls back to bundled assets if present).
    func purgeCachedPack() {
        let fm = FileManager.default
        Self.verifiedBox.set(nil)
        activeManifest = nil
        try? fm.removeItem(at: Self.activeCachedDirectory)
        try? fm.removeItem(at: Self.manifestFileURL)
        odrHandle?.endAccess()
        odrHandle = nil
        state = .bundledReady
        Task { await DuelShadowArenaResourceDigest.invalidateCache() }
    }
}
