import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Validation errors raised when verifying an on-demand 3D character/stage resource pack.
public enum DuelOnDemandPackError: Error, Equatable, Sendable {
    case emptyManifest
    case unsafeFilename(String)
    case missingFile(String)
    case byteSizeMismatch(filename: String, expected: Int, actual: Int)
    case sha256Mismatch(filename: String, expected: String, actual: String)
}

/// Signed/pinned manifest describing a downloadable or Apple On-Demand Resources (ODR)
/// 3D fighter/stage asset pack so large GLB/HDR assets can be decoupled from the base IPA
/// without weakening integrity guarantees or breaking bundled fallbacks.
public struct DuelOnDemandPackManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var filename: String
        public var sha256: String
        public var byteSize: Int

        public init(filename: String, sha256: String, byteSize: Int) {
            self.filename = filename
            self.sha256 = sha256.lowercased()
            self.byteSize = byteSize
        }
    }

    public static let defaultODRTag = "duel-3d-heroes-pack"

    public var schemaVersion: Int
    public var packID: String
    public var odrTag: String
    public var version: String
    public var baseDownloadURL: String?
    public var entries: [Entry]

    public init(
        schemaVersion: Int = 1,
        packID: String = defaultODRTag,
        odrTag: String = defaultODRTag,
        version: String,
        baseDownloadURL: String? = nil,
        entries: [Entry]
    ) {
        self.schemaVersion = schemaVersion
        self.packID = packID
        self.odrTag = odrTag
        self.version = version
        self.baseDownloadURL = baseDownloadURL
        self.entries = entries
    }

    public var totalBytes: Int {
        entries.reduce(0) { $0 + max(0, $1.byteSize) }
    }

    /// Rejects path traversal (`..`), nested path separators, hidden dotfiles, or control characters.
    public static func isSafeFilename(_ filename: String) -> Bool {
        guard !filename.isEmpty, filename.count <= 180 else { return false }
        if filename.hasPrefix(".") || filename.contains("..") { return false }
        if filename.contains("/") || filename.contains("\\") || filename.contains("\0") { return false }
        for scalar in filename.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
        }
        return true
    }

    /// Computes lowercase hex SHA-256 digest using CryptoKit on Apple platforms
    /// and a FIPS 180-4 pure-Swift implementation on Linux so `swift test` verifies identical hashes.
    public static func sha256Hex(of data: Data) -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        return PureSwiftSHA256.hex(of: data)
        #endif
    }

    /// Verifies that every entry in the manifest exists in `directoryURL` with exact byte count and SHA-256.
    public func verifyDirectory(at directoryURL: URL) -> Result<Int, DuelOnDemandPackError> {
        guard !entries.isEmpty else { return .failure(.emptyManifest) }
        let fm = FileManager.default
        var verifiedBytes = 0

        for entry in entries {
            guard Self.isSafeFilename(entry.filename) else {
                return .failure(.unsafeFilename(entry.filename))
            }
            let fileURL = directoryURL.appendingPathComponent(entry.filename, isDirectory: false)
            guard fm.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
                return .failure(.missingFile(entry.filename))
            }
            if data.count != entry.byteSize {
                return .failure(.byteSizeMismatch(filename: entry.filename, expected: entry.byteSize, actual: data.count))
            }
            let actualHash = Self.sha256Hex(of: data)
            let expectedHash = entry.sha256.lowercased()
            if actualHash != expectedHash {
                return .failure(.sha256Mismatch(filename: entry.filename, expected: expectedHash, actual: actualHash))
            }
            verifiedBytes += data.count
        }
        return .success(verifiedBytes)
    }

    /// Deterministic lookup order:
    /// 1. Verified cached/on-demand asset directory (`cachedDirectory/<name>.<ext>`)
    /// 2. Bundled fallback (`fallbackURL()`), preserving 100% compatibility when assets ship inside the IPA.
    public static func resolveAssetFile(
        name: String,
        ext: String,
        cachedDirectory: URL?,
        fallbackURL: () -> URL?
    ) -> URL? {
        let filename = ext.isEmpty ? name : "\(name).\(ext)"
        if let dir = cachedDirectory, isSafeFilename(filename) {
            let candidate = dir.appendingPathComponent(filename, isDirectory: false)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return fallbackURL()
    }
}

#if !canImport(CryptoKit)
/// Standard FIPS 180-4 SHA-256 implementation for Linux Swift testing where CryptoKit is unavailable.
private enum PureSwiftSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func hex(of data: Data) -> String {
        var bytes = [UInt8](data)
        let bitLength = UInt64(bytes.count) &* 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }

        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        var w = [UInt32](repeating: 0, count: 64)

        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            for i in 0..<16 {
                let idx = chunkStart + i * 4
                w[i] = (UInt32(bytes[idx]) << 24)
                    | (UInt32(bytes[idx + 1]) << 16)
                    | (UInt32(bytes[idx + 2]) << 8)
                    | UInt32(bytes[idx + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            h5 = h5 &+ f
            h6 = h6 &+ g
            h7 = h7 &+ h
        }

        let words = [h0, h1, h2, h3, h4, h5, h6, h7]
        return words.map { String(format: "%08x", $0) }.joined()
    }

    @inline(__always)
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }
}
#endif
