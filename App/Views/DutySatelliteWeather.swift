import SwiftUI
import ImageIO

private final class WeatherNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One in-memory frame across views. A request is made only on an explicit call to load().
private actor SatelliteWeatherSource {
    static let shared = SatelliteWeatherSource()
    private typealias Frame = DutySatelliteWeatherData
    private var lastRequest: Date?
    private var pending: Task<Frame, Error>?
    private var cached: Frame?
    private var lastIssue = Frame.Issue.limited

    func latest() async throws -> DutySatelliteWeatherData {
        try Task.checkCancellation()
        if let pending { return try await pending.value }
        let now = Date()
        if let lastRequest, (0..<Frame.refreshInterval).contains(now.timeIntervalSince(lastRequest)) {
            guard let cached else { throw lastIssue }
            guard Frame.usable(cached.observed, at: now) else { throw Frame.Issue.stale }
            return cached
        }
        lastRequest = now
        lastIssue = .limited
        cached = nil
        // Share one bounded public download across scene changes. A view disappearing
        // should not consume the hourly request without filling the in-memory cache.
        let request = Task { try await fetch() }
        pending = request
        defer { pending = nil }
        do {
            let frame = try await request.value
            cached = frame
            return frame
        } catch {
            lastIssue = error as? Frame.Issue ?? .offline
            throw error
        }
    }

    private func fetch() async throws -> Frame {
        guard let url = URL(string: Frame.mapURL) else { throw Frame.Issue.offline }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: WeatherNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("image/png", forHTTPHeaderField: "Accept")
        request.setValue("DutySatelliteWeather/1.0", forHTTPHeaderField: "User-Agent")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Frame.Issue.offline }
        if http.statusCode == 429 { throw Frame.Issue.limited }
        guard http.statusCode == 200 else { throw Frame.Issue.offline }
        guard http.mimeType == "image/png", http.expectedContentLength <= Frame.maximumBytes else {
            throw Frame.Issue.image
        }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < Frame.maximumBytes else { throw Frame.Issue.image }
            bytes.append(byte)
        }
        try Task.checkCancellation()
        return try Frame(png: bytes, warning: http.value(forHTTPHeaderField: "Warning"), now: Date())
    }
}

@MainActor
final class DutySatelliteWeather: ObservableObject {
    static let attribution = "NOAA/NESDIS GMGSI · nowCOAST"
    @Published private(set) var image: UIImage?
    @Published private(set) var observed: Date?
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    private typealias Frame = DutySatelliteWeatherData
    private var expiry: Task<Void, Never>?

    deinit { expiry?.cancel() }

    func load() async {
        if let observed, !Frame.usable(observed, at: Date()) { clear(.stale) }
        loading = true
        defer { loading = false }
        do {
            let frame = try await SatelliteWeatherSource.shared.latest()
            try Task.checkCancellation()
            guard frame.observed != observed || image == nil else { return }
            let decoded = try Self.decode(frame.png)
            guard Frame.usable(frame.observed, at: Date()) else { throw Frame.Issue.stale }
            error = nil
            observed = frame.observed
            image = decoded
            expire(at: frame.observed)
        } catch {
            guard !Task.isCancelled else { return }
            clear(error as? Frame.Issue ?? .offline)
        }
    }

    private func clear(_ issue: Frame.Issue) {
        expiry?.cancel()
        image = nil
        observed = nil
        error = issue.rawValue
    }

    /// Keep expiry independent of view refreshes and the simulation's playback speed.
    private func expire(at stamp: Date) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            while !Task.isCancelled {
                let now = Date()
                guard Frame.usable(stamp, at: now) else {
                    if self?.observed == stamp { self?.clear(.stale) }
                    return
                }
                let seconds = min(60, Frame.maximumAge - now.timeIntervalSince(stamp))
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }

    /// Preserve the native alpha mask including polar gaps. A WMS server may send
    /// a valid but entirely blank PNG when it has no imagery for the requested layer.
    private static func decode(_ png: Data) throws -> UIImage {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let original = CGImageSourceCreateImageAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              original.width == Frame.width, original.height == Frame.height else { throw Frame.Issue.image }

        let width = 64, height = 32
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let preview = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: rgba) else {
            throw Frame.Issue.image
        }
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        preview.clear(bounds)
        preview.draw(original, in: bounds)
        guard let data = preview.data?.assumingMemoryBound(to: UInt8.self) else { throw Frame.Issue.image }
        var samples = 0, darkest = 255, brightest = 0
        for i in stride(from: 0, to: width * height * 4, by: 4) where data[i + 3] > 200 {
            samples += 1
            darkest = min(darkest, Int(data[i]))
            brightest = max(brightest, Int(data[i]))
        }
        guard samples >= 32, brightest > darkest else { throw Frame.Issue.image }
        return UIImage(cgImage: original)
    }
}
