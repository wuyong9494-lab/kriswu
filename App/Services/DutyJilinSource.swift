import Foundation

private final class OrbitNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Only fixed public catalogs are eligible for network/disk. Never persist
/// private imports, search terms, picks, station coordinates or time ranges.
actor DutyJilinSource {
    typealias Catalog = DutySatelliteCatalog
    typealias Origin = Catalog.Origin
    static let shared = DutyJilinSource()
    private var cache = [Origin: Catalog.Snapshot]()
    private var inFlight = Set<Origin>()

    struct Pause: LocalizedError {
        let status: Int
        let until: Date
        var errorDescription: String? {
            let reason: String
            switch status {
            case 429: reason = "目录请求受限"
            case 500...599: reason = "目录服务暂时故障"
            case 200: reason = "上次没有可更新的根数"
            default: reason = "目录未返回可用数据"
            }
            return reason + "（HTTP \(status)）"
        }
    }

    private func file(_ source: Origin) -> URL? {
        guard let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        switch source {
        case .celesTrak: return folder.appendingPathComponent("DutyJilinGP-v2.csv")
        case .satNOGS: return folder.appendingPathComponent("DutyJilinSatNOGS-v1.tle")
        case .local: return nil
        }
    }

    func stored(_ source: Origin) -> Catalog.Snapshot? {
        if let cached = cache[source] { return cached }
        guard let file = file(source) else { return nil }
        var candidates = [file]
        if source == .celesTrak {
            candidates.append(file.deletingLastPathComponent().appendingPathComponent("DutyJilinPublic-v1.tle"))
        }
        for path in candidates {
            guard let info = try? path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let date = info.contentModificationDate, date <= Date(),
                  let count = info.fileSize, count <= Catalog.maximumBytes,
                  let bytes = try? Data(contentsOf: path),
                  let item = try? Catalog.parse(bytes, publicOnly: true, received: date) else { continue }
            cache[source] = item
            return item
        }
        return nil
    }

    // Retain only previously validated, public files in a bounded, purgeable cache.
    private func archive(_ source: Origin) -> URL? {
        guard let path = file(source) else { return nil }
        return path.deletingLastPathComponent().appendingPathComponent(path.lastPathComponent+"-history",isDirectory:true)
    }
    private func revisions(_ source: Origin) -> [URL] {
        guard let folder = archive(source),
              let files = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) else { return [] }
        return files.filter { $0.pathExtension == "gp" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    private func retainPrevious(_ source: Origin, from file: URL, previous: Catalog.Snapshot?, new: Catalog.Snapshot) {
        guard let previous, let folder = archive(source),
              previous.items.map(\.original) != new.items.map(\.original),
              let size = try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= Catalog.maximumBytes,
              let bytes = try? Data(contentsOf:file),
              let check = try? Catalog.parse(bytes,publicOnly:true,received:previous.received),
              check.items.map(\.original) == previous.items.map(\.original) else { return }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let stamp = Int64(previous.received.timeIntervalSince1970*1000)
            try bytes.write(to:folder.appendingPathComponent("\(stamp).gp"),options:.atomic)
            for url in revisions(source).dropFirst(12) { try? fm.removeItem(at:url) }
        } catch { return }
    }
    func versions(_ source: Origin) -> [DutyJilin.Version] {
        guard let current = stored(source) else { return [] }
        var items = [DutyJilin.Version(snapshot:current)]
        for path in revisions(source).prefix(12) {
            if Task.isCancelled { break }
            guard let millis = Int64(path.deletingPathExtension().lastPathComponent) else { continue }
            let date = Date(timeIntervalSince1970:Double(millis)/1000)
            guard date < current.received, date.timeIntervalSince1970 > 0,
                  let size = try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= Catalog.maximumBytes,
                  let bytes = try? Data(contentsOf:path),
                  let item = try? Catalog.parse(bytes,publicOnly:true,received:date) else { continue }
            items.append(.init(snapshot:item))
        }
        return items
    }

    private func waitTime(_ raw: String?) -> TimeInterval? {
        guard let raw else { return nil }
        if let delay = TimeInterval(raw) { return delay }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: raw)?.timeIntervalSinceNow
    }

    func fetch(_ source: Origin) async throws -> Catalog.Snapshot {
        guard let url = source.url else { throw Catalog.Issue.offline }
        let previous = stored(source)
        if let previous, previous.fresh(at: Date()) { return previous }
        let key = "DutyJilinPause." + source.rawValue
        if let until = UserDefaults.standard.object(forKey: key) as? Date, until > Date() {
            throw Pause(status: UserDefaults.standard.integer(forKey: key + ".status"), until: until)
        }
        guard inFlight.insert(source).inserted else { throw Catalog.Issue.limited }
        defer { inFlight.remove(source) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: OrbitNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue(source == .celesTrak ? "text/csv, text/plain" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("DutyOrbitCatalog/2.0", forHTTPHeaderField: "User-Agent")
        let (stream, raw) = try await session.bytes(for: request)
        guard let http = raw as? HTTPURLResponse, http.url == url else { throw Catalog.Issue.offline }
        // A non-200 must stop this source even across launches. A download
        // counts toward the same two-hour quota even if validation fails.
        let wait = Catalog.backoff(status: http.statusCode, retryAfter: waitTime(http.value(forHTTPHeaderField: "Retry-After")))
        let until = Date().addingTimeInterval(wait)
        func remember() {
            UserDefaults.standard.set(until, forKey: key)
            UserDefaults.standard.set(http.statusCode, forKey: key + ".status")
        }
        guard http.statusCode == 200 else {
            remember()
            throw Pause(status: http.statusCode, until: until)
        }
        guard http.expectedContentLength <= source.responseLimit else { throw Catalog.Issue.oversize }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < source.responseLimit else { throw Catalog.Issue.oversize }
            bytes.append(byte)
        }
        remember()
        let elements = source == .satNOGS ? try Catalog.satNOGSText(bytes) : bytes
        let snapshot = try Catalog.parse(elements, publicOnly: true, received: Date())
        try snapshot.validateUpdate(from: previous)
        try Task.checkCancellation()
        cache[source] = snapshot
        if let file = file(source) {
            retainPrevious(source,from:file,previous:previous,new:snapshot)
            try? elements.write(to:file,options:.atomic)
        }
        return snapshot
    }
}
