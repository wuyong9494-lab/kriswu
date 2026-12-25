import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Pure-Swift SHA-256 / HMAC-SHA256 & Kling HS256 JWT Signer

/// Pure-Swift RFC 2104 HMAC-SHA256 and HS256 JWT signer for official Kling Open Platform API authentication.
/// Zero external dependencies; identical behavior across Linux CI and iOS/macOS.
public enum WuMindJWTAuth {
    private static let sha256K: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public static func sha256(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        let bitLength = UInt64(bytes.count) &* 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLength >> shift) & 0xff))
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
                let j = chunkStart + i * 4
                w[i] = (UInt32(bytes[j]) << 24)
                    | (UInt32(bytes[j + 1]) << 16)
                    | (UInt32(bytes[j + 2]) << 8)
                    | UInt32(bytes[j + 3])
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
                let temp1 = h &+ s1 &+ ch &+ sha256K[i] &+ w[i]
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

            h0 = h0 &+ a; h1 = h1 &+ b; h2 = h2 &+ c; h3 = h3 &+ d
            h4 = h4 &+ e; h5 = h5 &+ f; h6 = h6 &+ g; h7 = h7 &+ h
        }

        var out = Data(capacity: 32)
        for v in [h0, h1, h2, h3, h4, h5, h6, h7] {
            out.append(UInt8((v >> 24) & 0xff))
            out.append(UInt8((v >> 16) & 0xff))
            out.append(UInt8((v >> 8) & 0xff))
            out.append(UInt8(v & 0xff))
        }
        return out
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let blockSize = 64
        var normalizedKey = key.count > blockSize ? [UInt8](sha256(key)) : [UInt8](key)
        if normalizedKey.count < blockSize {
            normalizedKey.append(contentsOf: repeatElement(0x00, count: blockSize - normalizedKey.count))
        }
        var oKeyPad = Data(capacity: blockSize + 32)
        var iKeyPad = Data(capacity: blockSize + message.count)
        for b in normalizedKey {
            oKeyPad.append(b ^ 0x5c)
            iKeyPad.append(b ^ 0x36)
        }
        iKeyPad.append(message)
        let innerHash = sha256(iKeyPad)
        oKeyPad.append(innerHash)
        return sha256(oKeyPad)
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Generates an official Kling AI Open Platform HS256 JWT (`iss = AccessKey`, signed with `SecretKey`).
    public static func makeKlingHS256JWT(
        accessKey: String,
        secretKey: String,
        issuedAt: Date = Date(),
        ttlSeconds: Int = 1800
    ) throws -> String {
        let ak = accessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let sk = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ak.isEmpty, !sk.isEmpty else {
            throw AIVideoToolError.generationFailed("请填写可灵开放平台官方 AccessKey 与 SecretKey（消费端会员积分不可直接作为 API 凭据）。")
        }
        let nowSec = Int(issuedAt.timeIntervalSince1970)
        let exp = nowSec + max(60, ttlSeconds)
        let nbf = nowSec - 5
        let headerJSON = "{\"alg\":\"HS256\",\"typ\":\"JWT\"}"
        let payloadJSON = "{\"iss\":\"\(escapeJSON(ak))\",\"exp\":\(exp),\"nbf\":\(nbf)}"
        let headerB64 = base64URLEncode(Data(headerJSON.utf8))
        let payloadB64 = base64URLEncode(Data(payloadJSON.utf8))
        let signingInput = "\(headerB64).\(payloadB64)"
        let sig = hmacSHA256(key: Data(sk.utf8), message: Data(signingInput.utf8))
        return "\(signingInput).\(base64URLEncode(sig))"
    }

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }

    private static func escapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}

// MARK: - Official Volcengine Ark Seedance Video API Client

/// Official Volcengine Ark (火山方舟) Seedance video generation API client:
/// `POST /api/v3/contents/generations/tasks` & `GET /api/v3/contents/generations/tasks/{id}`.
/// Strictly uses official Ark API keys (never consumer Jimeng memberships) and isolates credentials from CDN downloads.
public struct VolcengineArkSeedanceClient: Sendable {
    public static let defaultBaseURL = "https://ark.cn-beijing.volces.com"
    public static let defaultModelID = "doubao-seedance-1-0-pro-250528"

    public struct Config: Equatable, Sendable {
        public var apiKey: String
        public var modelID: String
        public var baseURL: String?

        public init(
            apiKey: String,
            modelID: String = VolcengineArkSeedanceClient.defaultModelID,
            baseURL: String? = nil
        ) {
            self.apiKey = apiKey
            self.modelID = modelID
            self.baseURL = baseURL
        }
    }

    private static let metadataByteLimit = 2 * 1024 * 1024
    private static let videoByteLimit = 64 * 1024 * 1024

    private let transport: MultiProviderAIClient.Transport?
    private let pollIntervalNanoseconds: UInt64
    private let maxPollAttempts: Int

    public init() {
        self.transport = nil
        self.pollIntervalNanoseconds = 3_000_000_000
        self.maxPollAttempts = 90
    }

    public init(
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        maxPollAttempts: Int = 30,
        transport: @escaping MultiProviderAIClient.Transport
    ) {
        self.transport = transport
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.maxPollAttempts = maxPollAttempts
    }

    public func generate(
        prompt: String,
        aspectRatio: AIVideoTool.AspectRatio = .portrait9x16,
        durationSeconds: Int = 5,
        resolution: AIVideoTool.Resolution = .hd720,
        referenceImageBase64: String? = nil,
        config: Config,
        onProgress: (@Sendable (AIVideoTool.ProgressUpdate) async -> Void)? = nil
    ) async throws -> Data {
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw AIVideoToolError.generationFailed("请先在官方接口设置中填写火山方舟 Ark API Key。")
        }
        let modelID = config.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = modelID.isEmpty ? Self.defaultModelID : modelID
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= AIVideoTool.maxPromptBytes else {
            throw AIVideoToolError.invalidPrompt
        }

        let baseURL = try ShortDramaVideoHTTP.validatedBaseURL(config.baseURL, defaultURL: Self.defaultBaseURL)
        let submitURL = try ShortDramaVideoHTTP.join(baseURL: baseURL, path: "/api/v3/contents/generations/tasks")
        let clampedDuration = max(4, min(10, durationSeconds))
        let decoratedPrompt = "\(text) --ratio \(aspectRatio.rawValue) --dur \(clampedDuration) --resolution \(resolution.rawValue)"

        var contentArray: [[String: Any]] = [
            ["type": "text", "text": decoratedPrompt]
        ]
        if let rawRef = referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRef.isEmpty {
            let dataURI = rawRef.hasPrefix("data:image/") ? rawRef : "data:image/jpeg;base64,\(rawRef)"
            contentArray.append([
                "type": "image_url",
                "image_url": ["url": dataURI]
            ])
        }

        let body: [String: Any] = [
            "model": effectiveModel,
            "content": contentArray,
        ]

        let started = Date()
        await onProgress?(AIVideoTool.ProgressUpdate(stage: "正在提交火山方舟 Seedance 任务…", percent: 8, elapsedSeconds: 0))

        let createdData = try await ShortDramaVideoHTTP.sendJSON(
            url: submitURL,
            method: "POST",
            body: body,
            bearerToken: key,
            maxBytes: Self.metadataByteLimit,
            transport: transport
        )
        let created = try decode(ArkTaskResponse.self, from: createdData)
        guard let taskID = created.id, !taskID.isEmpty else {
            throw AIVideoToolError.generationFailed(created.error?.message ?? "火山方舟未返回有效任务 ID，请核对模型 / Endpoint ID 与权限。")
        }

        var current = created
        for attempt in 0..<maxPollAttempts {
            let status = (current.status ?? "").lowercased()
            if status == "succeeded" || status == "completed" {
                let videoURLString = current.content?.videoURL ?? current.output?.videoURL
                guard let videoURLString, let dlURL = URL(string: videoURLString) else {
                    throw AIVideoToolError.invalidVideoData
                }
                await onProgress?(AIVideoTool.ProgressUpdate(stage: "Seedance 渲染完成，正在下载 MP4…", percent: 94, elapsedSeconds: Date().timeIntervalSince(started)))
                let mp4 = try await ShortDramaVideoHTTP.downloadMedia(
                    url: dlURL,
                    apiHost: baseURL.host ?? "",
                    bearerToken: key,
                    maxBytes: Self.videoByteLimit,
                    transport: transport
                )
                guard AIVideoTool.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                return mp4
            }
            if status == "failed" || status == "cancelled" || status == "expired" {
                throw AIVideoToolError.generationFailed(current.error?.message ?? "火山方舟 Seedance 任务失败（\(status)）。")
            }

            let pct = min(90, 14 + attempt * 6)
            await onProgress?(AIVideoTool.ProgressUpdate(
                stage: "火山方舟 Seedance 渲染中（\(status.isEmpty ? "queued" : status)）…",
                percent: pct,
                elapsedSeconds: Date().timeIntervalSince(started)
            ))
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)

            let pollURL = try ShortDramaVideoHTTP.join(baseURL: baseURL, path: "/api/v3/contents/generations/tasks/\(taskID)")
            let pollData = try await ShortDramaVideoHTTP.sendJSON(
                url: pollURL,
                method: "GET",
                body: nil,
                bearerToken: key,
                maxBytes: Self.metadataByteLimit,
                transport: transport
            )
            current = try decode(ArkTaskResponse.self, from: pollData)
        }
        throw MultiProviderAIError.timedOut
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw MultiProviderAIError.invalidResponse
        }
        return value
    }

    private struct ArkTaskResponse: Decodable {
        struct ContentPayload: Decodable {
            let videoURL: String?
            enum CodingKeys: String, CodingKey { case videoURL = "video_url" }
        }
        struct ErrorPayload: Decodable {
            let code: String?
            let message: String?
        }
        let id: String?
        let status: String?
        let content: ContentPayload?
        let output: ContentPayload?
        let error: ErrorPayload?
    }
}

// MARK: - Official Kling AI Open Platform Video API Client

/// Official Kling AI Open Platform (可灵开放平台) video generation client:
/// `POST /v1/videos/text2video` or `/v1/videos/image2video` with HS256 JWT authentication.
/// Strictly uses official AK/SK (never consumer Kling memberships) and isolates JWT from CDN downloads.
public struct KlingOfficialVideoClient: Sendable {
    public static let defaultBaseURL = "https://api.klingai.com"
    public static let defaultModelName = "kling-v1-6"

    public struct Config: Equatable, Sendable {
        public var accessKey: String
        public var secretKey: String
        public var modelName: String
        public var mode: String
        public var baseURL: String?

        public init(
            accessKey: String,
            secretKey: String,
            modelName: String = KlingOfficialVideoClient.defaultModelName,
            mode: String = "std",
            baseURL: String? = nil
        ) {
            self.accessKey = accessKey
            self.secretKey = secretKey
            self.modelName = modelName
            self.mode = mode
            self.baseURL = baseURL
        }
    }

    private static let metadataByteLimit = 2 * 1024 * 1024
    private static let videoByteLimit = 64 * 1024 * 1024

    private let transport: MultiProviderAIClient.Transport?
    private let pollIntervalNanoseconds: UInt64
    private let maxPollAttempts: Int

    public init() {
        self.transport = nil
        self.pollIntervalNanoseconds = 3_000_000_000
        self.maxPollAttempts = 90
    }

    public init(
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        maxPollAttempts: Int = 30,
        transport: @escaping MultiProviderAIClient.Transport
    ) {
        self.transport = transport
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.maxPollAttempts = maxPollAttempts
    }

    public func generate(
        prompt: String,
        aspectRatio: AIVideoTool.AspectRatio = .portrait9x16,
        durationSeconds: Int = 5,
        referenceImageBase64: String? = nil,
        config: Config,
        onProgress: (@Sendable (AIVideoTool.ProgressUpdate) async -> Void)? = nil
    ) async throws -> Data {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= AIVideoTool.maxPromptBytes else {
            throw AIVideoToolError.invalidPrompt
        }

        let jwt = try WuMindJWTAuth.makeKlingHS256JWT(accessKey: config.accessKey, secretKey: config.secretKey)
        let baseURL = try ShortDramaVideoHTTP.validatedBaseURL(config.baseURL, defaultURL: Self.defaultBaseURL)
        let effectiveModel = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultModelName : config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMode = config.mode == "pro" ? "pro" : "std"
        let klingDuration = durationSeconds >= 8 ? "10" : "5"

        let cleanImage = stripDataURIPrefix(referenceImageBase64)
        let endpointPath = cleanImage != nil ? "/v1/videos/image2video" : "/v1/videos/text2video"
        let submitURL = try ShortDramaVideoHTTP.join(baseURL: baseURL, path: endpointPath)

        var body: [String: Any] = [
            "model_name": effectiveModel,
            "prompt": text,
            "duration": klingDuration,
            "aspect_ratio": aspectRatio.rawValue,
            "mode": effectiveMode,
        ]
        if let cleanImage {
            body["image"] = cleanImage
        }

        let started = Date()
        await onProgress?(AIVideoTool.ProgressUpdate(stage: "正在提交可灵开放平台任务…", percent: 8, elapsedSeconds: 0))

        let createdData = try await ShortDramaVideoHTTP.sendJSON(
            url: submitURL,
            method: "POST",
            body: body,
            bearerToken: jwt,
            maxBytes: Self.metadataByteLimit,
            transport: transport
        )
        let created = try decode(KlingEnvelope.self, from: createdData)
        if let code = created.code, code != 0 {
            throw AIVideoToolError.generationFailed(created.message ?? "可灵接口返回错误码 \(code)。")
        }
        guard let taskID = created.data?.taskID, !taskID.isEmpty else {
            throw AIVideoToolError.invalidJobResponse
        }

        var current = created
        for attempt in 0..<maxPollAttempts {
            let status = (current.data?.taskStatus ?? "").lowercased()
            if status == "succeed" || status == "succeeded" {
                guard let urlStr = current.data?.taskResult?.videos?.first?.url,
                      let dlURL = URL(string: urlStr) else {
                    throw AIVideoToolError.invalidVideoData
                }
                await onProgress?(AIVideoTool.ProgressUpdate(stage: "可灵渲染完成，正在下载 MP4…", percent: 94, elapsedSeconds: Date().timeIntervalSince(started)))
                let mp4 = try await ShortDramaVideoHTTP.downloadMedia(
                    url: dlURL,
                    apiHost: baseURL.host ?? "",
                    bearerToken: jwt,
                    maxBytes: Self.videoByteLimit,
                    transport: transport
                )
                guard AIVideoTool.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                return mp4
            }
            if status == "failed" {
                throw AIVideoToolError.generationFailed(current.data?.taskStatusMsg ?? current.message ?? "可灵视频任务失败。")
            }

            let pct = min(90, 14 + attempt * 6)
            await onProgress?(AIVideoTool.ProgressUpdate(
                stage: "可灵渲染中（\(status.isEmpty ? "submitted" : status)）…",
                percent: pct,
                elapsedSeconds: Date().timeIntervalSince(started)
            ))
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)

            let pollURL = try ShortDramaVideoHTTP.join(baseURL: baseURL, path: "\(endpointPath)/\(taskID)")
            let pollData = try await ShortDramaVideoHTTP.sendJSON(
                url: pollURL,
                method: "GET",
                body: nil,
                bearerToken: jwt,
                maxBytes: Self.metadataByteLimit,
                transport: transport
            )
            current = try decode(KlingEnvelope.self, from: pollData)
            if let code = current.code, code != 0 {
                throw AIVideoToolError.generationFailed(current.message ?? "可灵查询返回错误码 \(code)。")
            }
        }
        throw MultiProviderAIError.timedOut
    }

    private func stripDataURIPrefix(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if let comma = trimmed.firstIndex(of: ","), trimmed.hasPrefix("data:") {
            let body = String(trimmed[trimmed.index(after: comma)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : body
        }
        return trimmed
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw MultiProviderAIError.invalidResponse
        }
        return value
    }

    private struct KlingEnvelope: Decodable {
        struct TaskData: Decodable {
            struct TaskResult: Decodable {
                struct VideoItem: Decodable {
                    let id: String?
                    let url: String?
                    let duration: String?
                }
                let videos: [VideoItem]?
            }
            let taskID: String?
            let taskStatus: String?
            let taskStatusMsg: String?
            let taskResult: TaskResult?

            enum CodingKeys: String, CodingKey {
                case taskID = "task_id"
                case taskStatus = "task_status"
                case taskStatusMsg = "task_status_msg"
                case taskResult = "task_result"
            }
        }
        let code: Int?
        let message: String?
        let data: TaskData?
    }
}

// MARK: - Secure HTTP Helper for Official Short-Drama Video Clients

private enum ShortDramaVideoHTTP {
    final class BlockRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func validatedBaseURL(_ raw: String?, defaultURL: String) throws -> URL {
        let candidate = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let str = (candidate?.isEmpty == false) ? candidate! : defaultURL
        guard let url = URL(string: str),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil,
              host != "localhost", !host.hasPrefix("127."), !host.hasPrefix("10."), !host.hasPrefix("192.168.") else {
            throw MultiProviderAIError.invalidRequest
        }
        return url
    }

    static func join(baseURL: URL, path: String) throws -> URL {
        var baseString = baseURL.absoluteString
        while baseString.hasSuffix("/") { baseString.removeLast() }
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: baseString + suffix) else {
            throw MultiProviderAIError.invalidRequest
        }
        return url
    }

    static func sendJSON(
        url: URL,
        method: String,
        body: [String: Any]?,
        bearerToken: String,
        maxBytes: Int,
        transport: MultiProviderAIClient.Transport?
    ) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        req.httpMethod = method
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        }
        let result: (Data, URLResponse)
        if let transport {
            result = try await transport(req)
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            let session = URLSession(configuration: cfg, delegate: BlockRedirects(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            result = try await session.data(for: req)
        }
        guard let http = result.1 as? HTTPURLResponse else {
            throw MultiProviderAIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let snippet = String(data: result.0.prefix(300), encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw AIVideoToolError.generationFailed("HTTP \(http.statusCode): \(snippet)")
        }
        guard result.0.count <= maxBytes else {
            throw MultiProviderAIError.invalidResponse
        }
        return result.0
    }

    static func downloadMedia(
        url: URL,
        apiHost: String,
        bearerToken: String,
        maxBytes: Int,
        transport: MultiProviderAIClient.Transport?
    ) async throws -> Data {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw MultiProviderAIError.invalidRequest
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        // Strictly NEVER forward API keys or JWTs to separate CDN download hosts.
        if !apiHost.isEmpty && host == apiHost.lowercased() {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let result: (Data, URLResponse)
        if let transport {
            result = try await transport(req)
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            let session = URLSession(configuration: cfg)
            defer { session.finishTasksAndInvalidate() }
            result = try await session.data(for: req)
        }
        guard let http = result.1 as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              result.0.count <= maxBytes else {
            throw AIVideoToolError.invalidVideoData
        }
        return result.0
    }
}

// MARK: - Short-Drama Studio v1 Models & Pure Engine

public enum WuMindDramaVideoEngine: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case seedance
    case kling
    case grok
    case sora2
    case veo3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .seedance: return "火山方舟 · 即梦 Seedance"
        case .kling: return "可灵 AI 开放平台"
        case .grok: return "Grok Imagine Video"
        case .sora2: return "OpenAI Sora 2"
        case .veo3: return "Google Veo 3"
        }
    }

    public var shortBadge: String {
        switch self {
        case .seedance: return "即梦 Seedance"
        case .kling: return "可灵 Kling"
        case .grok: return "Grok Video"
        case .sora2: return "Sora 2"
        case .veo3: return "Veo 3"
        }
    }

    public var defaultModelID: String {
        switch self {
        case .seedance: return VolcengineArkSeedanceClient.defaultModelID
        case .kling: return KlingOfficialVideoClient.defaultModelName
        case .grok: return "grok-imagine-video"
        case .sora2: return "sora-2"
        case .veo3: return "gemini-omni-1.2-flash"
        }
    }

    /// Upstream model's strictly allowed discrete generation durations (seconds).
    /// Timeline duration (`shot.durationSeconds`) is intentionally separated from generation duration:
    /// e.g. a 6s timeline shot on Sora 2 (4/8/12s) generates 8s and trims cleanly to 6s on export.
    public var supportedDurations: [Int] {
        switch self {
        case .seedance: return [4, 5, 6, 7, 8, 9, 10]
        case .kling: return [5, 10]
        case .grok: return [4, 5, 8, 10]
        case .sora2: return [4, 8, 12]
        case .veo3: return [4, 5, 8, 10, 15]
        }
    }

    public var supportedAspectRatios: [AIVideoTool.AspectRatio] {
        switch self {
        case .seedance, .kling, .grok:
            return [.portrait9x16, .landscape16x9, .square1x1]
        case .sora2, .veo3:
            return [.portrait9x16, .landscape16x9]
        }
    }

    /// Reference estimate in RMB per 5-second shot for transparent mobile budgeting.
    public var estimatedCostPer5SecYuan: Double {
        switch self {
        case .seedance: return 1.20
        case .kling: return 1.50
        case .grok: return 1.80
        case .sora2: return 3.60
        case .veo3: return 3.20
        }
    }

    public var supportsReferenceImage: Bool {
        switch self {
        case .seedance, .kling: return true
        case .grok, .sora2, .veo3: return false
        }
    }

    public var officialAPINote: String {
        switch self {
        case .seedance:
            return "走火山方舟官方 Seedance API（支持 4~10 秒、9:16 与参考图；也可通过 WUMIND 内置视频目录调用）"
        case .kling:
            return "走可灵 AI 官方开放平台 API（支持 5/10 秒、9:16 与参考图；不可使用消费端可灵会员余额）"
        case .grok:
            return "复用本机已配置的 xAI API Key（grok-imagine-video，支持 4/5/8/10 秒、9:16）"
        case .sora2:
            return "复用本机 OpenAI API Key 或 WUMIND 内置目录（sora-2，支持 4/8/12 秒、9:16）"
        case .veo3:
            return "复用本机 Google Gemini API Key 或 WUMIND 内置目录（gemini-omni-1.2-flash / Veo，支持 9:16）"
        }
    }

    /// Validates duration, aspect ratio, and reference-image support IMMEDIATELY upon engine selection,
    /// separating timeline duration from upstream model generation duration without silently swapping models.
    public func generationPlan(
        timelineSeconds: Double,
        aspectRatio: AIVideoTool.AspectRatio = .portrait9x16,
        hasReferenceImage: Bool = false,
        customSupportedDurations: [Int]? = nil,
        customUnitPricePerSecondYuan: Double? = nil,
        customSupportsReferenceImage: Bool? = nil
    ) -> WuMindDramaShotGenerationPlan {
        let cleanTimeline = max(1.0, timelineSeconds)
        let allowed = ((customSupportedDurations?.isEmpty == false) ? customSupportedDurations! : supportedDurations)
            .filter { $0 > 0 }
            .sorted()
        let safeAllowed = allowed.isEmpty ? [5, 8] : allowed

        let targetCeil = Int(ceil(cleanTimeline - 0.001))
        let chosenGenSeconds: Int
        if let exact = safeAllowed.first(where: { $0 == targetCeil }), abs(cleanTimeline - Double(exact)) < 0.05 {
            chosenGenSeconds = exact
        } else if let covering = safeAllowed.first(where: { $0 >= targetCeil }) {
            chosenGenSeconds = covering
        } else {
            chosenGenSeconds = safeAllowed.last ?? targetCeil
        }

        let needsTrim = Double(chosenGenSeconds) > cleanTimeline + 0.05
        let shorterThanTimeline = Double(chosenGenSeconds) + 0.05 < cleanTimeline

        let cost: Double
        if let perSec = customUnitPricePerSecondYuan, perSec > 0 {
            cost = (perSec * Double(chosenGenSeconds) * 100).rounded() / 100
        } else {
            cost = ((estimatedCostPer5SecYuan * (Double(chosenGenSeconds) / 5.0)) * 100).rounded() / 100
        }

        let aspectSupported = supportedAspectRatios.contains(aspectRatio)
        let effectiveSupportsRef = customSupportsReferenceImage ?? supportsReferenceImage
        let allowedText = safeAllowed.map(String.init).joined(separator: " / ")
        let timelineText = Self.formatSecondsLabel(cleanTimeline)

        let durationNotice: String
        let confirmationTitle: String?
        let confirmationMessage: String?
        if needsTrim {
            durationNotice = "生成 \(chosenGenSeconds) 秒，剪入 \(timelineText) 秒（\(shortBadge) 仅支持 \(allowedText) 秒 · 预计 ¥\(String(format: "%.2f", cost))）"
            confirmationTitle = "确认按 \(chosenGenSeconds) 秒生成并剪入 \(timelineText) 秒？"
            confirmationMessage = "当前模型「\(displayName)」可选生成时长为 \(allowedText) 秒，不支持直接生成 \(timelineText) 秒。\n\n确认后将按 \(chosenGenSeconds) 秒提交生成，并自动裁剪到 \(timelineText) 秒时间线（预计费用 ¥\(String(format: "%.2f", cost))）。不会擅自更换模型，也不会改动其余镜头。"
        } else if shorterThanTimeline {
            durationNotice = "生成 \(chosenGenSeconds) 秒（低于时间线 \(timelineText) 秒，\(shortBadge) 最长仅支持 \(chosenGenSeconds) 秒 · 预计 ¥\(String(format: "%.2f", cost))）"
            confirmationTitle = "确认按最长 \(chosenGenSeconds) 秒生成本镜？"
            confirmationMessage = "当前模型「\(displayName)」最长仅支持 \(chosenGenSeconds) 秒（可选 \(allowedText) 秒），短于当前时间线 \(timelineText) 秒。\n\n确认后将按 \(chosenGenSeconds) 秒生成（预计费用 ¥\(String(format: "%.2f", cost))），不会擅自更换模型。"
        } else {
            durationNotice = "时间线 \(timelineText) 秒 = 生成 \(chosenGenSeconds) 秒（无需裁剪 · 预计 ¥\(String(format: "%.2f", cost))）"
            confirmationTitle = nil
            confirmationMessage = nil
        }

        let refNotice: String?
        if hasReferenceImage && !effectiveSupportsRef {
            refNotice = "「\(shortBadge)」不支持参考图绑定，本镜将仅按文字外观描述生成（不会自动换模型；如需参考图锁脸，请改选即梦 Seedance 或可灵 Kling）。"
        } else {
            refNotice = nil
        }

        let aspectNotice: String? = aspectSupported
            ? nil
            : "「\(shortBadge)」不支持 \(aspectRatio.rawValue) 竖屏画幅，无法提交本镜。"

        return WuMindDramaShotGenerationPlan(
            engine: self,
            timelineSeconds: cleanTimeline,
            generationDurationSeconds: chosenGenSeconds,
            supportedDurations: safeAllowed,
            needsTrimToTimeline: needsTrim,
            isShorterThanTimeline: shorterThanTimeline,
            estimatedCostYuan: cost,
            aspectRatioSupported: aspectSupported,
            referenceImageAttached: hasReferenceImage,
            referenceImageSupported: effectiveSupportsRef,
            durationSummary: durationNotice,
            aspectRatioWarning: aspectNotice,
            referenceImageWarning: refNotice,
            confirmationTitle: confirmationTitle,
            confirmationMessage: confirmationMessage
        )
    }

    private static func formatSecondsLabel(_ seconds: Double) -> String {
        if abs(seconds - seconds.rounded()) < 0.05 {
            return "\(Int(seconds.rounded()))"
        }
        return String(format: "%.1f", seconds)
    }
}

public struct WuMindDramaShotGenerationPlan: Equatable, Sendable {
    public let engine: WuMindDramaVideoEngine
    public let timelineSeconds: Double
    public let generationDurationSeconds: Int
    public let supportedDurations: [Int]
    public let needsTrimToTimeline: Bool
    public let isShorterThanTimeline: Bool
    public let estimatedCostYuan: Double
    public let aspectRatioSupported: Bool
    public let referenceImageAttached: Bool
    public let referenceImageSupported: Bool
    public let durationSummary: String
    public let aspectRatioWarning: String?
    public let referenceImageWarning: String?
    public let confirmationTitle: String?
    public let confirmationMessage: String?

    public var requiresUserConfirmation: Bool {
        needsTrimToTimeline || isShorterThanTimeline
    }

    public var canSubmit: Bool {
        aspectRatioSupported
    }
}

public enum WuMindDramaExportKind: String, Equatable, Sendable {
    case roughCutPreview
    case finalMaster

    public var title: String {
        switch self {
        case .roughCutPreview: return "粗剪预览"
        case .finalMaster: return "成片导出"
        }
    }

    public var buttonTitle: String {
        switch self {
        case .roughCutPreview: return "导出粗剪预览 MP4（仅含已出片镜头）"
        case .finalMaster: return "导出 9:16 短剧成片 MP4"
        }
    }
}

public enum WuMindDramaVoicePreset: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case warmFemale
    case brightFemale
    case steadyMale
    case deepMale
    case narrator

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .warmFemale: return "温润女声"
        case .brightFemale: return "干练女声"
        case .steadyMale: return "沉稳男声"
        case .deepMale: return "低沉男声"
        case .narrator: return "悬疑旁白"
        }
    }

    public var speechRate: Float {
        switch self {
        case .warmFemale: return 0.50
        case .brightFemale: return 0.53
        case .steadyMale: return 0.49
        case .deepMale: return 0.46
        case .narrator: return 0.48
        }
    }

    public var pitchMultiplier: Float {
        switch self {
        case .warmFemale: return 1.12
        case .brightFemale: return 1.22
        case .steadyMale: return 0.90
        case .deepMale: return 0.78
        case .narrator: return 0.96
        }
    }

    /// Dramatic Chinese acting guidance passed to Cloud Neural TTS (`gpt-4o-mini-tts` `instructions`).
    public var voiceDirectionHint: String {
        switch self {
        case .warmFemale: return "中国大陆标准普通话，温润细腻的年轻女性电影对白嗓音，呼吸自然、情感克制有层次，语速平稳清晰不吞字。"
        case .brightFemale: return "中国大陆标准普通话，干练清亮、果断锐利的都市女性短剧对白，吐字极清晰、张力十足，严禁念稿腔。"
        case .steadyMale: return "中国大陆标准普通话，沉稳可靠、富有磁性的男主角电影对白，自然断句与呼吸感，情绪饱满不夸张。"
        case .deepMale: return "中国大陆标准普通话，低沉浑厚、压迫感强的成熟男性影视嗓音，咬字清晰有力，节奏稳重。"
        case .narrator: return "中国大陆标准普通话，悬疑短剧电影感旁白，克制冷峻、引人入胜，句尾留白有张力。"
        }
    }

    /// Concise timbre description for native video model audio prompts.
    public var nativePromptTimbre: String {
        switch self {
        case .warmFemale: return "温润细腻的年轻女声"
        case .brightFemale: return "清亮干练的年轻女声"
        case .steadyMale: return "沉稳磁性的男声"
        case .deepMale: return "低沉有力的成熟男声"
        case .narrator: return "冷峻有张力的悬疑旁白声"
        }
    }
}

public enum WuMindDramaAspectRatio: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case portrait9x16 = "9:16"
    case landscape16x9 = "16:9"
    case vertical3x4 = "3:4"
    case square1x1 = "1:1"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .portrait9x16: return "9:16 竖屏"
        case .landscape16x9: return "16:9 横屏"
        case .vertical3x4: return "3:4 社交"
        case .square1x1: return "1:1 方形"
        }
    }

    public var shortLabel: String { rawValue }

    public var aiVideoAspectRatio: AIVideoTool.AspectRatio {
        switch self {
        case .portrait9x16, .vertical3x4: return .portrait9x16
        case .landscape16x9: return .landscape16x9
        case .square1x1: return .square1x1
        }
    }

    public var imageAnchorSize: String {
        switch self {
        case .portrait9x16, .vertical3x4: return "1024x1536"
        case .landscape16x9: return "1536x1024"
        case .square1x1: return "1024x1024"
        }
    }
}

public enum WuMindDramaResolution: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case sd480 = "480p"
    case hd720 = "720p"
    case fhd1080 = "1080p"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sd480: return "480P 极速"
        case .hd720: return "720P 高清"
        case .fhd1080: return "1080P 超清"
        }
    }

    public var shortLabel: String {
        switch self {
        case .sd480: return "480P"
        case .hd720: return "720P"
        case .fhd1080: return "1080P"
        }
    }

    public var aiVideoResolution: AIVideoTool.Resolution {
        switch self {
        case .sd480: return .sd480
        case .hd720: return .hd720
        case .fhd1080: return .fhd1080
        }
    }

    public func pixelSize(for aspect: WuMindDramaAspectRatio) -> (width: Int, height: Int) {
        switch (self, aspect) {
        case (.sd480, .portrait9x16): return (480, 854)
        case (.sd480, .landscape16x9): return (854, 480)
        case (.sd480, .vertical3x4): return (480, 640)
        case (.sd480, .square1x1): return (480, 480)
        case (.hd720, .portrait9x16): return (720, 1280)
        case (.hd720, .landscape16x9): return (1280, 720)
        case (.hd720, .vertical3x4): return (768, 1024)
        case (.hd720, .square1x1): return (1024, 1024)
        case (.fhd1080, .portrait9x16): return (1080, 1920)
        case (.fhd1080, .landscape16x9): return (1920, 1080)
        case (.fhd1080, .vertical3x4): return (1080, 1440)
        case (.fhd1080, .square1x1): return (1080, 1080)
        }
    }

    public func sizeString(for aspect: WuMindDramaAspectRatio) -> String {
        let dims = pixelSize(for: aspect)
        return "\(dims.width)x\(dims.height)"
    }
}

public struct WuMindDialogueSpeechAudit: Equatable, Sendable {
    public let charCount: Int
    public let estimatedSpeechSeconds: Double
    public let targetShotSeconds: Double
    public let recommendedMinShotSeconds: Int
    public let isOverBudget: Bool
    public let isUnderBudget: Bool
    public let suggestedTTSSpeed: Double
    public let warningMessage: String?

    public init(
        charCount: Int,
        estimatedSpeechSeconds: Double,
        targetShotSeconds: Double,
        recommendedMinShotSeconds: Int,
        isOverBudget: Bool,
        isUnderBudget: Bool = false,
        suggestedTTSSpeed: Double,
        warningMessage: String?
    ) {
        self.charCount = charCount
        self.estimatedSpeechSeconds = estimatedSpeechSeconds
        self.targetShotSeconds = targetShotSeconds
        self.recommendedMinShotSeconds = recommendedMinShotSeconds
        self.isOverBudget = isOverBudget
        self.isUnderBudget = isUnderBudget
        self.suggestedTTSSpeed = suggestedTTSSpeed
        self.warningMessage = warningMessage
    }
}

public enum WuMindDramaCameraFraming: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case extremeWide
    case wide
    case medium
    case closeUp
    case extremeCloseUp

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .extremeWide: return "远景"
        case .wide: return "全景"
        case .medium: return "中景"
        case .closeUp: return "近景"
        case .extremeCloseUp: return "特写"
        }
    }

    public var promptDirective: String {
        switch self {
        case .extremeWide: return "extreme wide establishing shot (远景交代环境氛围)"
        case .wide: return "wide full-body shot (全景展现人物与空间关系)"
        case .medium: return "medium waist-up cinematic shot (中景对话构图)"
        case .closeUp: return "tight close-up chest-and-face shot with shallow depth of field (近景聚焦表情与眼神)"
        case .extremeCloseUp: return "dramatic extreme close-up on eyes or key prop (极致特写强化情绪冲击)"
        }
    }

    public static func detect(in text: String) -> WuMindDramaCameraFraming? {
        if text.contains("特写") { return .extremeCloseUp }
        if text.contains("近景") { return .closeUp }
        if text.contains("中景") { return .medium }
        if text.contains("全景") { return .wide }
        if text.contains("远景") { return .extremeWide }
        return nil
    }
}

public enum WuMindDramaGenre: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case suspense = "悬疑反转"
    case urban = "都市职场"
    case ancient = "古风权谋"
    case romance = "甜虐情感"
    case scifi = "科幻微剧"

    public var id: String { rawValue }
}

public struct WuMindDramaCharacter: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var roleSummary: String
    public var appearanceTag: String
    public var voicePreset: WuMindDramaVoicePreset
    public var referenceImageBase64: String?

    public init(
        id: UUID = UUID(),
        name: String,
        roleSummary: String,
        appearanceTag: String,
        voicePreset: WuMindDramaVoicePreset,
        referenceImageBase64: String? = nil
    ) {
        self.id = id
        self.name = name
        self.roleSummary = roleSummary
        self.appearanceTag = appearanceTag
        self.voicePreset = voicePreset
        self.referenceImageBase64 = referenceImageBase64
    }
}

public enum WuMindDramaAudioMode: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case smartAuto
    case unifiedNeuralDubbing
    case nativeOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .smartAuto: return "智能补音（推荐）"
        case .unifiedNeuralDubbing: return "全片统一云端配音"
        case .nativeOnly: return "仅保留视频原生音"
        }
    }

    public var summary: String {
        switch self {
        case .smartAuto:
            return "保留视频原生对白与音效；若某镜无有效声音，自动用角色云端神经音色补全（不与原声重叠）"
        case .unifiedNeuralDubbing:
            return "全片台词统一使用角色固定云端神经配音，原声彻底静音避免重叠"
        case .nativeOnly:
            return "不叠加 AI 配音，仅保留视频模型自身生成的音轨"
        }
    }
}

public enum WuMindCameraMotionPreset: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case staticLock
    case slowPushIn
    case slowPullOut
    case panLeft
    case panRight
    case orbit
    case lowAngle
    case handheld
    case dollyZoom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .staticLock: return "固定机位"
        case .slowPushIn: return "缓慢推镜"
        case .slowPullOut: return "缓慢拉远"
        case .panLeft: return "向左横摇"
        case .panRight: return "向右横摇"
        case .orbit: return "环绕运镜"
        case .lowAngle: return "低角仰拍"
        case .handheld: return "手持跟拍"
        case .dollyZoom: return "希区柯克变焦"
        }
    }

    public var iconName: String {
        switch self {
        case .staticLock: return "camera.viewfinder"
        case .slowPushIn: return "arrow.up.left.and.down.right.magnifyingglass"
        case .slowPullOut: return "arrow.down.right.and.arrow.up.left"
        case .panLeft: return "arrow.left"
        case .panRight: return "arrow.right"
        case .orbit: return "arrow.triangle.2.circlepath.camera"
        case .lowAngle: return "arrow.up.forward"
        case .handheld: return "waveform.path"
        case .dollyZoom: return "scope"
        }
    }

    public var promptDirective: String {
        switch self {
        case .staticLock: return "locked-off tripod static camera shot, steady cinematic composition (固定机位稳定构图)"
        case .slowPushIn: return "slow smooth cinematic dolly push-in towards the subject (缓慢推镜聚焦主体情绪)"
        case .slowPullOut: return "smooth slow pull-out revealing the surrounding environment (缓慢拉远交代环境氛围)"
        case .panLeft: return "smooth controlled horizontal pan left (平稳向左横摇)"
        case .panRight: return "smooth controlled horizontal pan right (平稳向右横摇)"
        case .orbit: return "cinematic 180-degree orbital arc tracking around the character (电影感环绕运镜)"
        case .lowAngle: return "dramatic low-angle upward shot enhancing tension and authority (低角仰拍强化压迫感)"
        case .handheld: return "subtle realistic handheld follow-cam with cinematic micro-shake (纪实手持微晃跟拍)"
        case .dollyZoom: return "dramatic Hitchcock dolly zoom vertigo effect locking the subject face (希区柯克变焦戏剧冲击)"
        }
    }
}

public enum WuMindDramaTransitionStyle: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case smartAuto
    case hardCut
    case crossDissolve
    case dipToBlack
    case flashWhite

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .smartAuto: return "智能场次转场（推荐）"
        case .hardCut: return "硬切（同场紧凑）"
        case .crossDissolve: return "电影叠化 (0.35s)"
        case .dipToBlack: return "闪黑转场 (0.30s)"
        case .flashWhite: return "闪白回忆切 (0.28s)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .smartAuto: return "智能场次"
        case .hardCut: return "硬切"
        case .crossDissolve: return "叠化"
        case .dipToBlack: return "闪黑"
        case .flashWhite: return "闪白"
        }
    }

    public var durationSeconds: Double {
        switch self {
        case .smartAuto: return 0.0
        case .hardCut: return 0.0
        case .crossDissolve: return 0.35
        case .dipToBlack: return 0.30
        case .flashWhite: return 0.28
        }
    }
}

public enum WuMindDramaSubtitleStyle: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case dramaPill
    case cinemaOutline
    case viralGold

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dramaPill: return "短剧黑底胶囊"
        case .cinemaOutline: return "电影白字描边"
        case .viralGold: return "抖音金黄爆款"
        }
    }
}

public struct WuMindShotTake: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var takeNumber: Int
    public var engine: WuMindDramaVideoEngine
    public var modelID: String
    public var promptUsed: String
    public var revisionNote: String
    /// Relative filename inside the project's media directory (e.g. `shot_<id>_take2.mp4`).
    public var videoFilename: String
    /// Untouched original video clip filename preserved before cloud TTS dubbing (enables free re-dub & native revert).
    public var originalVideoFilename: String?
    public var durationSeconds: Double
    public var estimatedCostYuan: Double
    public var usedReferenceImage: Bool
    public var hasNativeAudio: Bool?
    public var hasDubbedAudio: Bool
    public var usedKeyframeAnchor: Bool
    public var usedLastFrame: Bool
    public var usedSubjectReference: Bool
    public var gatewayJobID: String?
    public var upstreamRoute: String?
    public var isStarred: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        takeNumber: Int,
        engine: WuMindDramaVideoEngine,
        modelID: String,
        promptUsed: String,
        revisionNote: String,
        videoFilename: String,
        originalVideoFilename: String? = nil,
        durationSeconds: Double,
        estimatedCostYuan: Double,
        usedReferenceImage: Bool,
        hasNativeAudio: Bool? = nil,
        hasDubbedAudio: Bool = false,
        usedKeyframeAnchor: Bool = false,
        usedLastFrame: Bool = false,
        usedSubjectReference: Bool = false,
        gatewayJobID: String? = nil,
        upstreamRoute: String? = nil,
        isStarred: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.takeNumber = takeNumber
        self.engine = engine
        self.modelID = modelID
        self.promptUsed = promptUsed
        self.revisionNote = revisionNote
        self.videoFilename = videoFilename
        self.originalVideoFilename = originalVideoFilename
        self.durationSeconds = durationSeconds
        self.estimatedCostYuan = estimatedCostYuan
        self.usedReferenceImage = usedReferenceImage
        self.hasNativeAudio = hasNativeAudio
        self.hasDubbedAudio = hasDubbedAudio
        self.usedKeyframeAnchor = usedKeyframeAnchor
        self.usedLastFrame = usedLastFrame
        self.usedSubjectReference = usedSubjectReference
        self.gatewayJobID = gatewayJobID
        self.upstreamRoute = upstreamRoute
        self.isStarred = isStarred
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, takeNumber, engine, modelID, promptUsed, revisionNote
        case videoFilename, originalVideoFilename, durationSeconds, estimatedCostYuan
        case usedReferenceImage, hasNativeAudio, hasDubbedAudio, usedKeyframeAnchor, usedLastFrame, usedSubjectReference
        case gatewayJobID, upstreamRoute, isStarred, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.takeNumber = try c.decode(Int.self, forKey: .takeNumber)
        self.engine = try c.decode(WuMindDramaVideoEngine.self, forKey: .engine)
        self.modelID = try c.decode(String.self, forKey: .modelID)
        self.promptUsed = try c.decode(String.self, forKey: .promptUsed)
        self.revisionNote = try c.decode(String.self, forKey: .revisionNote)
        self.videoFilename = try c.decode(String.self, forKey: .videoFilename)
        self.originalVideoFilename = try c.decodeIfPresent(String.self, forKey: .originalVideoFilename)
        self.durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        self.estimatedCostYuan = try c.decode(Double.self, forKey: .estimatedCostYuan)
        self.usedReferenceImage = try c.decode(Bool.self, forKey: .usedReferenceImage)
        self.hasNativeAudio = try c.decodeIfPresent(Bool.self, forKey: .hasNativeAudio)
        self.hasDubbedAudio = try c.decodeIfPresent(Bool.self, forKey: .hasDubbedAudio) ?? false
        self.usedKeyframeAnchor = try c.decodeIfPresent(Bool.self, forKey: .usedKeyframeAnchor) ?? false
        self.usedLastFrame = try c.decodeIfPresent(Bool.self, forKey: .usedLastFrame) ?? false
        self.usedSubjectReference = try c.decodeIfPresent(Bool.self, forKey: .usedSubjectReference) ?? false
        self.gatewayJobID = try c.decodeIfPresent(String.self, forKey: .gatewayJobID)
        self.upstreamRoute = try c.decodeIfPresent(String.self, forKey: .upstreamRoute)
        self.isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
    }
}

public struct WuMindDramaShot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var cameraFraming: WuMindDramaCameraFraming
    public var cameraMovement: String
    public var sceneSetting: String
    public var sceneGroup: String
    public var actionBeat: String
    public var emotionTone: String
    public var sfxCue: String
    public var storyBeatTag: String
    public var visualPrompt: String
    public var dialogue: String
    public var subtitleText: String
    public var characterID: UUID?
    public var appearingCharacterIDs: [UUID]
    public var keyframeImageBase64: String?
    public var endKeyframeImageBase64: String?
    public var extraReferenceImagesBase64: [String]
    public var cameraPreset: WuMindCameraMotionPreset?
    public var transitionToNext: WuMindDramaTransitionStyle?
    public var userDidCustomTrim: Bool
    public var durationSeconds: Double
    public var trimStartSeconds: Double
    public var trimEndSeconds: Double
    public var preferredEngine: WuMindDramaVideoEngine
    public var preferredManagedModelID: String?
    public var preferredResolution: WuMindDramaResolution?
    public var preferredAudioMode: WuMindDramaAudioMode?
    public var takes: [WuMindShotTake]
    public var activeTakeID: UUID?
    public var subtitleEnabled: Bool
    public var voiceoverEnabled: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        cameraFraming: WuMindDramaCameraFraming = .medium,
        cameraMovement: String = "缓慢推镜",
        sceneSetting: String = "",
        sceneGroup: String = "",
        actionBeat: String = "",
        emotionTone: String = "",
        sfxCue: String = "",
        storyBeatTag: String = "",
        visualPrompt: String,
        dialogue: String,
        subtitleText: String? = nil,
        characterID: UUID? = nil,
        appearingCharacterIDs: [UUID] = [],
        keyframeImageBase64: String? = nil,
        endKeyframeImageBase64: String? = nil,
        extraReferenceImagesBase64: [String] = [],
        cameraPreset: WuMindCameraMotionPreset? = nil,
        transitionToNext: WuMindDramaTransitionStyle? = nil,
        userDidCustomTrim: Bool = false,
        durationSeconds: Double = 6.0,
        trimStartSeconds: Double = 0.0,
        trimEndSeconds: Double? = nil,
        preferredEngine: WuMindDramaVideoEngine = .seedance,
        preferredManagedModelID: String? = nil,
        preferredResolution: WuMindDramaResolution? = nil,
        preferredAudioMode: WuMindDramaAudioMode? = nil,
        takes: [WuMindShotTake] = [],
        activeTakeID: UUID? = nil,
        subtitleEnabled: Bool = true,
        voiceoverEnabled: Bool = true
    ) {
        let safeDur = max(2.0, min(30.0, durationSeconds))
        let maxTrimBound = max(safeDur, takes.first(where: { $0.id == activeTakeID })?.durationSeconds ?? takes.last?.durationSeconds ?? safeDur)
        let safeStart = max(0.0, min(maxTrimBound - 1.0, trimStartSeconds))
        let rawEnd = trimEndSeconds ?? safeDur
        let safeEnd = max(safeStart + 1.0, min(maxTrimBound, rawEnd))

        self.id = id
        self.title = title
        self.cameraFraming = cameraFraming
        self.cameraMovement = cameraMovement
        self.sceneSetting = sceneSetting
        self.sceneGroup = sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        self.actionBeat = actionBeat
        self.emotionTone = emotionTone
        self.sfxCue = sfxCue
        self.storyBeatTag = storyBeatTag
        self.visualPrompt = visualPrompt
        self.dialogue = dialogue
        self.subtitleText = subtitleText ?? dialogue
        self.characterID = characterID
        self.appearingCharacterIDs = Array(appearingCharacterIDs.prefix(3))
        self.keyframeImageBase64 = keyframeImageBase64
        self.endKeyframeImageBase64 = endKeyframeImageBase64
        self.extraReferenceImagesBase64 = Array(extraReferenceImagesBase64.prefix(4))
        self.cameraPreset = cameraPreset
        self.transitionToNext = transitionToNext
        self.userDidCustomTrim = userDidCustomTrim
        self.durationSeconds = safeDur
        self.trimStartSeconds = safeStart
        self.trimEndSeconds = safeEnd
        self.preferredEngine = preferredEngine
        self.preferredManagedModelID = preferredManagedModelID
        self.preferredResolution = preferredResolution
        self.preferredAudioMode = preferredAudioMode
        self.takes = takes
        self.activeTakeID = activeTakeID ?? takes.last?.id
        self.subtitleEnabled = subtitleEnabled
        self.voiceoverEnabled = voiceoverEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, cameraFraming, cameraMovement
        case sceneSetting, sceneGroup, actionBeat, emotionTone, sfxCue, storyBeatTag
        case visualPrompt, dialogue, subtitleText
        case characterID, appearingCharacterIDs, keyframeImageBase64, endKeyframeImageBase64, extraReferenceImagesBase64, cameraPreset, transitionToNext, userDidCustomTrim
        case durationSeconds, trimStartSeconds, trimEndSeconds
        case preferredEngine, preferredManagedModelID, preferredResolution, preferredAudioMode
        case takes, activeTakeID, subtitleEnabled, voiceoverEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let title = try c.decode(String.self, forKey: .title)
        let framing = try c.decodeIfPresent(WuMindDramaCameraFraming.self, forKey: .cameraFraming) ?? .medium
        let movement = try c.decodeIfPresent(String.self, forKey: .cameraMovement) ?? "缓慢推镜"
        let sceneSetting = try c.decodeIfPresent(String.self, forKey: .sceneSetting) ?? ""
        let sceneGroup = try c.decodeIfPresent(String.self, forKey: .sceneGroup) ?? ""
        let actionBeat = try c.decodeIfPresent(String.self, forKey: .actionBeat) ?? ""
        let emotionTone = try c.decodeIfPresent(String.self, forKey: .emotionTone) ?? ""
        let sfxCue = try c.decodeIfPresent(String.self, forKey: .sfxCue) ?? ""
        let storyBeatTag = try c.decodeIfPresent(String.self, forKey: .storyBeatTag) ?? ""
        let visual = try c.decode(String.self, forKey: .visualPrompt)
        let dialogue = try c.decode(String.self, forKey: .dialogue)
        let subtitleText = try c.decodeIfPresent(String.self, forKey: .subtitleText)
        let characterID = try c.decodeIfPresent(UUID.self, forKey: .characterID)
        let appearingCharacterIDs = try c.decodeIfPresent([UUID].self, forKey: .appearingCharacterIDs) ?? []
        let keyframe = try c.decodeIfPresent(String.self, forKey: .keyframeImageBase64)
        let endKeyframe = try c.decodeIfPresent(String.self, forKey: .endKeyframeImageBase64)
        let extraRefs = try c.decodeIfPresent([String].self, forKey: .extraReferenceImagesBase64) ?? []
        let camPreset = try c.decodeIfPresent(WuMindCameraMotionPreset.self, forKey: .cameraPreset)
        let transitionToNext = try c.decodeIfPresent(WuMindDramaTransitionStyle.self, forKey: .transitionToNext)
        let customTrim = try c.decodeIfPresent(Bool.self, forKey: .userDidCustomTrim) ?? false
        let duration = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 6.0
        let trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStartSeconds) ?? 0.0
        let trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEndSeconds)
        let engine = try c.decodeIfPresent(WuMindDramaVideoEngine.self, forKey: .preferredEngine) ?? .seedance
        let managedID = try c.decodeIfPresent(String.self, forKey: .preferredManagedModelID)
        let preferredResolution = try c.decodeIfPresent(WuMindDramaResolution.self, forKey: .preferredResolution)
        let preferredAudioMode = try c.decodeIfPresent(WuMindDramaAudioMode.self, forKey: .preferredAudioMode)
        let takes = try c.decodeIfPresent([WuMindShotTake].self, forKey: .takes) ?? []
        let activeTakeID = try c.decodeIfPresent(UUID.self, forKey: .activeTakeID)
        let subtitleEnabled = try c.decodeIfPresent(Bool.self, forKey: .subtitleEnabled) ?? true
        let voiceoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceoverEnabled) ?? true

        self.init(
            id: id,
            title: title,
            cameraFraming: framing,
            cameraMovement: movement,
            sceneSetting: sceneSetting,
            sceneGroup: sceneGroup,
            actionBeat: actionBeat,
            emotionTone: emotionTone,
            sfxCue: sfxCue,
            storyBeatTag: storyBeatTag,
            visualPrompt: visual,
            dialogue: dialogue,
            subtitleText: subtitleText,
            characterID: characterID,
            appearingCharacterIDs: appearingCharacterIDs,
            keyframeImageBase64: keyframe,
            endKeyframeImageBase64: endKeyframe,
            extraReferenceImagesBase64: extraRefs,
            cameraPreset: camPreset,
            transitionToNext: transitionToNext,
            userDidCustomTrim: customTrim,
            durationSeconds: duration,
            trimStartSeconds: trimStart,
            trimEndSeconds: trimEnd,
            preferredEngine: engine,
            preferredManagedModelID: managedID,
            preferredResolution: preferredResolution,
            preferredAudioMode: preferredAudioMode,
            takes: takes,
            activeTakeID: activeTakeID,
            subtitleEnabled: subtitleEnabled,
            voiceoverEnabled: voiceoverEnabled
        )
    }

    public var activeTake: WuMindShotTake? {
        if let activeTakeID, let match = takes.first(where: { $0.id == activeTakeID }) {
            return match
        }
        return takes.last
    }

    public var isRendered: Bool { activeTake != nil }

    public var trimmedDuration: Double {
        max(1.0, trimEndSeconds - trimStartSeconds)
    }

    /// Actual duration of the active rendered video take, falling back to storyboard timeline duration.
    public var effectiveClipDuration: Double {
        max(1.0, activeTake?.durationSeconds ?? durationSeconds)
    }

    /// True exported duration: preserves 100% of the rendered clip unless the user explicitly applied a custom trim.
    public var effectiveExportDuration: Double {
        let full = effectiveClipDuration
        if !userDidCustomTrim {
            return full
        }
        let clampedStart = max(0.0, min(full - 1.0, trimStartSeconds))
        let clampedEnd = max(clampedStart + 1.0, min(full, trimEndSeconds))
        return max(1.0, clampedEnd - clampedStart)
    }
}

public struct WuMindSubtitleCue: Equatable, Sendable {
    public let shotIndex: Int
    public let speakerName: String?
    public let text: String
    public let startSeconds: Double
    public let endSeconds: Double

    public init(shotIndex: Int, speakerName: String?, text: String, startSeconds: Double, endSeconds: Double) {
        self.shotIndex = shotIndex
        self.speakerName = speakerName
        self.text = text
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

public enum WuMindDramaBGMPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case suspensePulse
    case urbanCinema
    case warmAcoustic
    case sciFiAmbient
    case customAudio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "无配乐"
        case .suspensePulse: return "悬疑脉动"
        case .urbanCinema: return "都市电影"
        case .warmAcoustic: return "温暖抒情"
        case .sciFiAmbient: return "科幻氛围"
        case .customAudio: return "自定义音频"
        }
    }
}

public enum WuMindDramaExportPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard1080p30
    case smooth1080p60
    case ultra4K30

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard1080p30: return "1080P · 30fps 标准母版"
        case .smooth1080p60: return "1080P · 60fps 丝滑补帧"
        case .ultra4K30: return "4K · 30fps 超清母版"
        }
    }

    public var shortLabel: String {
        switch self {
        case .standard1080p30: return "1080P·30"
        case .smooth1080p60: return "1080P·60"
        case .ultra4K30: return "4K·30"
        }
    }
}

public struct WuMindShortDramaProject: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var seriesID: UUID
    public var seriesTitle: String
    public var episodeNumber: Int
    public var previousEpisodeSummary: String
    public var title: String
    public var premise: String
    public var genre: WuMindDramaGenre
    public var targetDurationSeconds: Int
    public var episodeSynopsis: String
    public var resolution: WuMindDramaResolution
    public var aspectRatio: WuMindDramaAspectRatio
    public var visualStyleAnchor: String
    public var autoLockCharacterPortraits: Bool
    public var sequentialContinuityMode: Bool
    public var audioMode: WuMindDramaAudioMode
    public var defaultManagedModelID: String?
    public var transitionStyle: WuMindDramaTransitionStyle
    public var subtitleStyle: WuMindDramaSubtitleStyle
    public var bgmTrackPreset: WuMindDramaBGMPreset
    public var bgmCustomFilename: String?
    public var bgmVolume: Double
    public var bgmAutoDucking: Bool
    public var kenBurnsEnabled: Bool
    public var showSafeAreaGuides: Bool
    public var exportPreset: WuMindDramaExportPreset
    public var characters: [WuMindDramaCharacter]
    public var shots: [WuMindDramaShot]
    public var globalSubtitlesEnabled: Bool
    public var globalVoiceoverEnabled: Bool
    public var totalGenerations: Int
    public var singleShotReshoots: Int
    public var estimatedTotalCostYuan: Double
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        seriesID: UUID? = nil,
        seriesTitle: String? = nil,
        episodeNumber: Int = 1,
        previousEpisodeSummary: String = "",
        title: String,
        premise: String,
        genre: WuMindDramaGenre = .suspense,
        targetDurationSeconds: Int = 60,
        episodeSynopsis: String = "",
        resolution: WuMindDramaResolution = .hd720,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16,
        visualStyleAnchor: String = "",
        autoLockCharacterPortraits: Bool = true,
        sequentialContinuityMode: Bool = true,
        audioMode: WuMindDramaAudioMode = .smartAuto,
        defaultManagedModelID: String? = nil,
        transitionStyle: WuMindDramaTransitionStyle = .hardCut,
        subtitleStyle: WuMindDramaSubtitleStyle = .dramaPill,
        bgmTrackPreset: WuMindDramaBGMPreset = .none,
        bgmCustomFilename: String? = nil,
        bgmVolume: Double = 0.28,
        bgmAutoDucking: Bool = true,
        kenBurnsEnabled: Bool = false,
        showSafeAreaGuides: Bool = false,
        exportPreset: WuMindDramaExportPreset = .standard1080p30,
        characters: [WuMindDramaCharacter],
        shots: [WuMindDramaShot],
        globalSubtitlesEnabled: Bool = true,
        globalVoiceoverEnabled: Bool = false,
        totalGenerations: Int = 0,
        singleShotReshoots: Int = 0,
        estimatedTotalCostYuan: Double = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.seriesID = seriesID ?? id
        let cleanSeriesTitle = (seriesTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.seriesTitle = cleanSeriesTitle.isEmpty ? title : cleanSeriesTitle
        self.episodeNumber = max(1, episodeNumber)
        self.previousEpisodeSummary = previousEpisodeSummary
        self.title = title
        self.premise = premise
        self.genre = genre
        self.targetDurationSeconds = max(30, min(180, targetDurationSeconds))
        self.episodeSynopsis = episodeSynopsis
        self.resolution = resolution
        self.aspectRatio = aspectRatio
        self.visualStyleAnchor = visualStyleAnchor
        self.autoLockCharacterPortraits = autoLockCharacterPortraits
        self.sequentialContinuityMode = sequentialContinuityMode
        self.audioMode = audioMode
        self.defaultManagedModelID = defaultManagedModelID
        self.transitionStyle = transitionStyle
        self.subtitleStyle = subtitleStyle
        self.bgmTrackPreset = bgmTrackPreset
        self.bgmCustomFilename = bgmCustomFilename
        self.bgmVolume = max(0.0, min(1.0, bgmVolume))
        self.bgmAutoDucking = bgmAutoDucking
        self.kenBurnsEnabled = kenBurnsEnabled
        self.showSafeAreaGuides = showSafeAreaGuides
        self.exportPreset = exportPreset
        self.characters = characters
        self.shots = shots
        self.globalSubtitlesEnabled = globalSubtitlesEnabled
        self.globalVoiceoverEnabled = globalVoiceoverEnabled
        self.totalGenerations = totalGenerations
        self.singleShotReshoots = singleShotReshoots
        self.estimatedTotalCostYuan = estimatedTotalCostYuan
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, seriesID, seriesTitle, episodeNumber, previousEpisodeSummary
        case title, premise, genre, targetDurationSeconds, episodeSynopsis, resolution, aspectRatio
        case visualStyleAnchor, autoLockCharacterPortraits, sequentialContinuityMode, audioMode, defaultManagedModelID, transitionStyle, subtitleStyle
        case bgmTrackPreset, bgmCustomFilename, bgmVolume, bgmAutoDucking, kenBurnsEnabled, showSafeAreaGuides, exportPreset
        case characters, shots, globalSubtitlesEnabled, globalVoiceoverEnabled
        case totalGenerations, singleShotReshoots, estimatedTotalCostYuan, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let title = try c.decode(String.self, forKey: .title)
        let seriesID = try c.decodeIfPresent(UUID.self, forKey: .seriesID) ?? id
        let seriesTitle = try c.decodeIfPresent(String.self, forKey: .seriesTitle) ?? title
        let episodeNumber = try c.decodeIfPresent(Int.self, forKey: .episodeNumber) ?? 1
        let previousEpisodeSummary = try c.decodeIfPresent(String.self, forKey: .previousEpisodeSummary) ?? ""
        let premise = try c.decode(String.self, forKey: .premise)
        let genre = try c.decodeIfPresent(WuMindDramaGenre.self, forKey: .genre) ?? .suspense
        let targetDuration = try c.decodeIfPresent(Int.self, forKey: .targetDurationSeconds) ?? 60
        let episodeSynopsis = try c.decodeIfPresent(String.self, forKey: .episodeSynopsis) ?? ""
        let resolution = try c.decodeIfPresent(WuMindDramaResolution.self, forKey: .resolution) ?? .hd720
        let aspectRatio = try c.decodeIfPresent(WuMindDramaAspectRatio.self, forKey: .aspectRatio) ?? .portrait9x16
        let styleAnchor = try c.decodeIfPresent(String.self, forKey: .visualStyleAnchor) ?? ""
        let autoLock = try c.decodeIfPresent(Bool.self, forKey: .autoLockCharacterPortraits) ?? true
        let sequentialMode = try c.decodeIfPresent(Bool.self, forKey: .sequentialContinuityMode) ?? true
        let globalSub = try c.decodeIfPresent(Bool.self, forKey: .globalSubtitlesEnabled) ?? true
        let globalVO = try c.decodeIfPresent(Bool.self, forKey: .globalVoiceoverEnabled) ?? false
        let audioMode = try c.decodeIfPresent(WuMindDramaAudioMode.self, forKey: .audioMode)
            ?? (globalVO ? .unifiedNeuralDubbing : .smartAuto)
        let defaultManagedID = try c.decodeIfPresent(String.self, forKey: .defaultManagedModelID)
        let transitionStyle = try c.decodeIfPresent(WuMindDramaTransitionStyle.self, forKey: .transitionStyle) ?? .hardCut
        let subtitleStyle = try c.decodeIfPresent(WuMindDramaSubtitleStyle.self, forKey: .subtitleStyle) ?? .dramaPill
        let bgmPreset = try c.decodeIfPresent(WuMindDramaBGMPreset.self, forKey: .bgmTrackPreset) ?? .none
        let bgmCustom = try c.decodeIfPresent(String.self, forKey: .bgmCustomFilename)
        let bgmVol = try c.decodeIfPresent(Double.self, forKey: .bgmVolume) ?? 0.28
        let bgmDuck = try c.decodeIfPresent(Bool.self, forKey: .bgmAutoDucking) ?? true
        let kenBurns = try c.decodeIfPresent(Bool.self, forKey: .kenBurnsEnabled) ?? false
        let safeGuides = try c.decodeIfPresent(Bool.self, forKey: .showSafeAreaGuides) ?? false
        let exportPreset = try c.decodeIfPresent(WuMindDramaExportPreset.self, forKey: .exportPreset) ?? .standard1080p30
        let characters = try c.decodeIfPresent([WuMindDramaCharacter].self, forKey: .characters) ?? []
        let shots = try c.decodeIfPresent([WuMindDramaShot].self, forKey: .shots) ?? []
        let totalGen = try c.decodeIfPresent(Int.self, forKey: .totalGenerations) ?? 0
        let reshoots = try c.decodeIfPresent(Int.self, forKey: .singleShotReshoots) ?? 0
        let cost = try c.decodeIfPresent(Double.self, forKey: .estimatedTotalCostYuan) ?? 0
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        let updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()

        self.init(
            id: id,
            seriesID: seriesID,
            seriesTitle: seriesTitle,
            episodeNumber: episodeNumber,
            previousEpisodeSummary: previousEpisodeSummary,
            title: title,
            premise: premise,
            genre: genre,
            targetDurationSeconds: targetDuration,
            episodeSynopsis: episodeSynopsis,
            resolution: resolution,
            aspectRatio: aspectRatio,
            visualStyleAnchor: styleAnchor,
            autoLockCharacterPortraits: autoLock,
            sequentialContinuityMode: sequentialMode,
            audioMode: audioMode,
            defaultManagedModelID: defaultManagedID,
            transitionStyle: transitionStyle,
            subtitleStyle: subtitleStyle,
            bgmTrackPreset: bgmPreset,
            bgmCustomFilename: bgmCustom,
            bgmVolume: bgmVol,
            bgmAutoDucking: bgmDuck,
            kenBurnsEnabled: kenBurns,
            showSafeAreaGuides: safeGuides,
            exportPreset: exportPreset,
            characters: characters,
            shots: shots,
            globalSubtitlesEnabled: globalSub,
            globalVoiceoverEnabled: globalVO,
            totalGenerations: totalGen,
            singleShotReshoots: reshoots,
            estimatedTotalCostYuan: cost,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    public func character(for shot: WuMindDramaShot) -> WuMindDramaCharacter? {
        guard let cid = shot.characterID else { return nil }
        return characters.first(where: { $0.id == cid })
    }
}

/// Core pure-Swift engine for WUMIND Short-Drama Studio v1:
/// storyboard structuring, selective single-shot reshoot with dialogue/voice lock,
/// A/B take comparison, drag-reorder/trim timeline math, and cost/consistency auditing.
public enum WuMindShortDramaEngine {

    public static func defaultVisualStyleAnchor(for genre: WuMindDramaGenre) -> String {
        switch genre {
        case .suspense:
            return "电影级写实摄影，冷蓝与暖琥珀高对比光影，35mm 镜头质感，全片色调与人物造型严格统一"
        case .urban:
            return "现代都市写实电影摄影，柔和自然侧光与干净景深，高端短剧质感，全片色调与人物造型严格统一"
        case .ancient:
            return "东方古风电影实拍质感，低饱和青金与烛火暖调，细腻服化道，全片色调与人物造型严格统一"
        case .romance:
            return "唯美写实电影摄影，柔和逆光与浅景深，温暖通透肤色，全片色调与人物造型严格统一"
        case .scifi:
            return "冷峻写实科幻电影摄影，金属与霓虹高反差光影，电影级颗粒，全片色调与人物造型严格统一"
        }
    }

    /// Evaluates Chinese dialogue speaking-rate budget against a shot's duration to prevent cut-off words and poor lip-sync.
    public static func dialogueSpeechAudit(dialogue: String, shotSeconds: Double) -> WuMindDialogueSpeechAudit {
        let clean = dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = max(2.0, shotSeconds)
        guard !clean.isEmpty else {
            return WuMindDialogueSpeechAudit(
                charCount: 0,
                estimatedSpeechSeconds: 0,
                targetShotSeconds: target,
                recommendedMinShotSeconds: max(4, Int(ceil(target))),
                isOverBudget: false,
                suggestedTTSSpeed: 1.0,
                warningMessage: nil
            )
        }
        let pauseScalars = CharacterSet(charactersIn: "，。！？；：、,…—-,.!?;:")
        var spokenCount = 0
        var pauseCount = 0
        for scalar in clean.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if pauseScalars.contains(scalar) {
                pauseCount += 1
            } else {
                spokenCount += 1
            }
        }
        let rawEst = Double(spokenCount) / 3.8 + Double(pauseCount) * 0.22 + 0.55
        let est = (rawEst * 10).rounded() / 10
        let recMin = max(5, Int(ceil(est + 0.5)))
        let over = est > target - 0.15
        let under = target >= est + 3.5
        let speed: Double = over ? min(1.28, max(1.0, est / max(1.5, target - 0.25))) : 1.0
        let roundedSpeed = (speed * 100).rounded() / 100
        let warning: String?
        if over {
            warning = "台词 \(spokenCount) 字约需 \(String(format: "%.1f", est))s，超过当前 \(String(format: "%.1f", target))s 镜头，建议延长至 \(recMin)s 或精简字数防漏词。"
        } else if under {
            let idealSec = max(5, Int(ceil(est + 1.0)))
            warning = "镜头时长 \(String(format: "%.0f", target))s 远长于台词（约 \(String(format: "%.1f", est))s），易拖慢语速或跑词；建议缩短至 \(idealSec)s 或补足台词。"
        } else {
            warning = nil
        }
        return WuMindDialogueSpeechAudit(
            charCount: spokenCount,
            estimatedSpeechSeconds: est,
            targetShotSeconds: target,
            recommendedMinShotSeconds: recMin,
            isOverBudget: over,
            isUnderBudget: under,
            suggestedTTSSpeed: roundedSpeed,
            warningMessage: warning
        )
    }

    /// Picks the smallest allowed upstream generation duration that covers the shot AND prevents truncating its dialogue
    /// or bloating short lines (e.g. a 6s shot with 5-char line on a [5, 10] model picks 5s instead of 10s).
    public static func recommendedGenerationDuration(
        for shot: WuMindDramaShot,
        allowedDurations: [Int],
        autoExtendForDialogue: Bool = true
    ) -> Int {
        let sorted = allowedDurations.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return max(5, Int(ceil(shot.durationSeconds))) }
        let audit = dialogueSpeechAudit(dialogue: shot.dialogue, shotSeconds: shot.durationSeconds)
        let needed = autoExtendForDialogue
            ? max(shot.durationSeconds, Double(audit.recommendedMinShotSeconds))
            : shot.durationSeconds
        let targetInt = max(1, Int(ceil(needed - 0.05)))
        if let covering = sorted.first(where: { $0 >= targetInt }) {
            // Avoid wasting credits & slowing speech on coarse ladders (e.g. [5, 10] for a 6s shot with a brief line).
            if autoExtendForDialogue,
               Double(covering) - shot.durationSeconds > 1.5,
               let lower = sorted.last(where: { $0 < targetInt }),
               Double(lower) >= audit.estimatedSpeechSeconds + 0.5,
               shot.durationSeconds - Double(lower) <= 1.5 {
                return lower
            }
            return covering
        }
        return sorted.last ?? targetInt
    }

    // MARK: - Scene Continuity, Multi-Cast Locking & Smart Transitions

    private static let canonicalSceneKeywords: [String] = [
        "咖啡馆", "咖啡厅", "咖啡店",
        "总控室", "总控中心", "值班室", "监控室",
        "办公室", "会议室", "工位", "大厅",
        "教室", "实验室", "图书馆", "操场", "校园",
        "卧室", "客厅", "厨房", "阳台", "书房",
        "病房", "诊室", "医院", "走廊",
        "餐厅", "酒馆", "酒吧", "茶馆",
        "车内", "车厢", "电梯", "天台", "街头", "街道", "雨夜街头", "地铁站", "机场", "海边", "公园", "宫殿", "庭院", "客栈", "观测站"
    ]

    /// Extracts a concise canonical location label so shots in the same physical room chain seamlessly.
    public static func normalizedSceneGroup(for shot: WuMindDramaShot) -> String {
        let explicit = shot.sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty {
            return String(explicit.prefix(16))
        }
        let haystack = "\(shot.sceneSetting) \(shot.visualPrompt)"
        for keyword in canonicalSceneKeywords where haystack.contains(keyword) {
            if isFlashbackShot(shot) && !keyword.contains("回忆") {
                return "回忆·\(keyword)"
            }
            return keyword
        }
        let cleanSetting = shot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSetting.isEmpty {
            let delimiters = CharacterSet(charactersIn: "，,。；;｜|、/\n")
            let first = cleanSetting.components(separatedBy: delimiters)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? cleanSetting
            let trimmed = String(first.prefix(14))
            return isFlashbackShot(shot) ? "回忆·\(trimmed)" : trimmed
        }
        return isFlashbackShot(shot) ? "回忆场次" : "主场景"
    }

    public static func isFlashbackShot(_ shot: WuMindDramaShot) -> Bool {
        let hay = "\(shot.title) \(shot.sceneGroup) \(shot.sceneSetting) \(shot.storyBeatTag) \(shot.visualPrompt.prefix(24))"
        return ["回忆", "闪回", "旧日", "多年前", "昔日", "往事", "当年"].contains(where: { hay.contains($0) })
    }

    public static func isSameScene(_ a: WuMindDramaShot, _ b: WuMindDramaShot) -> Bool {
        if isFlashbackShot(a) != isFlashbackShot(b) {
            return false
        }
        let ga = normalizedSceneGroup(for: a)
        let gb = normalizedSceneGroup(for: b)
        if ga == gb { return true }
        if ga.count >= 2 && gb.count >= 2 && (ga.contains(gb) || gb.contains(ga)) {
            return true
        }
        let stripPrefix: (String) -> String = { $0.replacingOccurrences(of: "回忆·", with: "") }
        let ca = stripPrefix(ga)
        let cb = stripPrefix(gb)
        for keyword in canonicalSceneKeywords {
            if ca.contains(keyword) && cb.contains(keyword) {
                return true
            }
        }
        return false
    }

    /// Resolves the exact cut transition between two adjacent shots:
    /// explicit per-shot override > explicit project default > smart scene-aware auto transition.
    public static func resolvedTransition(
        from current: WuMindDramaShot,
        to next: WuMindDramaShot,
        projectDefault: WuMindDramaTransitionStyle
    ) -> WuMindDramaTransitionStyle {
        if let override = current.transitionToNext, override != .smartAuto {
            return override
        }
        if projectDefault != .smartAuto && current.transitionToNext == nil {
            return projectDefault
        }
        if isFlashbackShot(current) != isFlashbackShot(next) {
            return .flashWhite
        }
        return isSameScene(current, next) ? .hardCut : .crossDissolve
    }

    /// Returns up to 3 deduplicated characters visible in frame (speaker first, then explicit co-stars,
    /// then any project cast member mentioned by name in title/visualPrompt/actionBeat).
    public static func appearingCharacters(
        in shot: WuMindDramaShot,
        project: WuMindShortDramaProject
    ) -> [WuMindDramaCharacter] {
        var result: [WuMindDramaCharacter] = []
        var seenIDs = Set<UUID>()
        func appendIfPresent(_ id: UUID?) {
            guard let id, !seenIDs.contains(id), result.count < 3,
                  let found = project.characters.first(where: { $0.id == id }) else { return }
            seenIDs.insert(id)
            result.append(found)
        }
        appendIfPresent(shot.characterID)
        for cid in shot.appearingCharacterIDs {
            appendIfPresent(cid)
        }
        let hay = "\(shot.title) \(shot.visualPrompt) \(shot.actionBeat)"
        for c in project.characters where result.count < 3 {
            let cleanName = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanName.count >= 2 && hay.contains(cleanName) {
                appendIfPresent(c.id)
            }
        }
        return result
    }

    /// Guards `polishCurrentScript` against reusing stale keyframe images/takes when a shot was rewritten into a different scene or cast.
    public static func isShotContentCompatibleForKeyframeReuse(
        old: WuMindDramaShot,
        new: WuMindDramaShot
    ) -> Bool {
        guard old.characterID == new.characterID else { return false }
        guard isSameScene(old, new) else { return false }
        let bigrams: (String) -> Set<String> = { raw in
            let chars = Array(raw.filter { !$0.isWhitespace && !"，。！？；：、,.!?;:「」“”\"()（）·".contains($0) })
            guard chars.count >= 2 else { return Set(chars.map { String($0) }) }
            var out = Set<String>()
            for i in 0..<(chars.count - 1) {
                out.insert(String([chars[i], chars[i + 1]]))
            }
            return out
        }
        let a = bigrams(old.visualPrompt)
        let b = bigrams(new.visualPrompt)
        guard !a.isEmpty, !b.isEmpty else { return false }
        let overlap = Double(a.intersection(b).count) / Double(min(a.count, b.count))
        return overlap >= 0.38
    }

    /// Computes realistic shot count and minimum cumulative duration budget for a target episode length.
    /// Removes the legacy 14-shot cap so 120s episodes get ~16 shots and 180s episodes get ~24 shots.
    public static func recommendedShotCountRange(
        for targetDurationSeconds: Int
    ) -> (minShots: Int, targetShots: Int, maxShots: Int, minTotalSeconds: Int) {
        let clamped = max(30, min(180, targetDurationSeconds))
        let avgShot = clamped >= 60 ? 7.5 : 6.0
        let targetShots = max(5, min(24, Int((Double(clamped) / avgShot).rounded())))
        let minShots = max(4, targetShots - 2)
        let maxShots = min(26, targetShots + 2)
        let minTotalSeconds = max(28, Int((Double(clamped) * 0.88).rounded()))
        return (minShots, targetShots, maxShots, minTotalSeconds)
    }

    public static func continuationShotsSystemPrompt(
        existingProject: WuMindShortDramaProject,
        remainingSeconds: Int,
        neededShots: Int
    ) -> String {
        let safeRemaining = max(12, min(140, remainingSeconds))
        let safeNeeded = max(2, min(16, neededShots))
        let castLines = existingProject.characters.map { c in
            "- 姓名：\(c.name)｜定位：\(c.roleSummary)｜固定外形：\(c.appearanceTag)｜voice：\(c.voicePreset.rawValue)"
        }.joined(separator: "\n")
        let sceneGroups = Array(Set(existingProject.shots.map { normalizedSceneGroup(for: $0) })).sorted()
        let lockedSceneRule = sceneGroups.count <= 2
            ? "必须继续严格留在【\(sceneGroups.joined(separator: " / "))】同一空间内，禁止擅自新增街头、校园、回忆闪回等新地点！"
            : "严格沿用既有场次标签，禁止无故跳场。"
        let tailShots = existingProject.shots.suffix(2).enumerated().map { idx, shot in
            let speaker = existingProject.character(for: shot)?.name ?? "旁白"
            return "  衔接镜\(idx + 1)（\(shot.title)｜场次：\(normalizedSceneGroup(for: shot))）：画面=\(shot.visualPrompt)｜动作=\(shot.actionBeat)｜\(speaker)台词=“\(shot.dialogue)”"
        }.joined(separator: "\n")
        return """
        你是爆款微短剧续写执行导演。当前剧集《\(sanitizedProjectTitle(existingProject.title))》已生成 \(existingProject.shots.count) 镜（约 \(Int(existingProject.shots.reduce(0.0) { $0 + $1.durationSeconds }.rounded())) 秒），尚未达到用户要求的目标时长。
        请**仅输出需要追加在末尾的后续新分镜 JSON**（不要重复已有镜头！）：
        1. 【时长与镜数硬性要求】：必须追加 **\(safeNeeded) 个新分镜**，每镜 `durationSeconds` 仅取 5、6、8 或 10（数字），追加镜头的 `durationSeconds` **累加总时长必须达到 \(safeRemaining - 6)~\(safeRemaining + 10) 秒**！
        2. 【空间忠实铁律】：\(lockedSceneRule)
        3. 【角色一致性】：必须原样沿用以下角色姓名与外形，禁止改名或换装：
        \(castLines)
        4. 【剧情无缝衔接】：紧接以下最后 2 镜继续升级冲突、制造反转，并在最后一镜给出强卡点尾钩：
        \(tailShots)
        5. 每镜写足 `title` / `storyBeatTag` / `sceneGroup` / `sceneSetting` / `framing` / `cameraMovement` / `cameraPreset` / `transitionToNext` / `actionBeat` / `visualPrompt`（60~120字）/ `characterName` / `appearingCharacters` / `dialogue`（5~6s 12~18字，8s 18~24字，10s 24~32字）/ `emotionTone` / `sfxCue` / `durationSeconds`。
        6. 只输出严格合法 JSON，不要任何解释文字：
        {
          "title": "\(sanitizedProjectTitle(existingProject.title))",
          "episodeSynopsis": "\(existingProject.episodeSynopsis)",
          "visualStyleAnchor": "\(existingProject.visualStyleAnchor)",
          "characters": [
            { "name": "原角色名", "roleSummary": "定位", "appearanceTag": "原固定外形", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "续镜标题",
              "storyBeatTag": "冲突升级",
              "sceneGroup": "\(sceneGroups.first ?? "主场景")",
              "sceneSetting": "延续上一镜光影与陈设",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "transitionToNext": "hardCut",
              "actionBeat": "动作与表情节拍",
              "visualPrompt": "60~120字电影级中文画面描述",
              "characterName": "原角色名",
              "appearingCharacters": ["原角色名"],
              "dialogue": "口语化中文台词",
              "emotionTone": "情绪与语气",
              "sfxCue": "环境音与音效",
              "durationSeconds": 8
            }
          ]
        }
        """
    }

    /// Appends continuation shots onto `base`, remapping character references by name onto `base.characters`
    /// so locked portraits and voice presets are preserved seamlessly.
    public static func mergeContinuationShots(
        into base: WuMindShortDramaProject,
        continuation: WuMindShortDramaProject
    ) -> WuMindShortDramaProject {
        var merged = base
        let normalize: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var charIDMap: [UUID: UUID] = [:]
        for contChar in continuation.characters {
            let key = normalize(contChar.name)
            if let existing = merged.characters.first(where: {
                let ek = normalize($0.name)
                return ek == key || (!key.isEmpty && (ek.contains(key) || key.contains(ek)))
            }) {
                charIDMap[contChar.id] = existing.id
            } else {
                merged.characters.append(contChar)
                charIDMap[contChar.id] = contChar.id
            }
        }
        var appendedShots: [WuMindDramaShot] = []
        for rawShot in continuation.shots {
            var s = rawShot
            if let cid = s.characterID {
                s.characterID = charIDMap[cid] ?? merged.characters.first?.id
            }
            s.appearingCharacterIDs = s.appearingCharacterIDs.compactMap { charIDMap[$0] }.reduce(into: [UUID]()) { acc, uid in
                if merged.characters.contains(where: { $0.id == uid }) && !acc.contains(uid) && acc.count < 3 {
                    acc.append(uid)
                }
            }
            s.preferredEngine = merged.shots.first?.preferredEngine ?? s.preferredEngine
            if s.preferredManagedModelID == nil {
                s.preferredManagedModelID = merged.defaultManagedModelID
            }
            appendedShots.append(s)
        }
        merged.shots.append(contentsOf: appendedShots)
        merged.updatedAt = Date()
        return merged
    }

    public static func storyboardSystemPrompt(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        return """
        你是国内头部爆款微短剧（红果 / 抖音 / 可灵 / 即梦标准）总导演与分镜编剧。请将用户创意撰写成一部剧情完整、冲突密集、人物立得住、台词精准贴合时长、且空间场景严格连贯适合手机端沉浸观看的 \(aspectRatio.label) 分集短剧脚本。
        核心硬性要求：
        1. 【时长与镜数硬性指标（绝对不可偷工减料）】：目标总时长 **\(clampedDuration) 秒**，共 **\(budget.targetShots) 个分镜**（不少于 \(budget.minShots) 个，不超过 \(budget.maxShots) 个）；每镜 `durationSeconds` 仅取 5、6、8 或 10（数字）；**所有分镜 `durationSeconds` 累加总时长必须达到 \(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**！严禁只输出 8 个镜头应付 \(clampedDuration) 秒需求！
        2. 严格按四幕爆款结构编排（必须在 storyBeatTag 标明）：黄金钩子(开场3秒炸裂) → 悬念推进 → 冲突升级 → 高潮反转 → 卡点尾钩。
        3. 【空间忠实与场次连续铁律（最高优先级）】：
           - 若用户创意指定了单一地点（如“都在咖啡馆内”“就在办公室”），100% 的镜头必须留在同一室内空间，通过全景/中景/近景/过肩/道具特写切换制造电影节奏，绝对禁止擅自编造街头、校园、回忆闪回等额外场景！
           - 若剧情确实需要换场，整集最多不超过 2 个场次；同一地点所有镜头的 `sceneGroup` 字段必须写完全一致的短标签（如 `"咖啡馆"`）；跨场或回忆切换必须在上一镜 `transitionToNext` 标明（同场写 `hardCut`，跨场写 `crossDissolve`，回忆闪回写 `flashWhite`）。
        4. 给出 `episodeSynopsis`（60~100字分集故事大纲，交代起承转合）和全片统一的 `visualStyleAnchor`（摄影机/镜头质感/主辅色温/光影风格）。
        5. 设定 2~4 位核心角色，严禁使用“主角A/对手B/路人甲”等占位名，必须起真实贴合题材的中文姓名！每位角色 `appearanceTag` 必须精确到：年龄、脸型五官特征、固定发型发色、固定服装颜色款式材质、标志性配饰（禁止跨镜换装变脸）。
        6. 严禁照搬示例剧情或复述“围绕xxx推进”等模板句！必须紧扣用户创意展开具象场景细节、潜台词冲突与情绪递进。每个镜头必须详尽专业，严禁敷衍一句话！必须包含以下全部字段：
           - `title`：简洁镜头名（不要带“第N镜·”前缀，如"推门重逢"）
           - `storyBeatTag`：黄金钩子 / 悬念推进 / 冲突升级 / 高潮反转 / 卡点尾钩
           - `sceneGroup`：短场次标签（同地点所有镜头严格相同，如 `"咖啡馆"`）
           - `sceneSetting`：具体地点、时间天气、主辅光源与色温氛围（20~40字，同场保持光影一致）
           - `framing`：远景 / 全景 / 中景 / 近景 / 特写
           - `cameraMovement`：具体运镜方式描述
           - `cameraPreset`：仅可取 staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom
           - `transitionToNext`：衔接下一镜的转场，仅取 `hardCut`（同场）/ `crossDissolve`（跨场）/ `dipToBlack` / `flashWhite`（回忆闪回）
           - `actionBeat`：起→承→转肢体动作、眼神与微表情节拍，确保说话镜人物正对或微侧面对镜头、嘴唇清晰可见（30~60字）
           - `visualPrompt`：60~120字可直接投喂可灵/即梦/Wan/Sora 的电影级中文画面描述（含画幅构图、景深、光影、服装连续性、人物口型朝向与同场背景陈设一致）
           - `characterName`：出镜说话角色名
           - `appearingCharacters`：本镜画面内可见的全部角色姓名数组（如 `["林岚","陈默"]`，单人镜写1人，最多3人）
           - `dialogue`：极具冲突感与潜台词的口语化中文台词，【严格控字数防漏词与拖慢】：5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字；情绪停顿自然，禁止过短拖慢语速，也禁止超长吞字！
           - `emotionTone`：说话情绪与语气指导（如"强装镇定却眼眶微红，语尾微颤"）
           - `sfxCue`：环境声与动作音效设计（如"暴雨拍打落地窗 + 低频心跳声 + 玻璃碎裂"）
           - `durationSeconds`：5、6、8 或 10（数字类型）
        7. 只输出严格合法的 JSON，不要任何解释文字、思考过程或多余说明。JSON 示例：
        {
          "title": "深夜值班室",
          "episodeSynopsis": "暴雨夜主控长发现异常断联日志的工号竟是巡检员，对峙中揭开循环真相。",
          "visualStyleAnchor": "电影级写实摄影，冷蓝与暖琥珀高对比光影，35mm 镜头质感，肤色自然真实，全片色调与服化道严格统一",
          "characters": [
            { "name": "林岚", "roleSummary": "主控值班长", "appearanceTag": "28岁中国女性，鹅蛋脸丹凤眼，乌黑高马尾，左耳小银钉，深蓝防雨战术夹克内搭炭灰高领针织衫", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "暴雨告警",
              "storyBeatTag": "黄金钩子",
              "sceneGroup": "总控室",
              "sceneSetting": "凌晨两点，玻璃幕墙总控中心，窗外暴雨倾盆，红色告警灯频闪映射冷蓝控制台",
              "framing": "近景",
              "cameraMovement": "缓慢推镜聚焦眼神",
              "cameraPreset": "slowPushIn",
              "transitionToNext": "hardCut",
              "actionBeat": "林岚猛然抬头盯住屏幕，手指按停闪烁告警键，微侧身正面迎向镜头急促开口，唇部清晰可见",
              "visualPrompt": "\(aspectRatio.shortLabel) 电影级写实画面，35mm 浅景深，身穿深蓝防雨战术夹克的28岁中国女性林岚坐在总控台前，冷蓝屏光与红色警报光交错打亮五官，她乌黑高马尾整洁，眼神震惊锐利，微侧正面面对镜头张口说话，嘴唇动作清晰自然，背景雨水沿落地窗滑落。",
              "characterName": "林岚",
              "appearingCharacters": ["林岚"],
              "dialogue": "凌晨两点，三号站的链路，刚被人手动掐断了。",
              "emotionTone": "压抑震惊，语气急促坚定",
              "sfxCue": "暴雨撞击玻璃窗 + 刺耳警报蜂鸣 + 低频心跳骤起",
              "durationSeconds": 6
            }
          ]
        }
        voice 仅可取：warmFemale / brightFemale / steadyMale / deepMale / narrator。
        """
    }

    public static func scriptImportSystemPrompt(
        rawScript: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        let trimmed = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cappedScript = trimmed.count > 10_000 ? String(trimmed.prefix(10_000)) : trimmed
        return """
        你是专业影视分镜统筹与执行导演。用户提供了一份【现有剧本 / 小说节选 / 对白稿】，请将其忠实拆解为可直接拍摄的 \(aspectRatio.label) 结构化分镜脚本 JSON。
        绝对忠实原则（最高优先级）：
        1. 严禁篡改原故事走向、严禁删减关键情节、严禁替换或捏造人物姓名（严格保留原文中的角色名称，严禁改成“主角A/对手B”）。
        2. 尽量原封不动保留原文台词！若单句台词过长超过单镜自然语速，只允许拆分为相邻两镜衔接，不要重写台词含义。
        3. 【空间忠实原则】：严格忠实于原文发生地点！若原文发生在单一场景（如咖啡馆），全部镜头必须保持相同的 `sceneGroup`，禁止擅自增加街头/校园/回忆闪回等原文没有的外景。
        4. 【时长与镜数要求】：拆解目标总时长 **\(clampedDuration) 秒**（建议共 **\(budget.targetShots) 个分镜**，不少于 \(budget.minShots) 个，所有分镜 `durationSeconds` 累加总时长达到 **\(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**；若原文较短，可在不篡改台词和地点的前提下适当拆分动作/反应/空镜特写，严禁偷工减料只输出 8 镜）。
        5. 若原文缺少画面描述、运镜、景别、光影或音效，请以专业导演标准补齐全部拍摄细节字段：
           - `storyBeatTag`：黄金钩子 / 悬念推进 / 冲突升级 / 高潮反转 / 卡点尾钩
           - `sceneGroup`：短场次标签（同地点保持完全一致，如 `"咖啡馆"`）
           - `sceneSetting`：具体地点、时间天气、主辅光源与色温氛围（20~40字）
           - `framing`：远景 / 全景 / 中景 / 近景 / 特写
           - `cameraMovement`：具体运镜方式描述
           - `cameraPreset`：仅可取 staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom
           - `transitionToNext`：仅可取 `hardCut`（同场）/ `crossDissolve`（跨场）/ `dipToBlack` / `flashWhite`（回忆闪回）
           - `actionBeat`：起→承→转肢体动作、眼神与微表情节拍，说话镜确保嘴唇清晰面向镜头（30~60字）
           - `visualPrompt`：60~120字电影级中文画面描述（含 \(aspectRatio.shortLabel) 构图、景深、光影、服装连续性与口型朝向）
           - `appearingCharacters`：本镜画面内可见的全部角色姓名数组（最多3人）
           - `emotionTone`：说话情绪与语气指导
           - `sfxCue`：环境声与动作音效设计
           - `durationSeconds`：仅取 5、6、8 或 10（数字类型），参考单集目标约 \(clampedDuration) 秒及题材「\(genre.rawValue)」。
        6. 为每位出场角色生成严谨的 `appearanceTag`（年龄/脸型五官/固定发型/固定服装材质颜色/配饰）与合适的 `voice`（warmFemale / brightFemale / steadyMale / deepMale / narrator）。
        7. 字符串内部引用请用「」或“”，禁止未转义英文双引号 `"`，只输出严格合法的 JSON，不要任何解释文字。
        {
          "title": "从剧本提取的剧名",
          "episodeSynopsis": "60~100字忠实概括原文情节",
          "visualStyleAnchor": "统一摄影风格、镜头质感与光影色温",
          "characters": [
            { "name": "原角色名", "roleSummary": "角色定位", "appearanceTag": "固定外形与服装", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "简洁镜头名",
              "storyBeatTag": "黄金钩子",
              "sceneGroup": "主场景",
              "sceneSetting": "地点时间光影",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "transitionToNext": "hardCut",
              "actionBeat": "动作与表情节拍",
              "visualPrompt": "60~120字电影级中文画面描述",
              "characterName": "原角色名",
              "appearingCharacters": ["原角色名"],
              "dialogue": "保留原文台词",
              "emotionTone": "情绪与语气",
              "sfxCue": "环境音与音效",
              "durationSeconds": 6
            }
          ]
        }

        用户提供的原始剧本：
        \(cappedScript)
        """
    }

    public static func scriptPolishSystemPrompt(
        for project: WuMindShortDramaProject,
        targetDurationOverride: Int? = nil
    ) -> String {
        let draft = exportScriptMarkdown(for: project)
        let targetSec = max(30, min(180, targetDurationOverride ?? project.targetDurationSeconds))
        let budget = recommendedShotCountRange(for: targetSec)
        let targetShots = max(project.shots.count, budget.targetShots)
        let existingGroups = Array(Set(project.shots.map { normalizedSceneGroup(for: $0) })).sorted()
        let lockedSceneRule = existingGroups.count <= 2
            ? "现有草稿主要位于【\(existingGroups.joined(separator: " / "))】，扩写必须严格留在该空间内，通过景别切换、走位、眼神拉扯、道具特写扩充细节，绝对禁止擅自编造街头、校园、回忆闪回等原草稿没有的新地点！"
            : "扩写必须忠实沿用原草稿的场次地点（最多保留 2 个核心地点），同一地点 `sceneGroup` 必须完全一致，禁止无故频繁跳场。"
        return """
        你是爆款微短剧剧本精修总导演。请紧扣原始创意「\(project.premise)」，把下面的剧本草稿全面扩写升级为专业电影级拍摄脚本：
        1. 【空间忠实铁律】：\(lockedSceneRule)
        2. 【时长与镜数硬性指标】：目标总时长 **\(targetSec) 秒**，输出 **\(targetShots) 个分镜**（不少于 \(max(project.shots.count, budget.minShots)) 个，每镜 `durationSeconds` 仅取 5、6、8 或 10）；**所有分镜 `durationSeconds` 累加总时长必须达到 \(budget.minTotalSeconds)~\(targetSec + 12) 秒**，严禁停留在 60 秒或 8 镜！
        3. 若草稿中存在“主角A/对手B”等通用占位名，必须改为真实贴合题材的中文姓名，并同步更新每一镜的 `characterName`、`appearingCharacters` 与 `visualPrompt`。严禁照搬模板句或敷衍缩写！
        4. 补强 `episodeSynopsis`（60~100字完整起承转合）与每位角色严谨的 `appearanceTag`（年龄/脸型五官/发型/固定服装材质颜色/配饰）。
        5. 每一镜必须写足：
           - `storyBeatTag`（黄金钩子/悬念推进/冲突升级/高潮反转/卡点尾钩）
           - `sceneGroup`（同地点完全一致的短标签，如 `"咖啡馆"`）
           - `sceneSetting`（20~40字，同场保持一致的室内陈设/主辅光源与色温）
           - `transitionToNext`（同场 `hardCut`，跨场 `crossDissolve`，回忆闪回 `flashWhite`）
           - `appearingCharacters`（本镜可见的全部角色姓名数组，如 `["许知夏","陆景川"]`，最多3人）
           - `actionBeat`（30~60字，起承转具体肢体动作、眼神与微表情，确保嘴唇清晰面向镜头）
           - `visualPrompt`（60~120字电影级中文画面描述，可直接投喂视频模型）
           - `emotionTone`（具体语气与情绪张力）
           - `sfxCue`（真实环境音与动作音效层次）
        6. 【严控台词防漏词与拖慢】：5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字，台词必须口语化、有冲突、有潜台词，既不拖慢语速也不吞字。
        7. 总时长目标约 \(targetSec) 秒，\(project.aspectRatio.label) 画幅。
        8. 字符串内部引用请用「」或“”，禁止出现未转义英文双引号 `"`，不要任何解释文字。严格按以下 JSON 字段输出：
        {
          "title": "剧名",
          "episodeSynopsis": "本集大纲",
          "visualStyleAnchor": "统一画风锚点",
          "characters": [
            { "name": "角色姓名", "roleSummary": "定位", "appearanceTag": "固定外形与服装", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "镜头短标题",
              "storyBeatTag": "黄金钩子",
              "sceneGroup": "咖啡馆",
              "sceneSetting": "地点时间光影",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "transitionToNext": "hardCut",
              "actionBeat": "动作与微表情节拍",
              "visualPrompt": "60~120字电影级画面描述",
              "characterName": "角色姓名",
              "appearingCharacters": ["角色姓名"],
              "dialogue": "口语化中文台词",
              "emotionTone": "情绪与语气",
              "sfxCue": "环境音与音效",
              "durationSeconds": 6
            }
          ]
        }
        voice 仅可取：warmFemale / brightFemale / steadyMale / deepMale / narrator；cameraPreset 仅可取：staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom。

        原始创意：\(project.premise)
        现有草稿：
        \(draft)
        """
    }

    /// Generates a strict continuation prompt for Episode N+1, preserving locked cast, visual style anchor,
    /// and picking up seamlessly from the previous episode's cliffhanger.
    public static func nextEpisodeSystemPrompt(
        previousEpisode: WuMindShortDramaProject,
        nextEpisodeNumber: Int,
        directionHint: String,
        targetDurationSeconds: Int,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        let rosterLines = previousEpisode.characters.map { c in
            "- 姓名：\(c.name)｜定位：\(c.roleSummary)｜固定外形（禁止改动）：\(c.appearanceTag)｜voice：\(c.voicePreset.rawValue)"
        }.joined(separator: "\n")
        let tailShots = previousEpisode.shots.suffix(2).enumerated().map { idx, shot in
            let speaker = previousEpisode.character(for: shot)?.name ?? "旁白"
            return "  结尾镜\(idx + 1)（\(shot.title)）：画面=\(shot.visualPrompt)｜动作=\(shot.actionBeat)｜\(speaker)台词=“\(shot.dialogue)”"
        }.joined(separator: "\n")
        let cleanDirection = directionHint.trimmingCharacters(in: .whitespacesAndNewlines)
        let directionBlock = cleanDirection.isEmpty
            ? "自由承接上集尾钩并制造更强反转，结尾再次留下强悬念引出下一集。"
            : "本集指定剧情走向：\(cleanDirection)"

        return """
        你是国内头部爆款连续微短剧总导演与分镜编剧。请紧接上一集结尾，创作《\(sanitizedProjectTitle(previousEpisode.seriesTitle))》第 \(nextEpisodeNumber) 集的完整分镜剧本（\(aspectRatio.label)）。
        【上集衔接信息】
        - 上集标题：《\(sanitizedProjectTitle(previousEpisode.title))》（第 \(previousEpisode.episodeNumber) 集）
        - 上集大纲：\(previousEpisode.episodeSynopsis.isEmpty ? previousEpisode.premise : previousEpisode.episodeSynopsis)
        - 统一画风锚点（严格延续）：\(previousEpisode.visualStyleAnchor.isEmpty ? defaultVisualStyleAnchor(for: previousEpisode.genre) : previousEpisode.visualStyleAnchor)
        - 锁定角色名单（姓名/外形/音色必须一字不差沿用，禁止换脸换装）：
        \(rosterLines)
        - 上集最后 2 镜悬念尾钩：
        \(tailShots)
        - \(directionBlock)

        【本集硬性要求】
        1. 【时长与镜数硬性指标】：目标总时长 **\(clampedDuration) 秒**，共 **\(budget.targetShots) 个分镜**（不少于 \(budget.minShots) 个，每镜 `durationSeconds` 仅取数字 5、6、8 或 10）；**所有分镜 `durationSeconds` 累加总时长必须达到 \(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**！
        2. 开场第 1 镜必须直接承接上集末尾危机/对白，3 秒抓人。
        3. 【严控台词防漏词与拖慢】：5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字，禁止过短导致拖慢语速，也禁止过长导致吞字。
        4. `title` 为简洁本集副标题（不要带"第X集"或逗号），每镜 `title` 不要带"第N镜·"前缀。
        5. 字符串内部引用请用「」或“”，禁止出现未转义英文双引号 `"`，不要任何解释文字。严格按以下 JSON 字段输出：
        {
          "title": "本集副标题",
          "episodeSynopsis": "本集大纲",
          "visualStyleAnchor": "统一画风锚点",
          "characters": [
            { "name": "角色姓名", "roleSummary": "定位", "appearanceTag": "固定外形与服装", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "镜头短标题",
              "storyBeatTag": "黄金钩子",
              "sceneSetting": "地点时间光影",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "actionBeat": "动作与微表情节拍",
              "visualPrompt": "60~120字电影级画面描述",
              "characterName": "角色姓名",
              "dialogue": "口语化中文台词",
              "emotionTone": "情绪与语气",
              "sfxCue": "环境音与音效",
              "durationSeconds": 6
            }
          ]
        }
        voice 仅可取：warmFemale / brightFemale / steadyMale / deepMale / narrator；cameraPreset 仅可取：staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom。
        """
    }

    /// Trims whitespace and trailing punctuation from generated or fallback drama titles.
    public static func sanitizedProjectTitle(_ raw: String) -> String {
        let trailingPunctuation = CharacterSet(charactersIn: "，,。.;；:：!！?？、~～-— ")
        let clean = raw.trimmingCharacters(in: trailingPunctuation.union(.whitespacesAndNewlines))
        if clean.isEmpty {
            return "未命名短剧"
        }
        return clean
    }

    /// Strips redundant leading shot numbering prefixes such as "第 1 镜 ·", "第1镜·", "镜01 -", "01 ·".
    public static func strippedShotTitle(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:第\s*\d+\s*镜|镜\s*\d+|\d{1,3})\s*[·•:：\-—\s]+"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for _ in 0..<3 {
                let range = NSRange(value.startIndex..<value.endIndex, in: value)
                guard let match = regex.firstMatch(in: value, options: [], range: range),
                      match.range.location == 0,
                      let swiftRange = Range(match.range, in: value) else {
                    break
                }
                value.removeSubrange(swiftRange)
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return value
    }

    /// Returns a clean editorial shot header like "01 · 开场钩子" without duplicate numbering.
    public static func formattedShotHeader(title: String, index: Int) -> String {
        let clean = strippedShotTitle(title)
        return String(format: "%02d · %@", index + 1, clean.isEmpty ? "分镜" : clean)
    }

    public static func parseStoryboard(
        from rawOutput: String,
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        defaultEngine: WuMindDramaVideoEngine = .seedance
    ) -> WuMindShortDramaProject {
        parseStoryboardStrict(
            from: rawOutput,
            premise: premise,
            genre: genre,
            targetDurationSeconds: targetDurationSeconds,
            defaultEngine: defaultEngine
        ) ?? fallbackProject(
            premise: premise,
            genre: genre,
            targetDurationSeconds: targetDurationSeconds,
            defaultEngine: defaultEngine
        )
    }

    /// Strict parser that returns nil when the AI response cannot be decoded into at least 1 real shot.
    /// Prevents silent overwrite with generic "主角A / 对手B" placeholder fallbacks.
    public static func parseStoryboardStrict(
        from rawOutput: String,
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        defaultEngine: WuMindDramaVideoEngine = .seedance
    ) -> WuMindShortDramaProject? {
        let cleaned = extractJSONObject(from: rawOutput)
        guard !cleaned.isEmpty,
              let data = cleaned.data(using: .utf8) else {
            return nil
        }

        let decoded: RawDramaPayload
        if let fast = try? JSONDecoder().decode(RawDramaPayload.self, from: data),
           let fastShots = fast.shots, !fastShots.isEmpty {
            decoded = fast
        } else if let flexible = parseFlexibleRawPayload(from: data),
                  let flexShots = flexible.shots, !flexShots.isEmpty {
            decoded = flexible
        } else {
            return nil
        }
        guard let rawShots = decoded.shots, !rawShots.isEmpty else {
            return nil
        }

        var characters: [WuMindDramaCharacter] = (decoded.characters ?? []).compactMap { c in
            let name = (c.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let voice = WuMindDramaVoicePreset(rawValue: c.voice ?? "") ?? .steadyMale
            return WuMindDramaCharacter(
                name: name,
                roleSummary: (c.roleSummary ?? "核心角色").trimmingCharacters(in: .whitespacesAndNewlines),
                appearanceTag: (c.appearanceTag ?? "现代写实电影造型").trimmingCharacters(in: .whitespacesAndNewlines),
                voicePreset: voice
            )
        }
        if characters.isEmpty {
            characters = [
                WuMindDramaCharacter(
                    name: "主角",
                    roleSummary: "第一视角主角",
                    appearanceTag: "30岁东亚青年，深色风衣，眼神克制锐利",
                    voicePreset: .steadyMale
                )
            ]
        }

        let shots: [WuMindDramaShot] = rawShots.enumerated().map { idx, item in
            let rawTitle = (item.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? ""
            let cleanTitle = strippedShotTitle(rawTitle)
            let title = cleanTitle.isEmpty ? "分镜" : cleanTitle
            let framing = WuMindDramaCameraFraming.detect(in: item.framing ?? "") ?? .medium
            let movement = (item.cameraMovement?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? "稳态推镜"
            let camPreset = item.cameraPreset.flatMap { WuMindCameraMotionPreset(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let sceneSetting = (item.sceneSetting ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sceneGroup = (item.sceneGroup ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let actionBeat = (item.actionBeat ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let emotionTone = (item.emotionTone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sfxCue = (item.sfxCue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let storyBeatTag = (item.storyBeatTag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let visual = (item.visualPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? "电影感构图，\(premise)"
            let dialogue = (item.dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dur = max(4.0, min(15.0, item.durationSeconds ?? 6.0))
            let matchedChar = characters.first(where: {
                guard let name = item.characterName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return false }
                return $0.name == name || $0.name.contains(name) || name.contains($0.name)
            }) ?? characters.first
            var appearingIDs: [UUID] = []
            if let names = item.appearingCharacters {
                for rawName in names {
                    let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanName.isEmpty else { continue }
                    if let found = characters.first(where: { $0.name == cleanName || $0.name.contains(cleanName) || cleanName.contains($0.name) }),
                       !appearingIDs.contains(found.id) {
                        appearingIDs.append(found.id)
                    }
                    if appearingIDs.count >= 3 { break }
                }
            }
            let transitionToNext = item.transitionToNext.flatMap { raw -> WuMindDramaTransitionStyle? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return WuMindDramaTransitionStyle(rawValue: trimmed)
            }

            return WuMindDramaShot(
                title: title,
                cameraFraming: framing,
                cameraMovement: movement,
                sceneSetting: sceneSetting,
                sceneGroup: sceneGroup,
                actionBeat: actionBeat,
                emotionTone: emotionTone,
                sfxCue: sfxCue,
                storyBeatTag: storyBeatTag,
                visualPrompt: visual,
                dialogue: dialogue,
                subtitleText: dialogue,
                characterID: matchedChar?.id,
                appearingCharacterIDs: appearingIDs,
                cameraPreset: camPreset,
                transitionToNext: transitionToNext,
                durationSeconds: dur,
                preferredEngine: defaultEngine
            )
        }

        let rawProjectTitle = (decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? naturalTitleClause(from: premise)
        let title = sanitizedProjectTitle(rawProjectTitle)
        let synopsis = (decoded.episodeSynopsis ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let styleAnchor = (decoded.visualStyleAnchor?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? defaultVisualStyleAnchor(for: genre)

        return WuMindShortDramaProject(
            title: title,
            premise: premise,
            genre: genre,
            targetDurationSeconds: targetDurationSeconds,
            episodeSynopsis: synopsis,
            visualStyleAnchor: styleAnchor,
            autoLockCharacterPortraits: true,
            sequentialContinuityMode: true,
            audioMode: .smartAuto,
            transitionStyle: .smartAuto,
            characters: characters,
            shots: shots
        )
    }

    /// Ready-to-edit 36-second 6-shot vertical short drama template so users can immediately test
    /// timeline trimming, dragging, voice/subtitle tracks, and single-shot reshoot UX.
    public static func sampleVerticalDrama(
        defaultEngine: WuMindDramaVideoEngine = .seedance
    ) -> WuMindShortDramaProject {
        let lin = WuMindDramaCharacter(
            name: "林岚",
            roleSummary: "主控值班长",
            appearanceTag: "28岁中国女性，鹅蛋脸丹凤眼，乌黑高马尾，左耳银色耳钉，身穿深蓝防雨战术外套内搭炭灰高领针织衫，冷峻专注",
            voicePreset: .brightFemale
        )
        let chen = WuMindDramaCharacter(
            name: "陈默",
            roleSummary: "夜间巡检员",
            appearanceTag: "32岁中国男性，轮廓冷硬浓眉，利落短寸头，身穿纯黑机能立领夹克配深灰工装裤，神色克制",
            voicePreset: .deepMale
        )

        let shots: [WuMindDramaShot] = [
            WuMindDramaShot(
                title: "第1镜·暴雨告警",
                cameraFraming: .wide,
                cameraMovement: "低机位缓推",
                visualPrompt: "9:16 竖屏电影感，暴雨夜玻璃幕墙监控中心，红色告警光映在深蓝外套女子侧脸，雨滴顺玻璃滑落，高对比冷暖光影",
                dialogue: "凌晨两点零七分，三号站整条链路突然归零。",
                characterID: lin.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
            WuMindDramaShot(
                title: "第2镜·孤身抵近",
                cameraFraming: .medium,
                cameraMovement: "手持跟拍",
                visualPrompt: "9:16 竖屏悬疑质感，潮湿走廊应急绿灯闪烁，穿黑色机能夹克的男子提着手电快步走近机房铁门",
                dialogue: "我刚到门口，锁是开着的，里面还有人。",
                characterID: chen.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
            WuMindDramaShot(
                title: "第3镜·异常波形",
                cameraFraming: .extremeCloseUp,
                cameraMovement: "快切推焦",
                visualPrompt: "9:16 竖屏微距特写，监控大屏跳动的波形曲线与突然弹出的匿名登录日志，蓝红反光清晰锐利",
                dialogue: "别开门！操作工号……写的是你自己的名字。",
                characterID: lin.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
            WuMindDramaShot(
                title: "第4镜·对峙转折",
                cameraFraming: .medium,
                cameraMovement: "环绕慢推",
                visualPrompt: "9:16 竖屏电影级光影，昏暗铁门前男子缓缓抬头直视走廊监控镜头，手电光从下颌向上打亮半张脸，气氛极度紧绷",
                dialogue: "林岚，你确定现在坐在总控室里的，是真正的你吗？",
                characterID: chen.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
            WuMindDramaShot(
                title: "第5镜·镜中倒影",
                cameraFraming: .closeUp,
                cameraMovement: "慢速拉焦",
                visualPrompt: "9:16 竖屏近景，监控室玻璃反光里女子缓缓回头，身后屏幕闪烁第二份值班日志，冷蓝霓虹映出微颤眼神",
                dialogue: "这份排班表，怎么多出来一张明天凌晨的签名？",
                characterID: lin.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
            WuMindDramaShot(
                title: "第6镜·反转黑屏",
                cameraFraming: .extremeCloseUp,
                cameraMovement: "急推定格",
                visualPrompt: "9:16 竖屏悬疑尾镜，铁门缝隙缓缓推开一道强白光，手机屏幕弹出新消息『欢迎回到第7次循环』，电影暗角收尾",
                dialogue: "倒计时重启——这一次，别再相信总控台。",
                characterID: chen.id,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            ),
        ]

        return WuMindShortDramaProject(
            title: "深夜值班室的秘密",
            premise: "暴雨夜监控中心突然断联，值班长发现篡改日志的工号竟是巡检员，却在反光里看到明天的自己。",
            genre: .suspense,
            targetDurationSeconds: 36,
            visualStyleAnchor: defaultVisualStyleAnchor(for: .suspense),
            autoLockCharacterPortraits: true,
            audioMode: .smartAuto,
            characters: [lin, chen],
            shots: shots
        )
    }

    /// Generates a clean studio canonical portrait (`定妆照`) prompt to lock a character's face & outfit across all shots.
    public static func characterPortraitPrompt(
        for character: WuMindDramaCharacter,
        project: WuMindShortDramaProject
    ) -> String {
        let style = project.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStyle = style.isEmpty ? defaultVisualStyleAnchor(for: project.genre) : style
        return "3:4 竖版角色定妆照，影视级真人写实人像摄影，正面微侧半身胸部以上构图，面部五官清晰立体、眼神有戏。角色「\(character.name)」（\(character.roleSummary)）：\(character.appearanceTag)。画面风格：\(resolvedStyle)。柔和干净的中性浅灰影棚背景，无文字、无水印、无边框、无多人。单人单头自然解剖比例，禁止双头、双面脸或五官畸形。"
    }

    /// Generates a 9:16 vertical first-frame keyframe prompt via `image_edit` to anchor the exact character into the shot scene.
    public static func shotKeyframePrompt(
        for shot: WuMindDramaShot,
        character: WuMindDramaCharacter?,
        project: WuMindShortDramaProject,
        reshootInstruction: String = "",
        appearingCharacters: [WuMindDramaCharacter] = [],
        referenceLabels: [String] = [],
        hasSceneReference: Bool = false
    ) -> String {
        let style = project.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStyle = style.isEmpty ? defaultVisualStyleAnchor(for: project.genre) : style
        let effectiveCast: [WuMindDramaCharacter] = {
            if !appearingCharacters.isEmpty { return appearingCharacters }
            if let character { return [character] }
            return []
        }()
        let sceneTag = normalizedSceneGroup(for: shot)
        var parts: [String] = [
            "\(project.aspectRatio.label)单一完整电影感短剧首帧静帧。",
            "景别：\(shot.cameraFraming.label)（\(shot.cameraFraming.promptDirective)）。",
            "所属场次：\(sceneTag)。",
        ]
        if !referenceLabels.isEmpty {
            let mappings = referenceLabels.enumerated().map { idx, label in
                "参考图\(idx + 1)=\(label)"
            }.joined(separator: "；")
            parts.append("【参考图严格对应】\(mappings)。")
        }
        if !shot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("场景光影：\(shot.sceneSetting)。")
        }
        if hasSceneReference {
            parts.append("【场景空间严格连续】必须与同场次基准图保持完全相同的室内装修布局、桌椅材质、背景陈设、窗外天气与整体色温光影，严禁更换成街头、校园或其他无关地点。")
        }
        if !effectiveCast.isEmpty {
            let castLockLines = effectiveCast.map { c in
                "「\(c.name)」（固定外形：\(c.appearanceTag)）"
            }.joined(separator: "、")
            parts.append("【全员严格锁脸锁装】画面中所有出镜角色必须与各自参考定妆照保持同一张脸、五官比例、肤色、发型与服装款式材质完全一致，禁止换脸、禁止串脸、禁止换装：\(castLockLines)。")
        }
        if !shot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("起始姿态：\(shot.actionBeat)。")
        }
        parts.append("画面细节：\(shot.visualPrompt)。")
        let cleanReshoot = reshootInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanReshoot.isEmpty {
            parts.append("本次构图调整：\(cleanReshoot)。")
        }
        parts.append("统一画风：\(resolvedStyle)。【人体解剖自然】画面中每位人物严格保持单头单脸、头颈朝向自然唯一，严禁双头、前后双面脸、多脸融合或畸形肢体。【严禁拼图分屏】必须输出单一完整的 \(project.aspectRatio.shortLabel) 电影镜头画面，绝对禁止上下分屏、左右拼图、多格漫画、画中画、参考照贴片、字幕、文字或水印。")
        return parts.joined(separator: " ")
    }

    /// Composes the full video-API generation prompt for a single shot, binding visual style, strict character DNA,
    /// reference-frame locking, camera move, and native Chinese dialogue audio cues.
    public static func composeGenerationPrompt(
        for shot: WuMindDramaShot,
        character: WuMindDramaCharacter?,
        project: WuMindShortDramaProject,
        hasReferenceImage: Bool = false,
        hasLastFrame: Bool = false,
        requestNativeAudio: Bool = true,
        targetDurationSeconds: Double? = nil,
        muteSpokenDialogueForExternalDub: Bool = false,
        appearingCharacters: [WuMindDramaCharacter] = [],
        sceneGroup: String = ""
    ) -> String {
        let style = project.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStyle = style.isEmpty ? defaultVisualStyleAnchor(for: project.genre) : style
        let effectiveCast: [WuMindDramaCharacter] = {
            if !appearingCharacters.isEmpty { return appearingCharacters }
            if let character { return [character] }
            return []
        }()
        let resolvedSceneGroup = sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? normalizedSceneGroup(for: shot)
            : sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        var segments: [String] = [
            "\(project.aspectRatio.label)电影感短剧，题材：\(project.genre.rawValue)，场次：\(resolvedSceneGroup)。",
            "统一画风锁定：\(resolvedStyle)。",
            "景别要求：\(shot.cameraFraming.label)（\(shot.cameraFraming.promptDirective)）。",
            "运镜：\(shot.cameraPreset?.promptDirective ?? shot.cameraMovement)。",
        ]
        let cleanScene = shot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanScene.isEmpty {
            segments.append("场景与光影：\(cleanScene)。")
        }
        segments.append("【空间连续锁定】严格保持「\(resolvedSceneGroup)」同一空间陈设、桌椅布局与光影色温，禁止镜头途中跳变到其他无关地点。")
        if !effectiveCast.isEmpty {
            let dna = effectiveCast.map { "「\($0.name)」\($0.appearanceTag)" }.joined(separator: "；")
            let header = effectiveCast.count == 1
                ? "【角色严格锁定｜禁止换脸换装】出镜角色固定外形："
                : "【全员角色严格锁定｜禁止换脸换装串脸】出镜角色固定外形："
            segments.append("\(header)\(dna)。")
        }
        if hasReferenceImage {
            segments.append("【首帧参考图锁定】严格延续首帧中人物的头部朝向、五官、发型、肤色、服装与场景光影自然演绎动作，严禁变脸、严禁服装突变、严禁头部扭曲或双面双头。")
        }
        if hasLastFrame {
            segments.append("【首尾帧过渡锁定】从首帧自然平滑运动并精准衔接至尾帧构图与人物姿态，避免跳切与人脸变形。")
        }
        segments.append("【人体解剖自然】每位人物严格保持单头单脸、头颈结构与五官朝向自然唯一，严禁双头、前后双面脸、多脸重影或畸形肢体。")
        let cleanAction = shot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAction.isEmpty {
            segments.append("动作与表演节拍：\(cleanAction)。")
        }
        segments.append("画面内容：\(shot.visualPrompt)")
        let cleanDialogue = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmotion = shot.emotionTone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSFX = shot.sfxCue.trimmingCharacters(in: .whitespacesAndNewlines)
        if muteSpokenDialogueForExternalDub {
            segments.append("【纯表演无对白】人物保持表情与动作自然表演，仅保留环境音与动作音效，不要开口说话或发声（由后期统一配音）。")
        } else if requestNativeAudio {
            if !cleanDialogue.isEmpty {
                let speaker = character?.name ?? "主角"
                let emotionClause = cleanEmotion.isEmpty ? "情绪自然贴合剧情" : "情绪：\(cleanEmotion)"
                let effDur = targetDurationSeconds ?? shot.durationSeconds
                let audit = dialogueSpeechAudit(dialogue: cleanDialogue, shotSeconds: effDur)
                if effDur >= audit.estimatedSpeechSeconds + 3.0 {
                    segments.append("【正常语速对白】角色「\(speaker)」以正常自然中文语速（约3.8字/秒）在镜头前半段清晰说出唯一台词：“\(cleanDialogue)”（\(emotionClause)）；说完后立刻闭口保持眼神与动作表演，仅留环境音，严禁拖慢语速、严禁编造额外台词。")
                } else if hasReferenceImage {
                    segments.append("【精准口型对白】顺应首帧人物自然朝向，角色「\(speaker)」以正常自然中文语速清晰说出唯一台词：“\(cleanDialogue)”（\(emotionClause)），口型与字音精准同步，严禁为面对镜头强行扭头或长出第二张脸，严禁编造其他台词。")
                } else {
                    segments.append("【精准口型对白】人物正对或微侧面对镜头，嘴唇清晰可见，角色「\(speaker)」以正常自然中文语速清晰说出唯一台词：“\(cleanDialogue)”（\(emotionClause)），口型与字音精准同步，严禁编造其他台词。")
                }
            }
            if !cleanSFX.isEmpty {
                segments.append("环境音效：\(cleanSFX)（音量低于对白，无字幕水印）。")
            } else if cleanDialogue.isEmpty {
                segments.append("环境音效：真实贴合画面的电影级环境音与动作音效（无文字水印）。")
            }
        } else if !cleanDialogue.isEmpty {
            if hasReferenceImage {
                segments.append("顺应首帧人物自然朝向，口型自然贴合中文台词：“\(cleanDialogue)”（画面无字幕水印）。")
            } else {
                segments.append("人物正对或微侧面对镜头，口型自然贴合中文台词：“\(cleanDialogue)”（画面无字幕水印）。")
            }
        }
        return segments.joined(separator: " ")
    }

    public struct ReshootPlan: Equatable, Sendable {
        public let updatedFraming: WuMindDramaCameraFraming
        public let updatedVisualPrompt: String
        public let finalGenerationPrompt: String
        public let preservedDialogue: String
        public let preservedVoiceLabel: String?

        public init(
            updatedFraming: WuMindDramaCameraFraming,
            updatedVisualPrompt: String,
            finalGenerationPrompt: String,
            preservedDialogue: String,
            preservedVoiceLabel: String?
        ) {
            self.updatedFraming = updatedFraming
            self.updatedVisualPrompt = updatedVisualPrompt
            self.finalGenerationPrompt = finalGenerationPrompt
            self.preservedDialogue = preservedDialogue
            self.preservedVoiceLabel = preservedVoiceLabel
        }
    }

    /// Builds a selective single-shot reshoot plan (`「这一镜不好，只重拍这一镜」`).
    /// When `keepDialogueAndVoice == true`, dialogue & character voice assignment remain strictly locked.
    public static func composeReshootPrompt(
        shot: WuMindDramaShot,
        instruction: String,
        keepDialogueAndVoice: Bool,
        character: WuMindDramaCharacter?,
        project: WuMindShortDramaProject,
        hasReferenceImage: Bool = false,
        hasLastFrame: Bool = false,
        requestNativeAudio: Bool = true,
        targetDurationSeconds: Double? = nil,
        muteSpokenDialogueForExternalDub: Bool = false,
        appearingCharacters: [WuMindDramaCharacter] = [],
        sceneGroup: String = ""
    ) -> ReshootPlan {
        let cleanInst = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let detectedFraming = WuMindDramaCameraFraming.detect(in: cleanInst) ?? shot.cameraFraming
        let baseVisual = shot.visualPrompt
            .components(separatedBy: "；本次单镜重拍修改要求：")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? shot.visualPrompt
        let mergedVisual: String
        if cleanInst.isEmpty {
            mergedVisual = baseVisual
        } else {
            mergedVisual = "\(baseVisual)；本次单镜重拍修改要求：\(cleanInst)"
        }

        var draftShot = shot
        draftShot.cameraFraming = detectedFraming
        draftShot.visualPrompt = mergedVisual
        var finalPrompt = composeGenerationPrompt(
            for: draftShot,
            character: character,
            project: project,
            hasReferenceImage: hasReferenceImage,
            hasLastFrame: hasLastFrame,
            requestNativeAudio: requestNativeAudio,
            targetDurationSeconds: targetDurationSeconds,
            muteSpokenDialogueForExternalDub: muteSpokenDialogueForExternalDub,
            appearingCharacters: appearingCharacters,
            sceneGroup: sceneGroup
        )
        if keepDialogueAndVoice {
            finalPrompt += " 保持原有台词节奏与角色情绪连贯，仅调整画面景别与构图表现。"
        }

        return ReshootPlan(
            updatedFraming: detectedFraming,
            updatedVisualPrompt: mergedVisual,
            finalGenerationPrompt: finalPrompt,
            preservedDialogue: shot.dialogue,
            preservedVoiceLabel: character?.voicePreset.displayName
        )
    }

    /// Commits a newly generated take onto ONLY the target shot.
    /// Previous takes are preserved verbatim for A/B comparison, and all other shots remain completely untouched.
    public static func applySingleShotTake(
        project: WuMindShortDramaProject,
        shotID: UUID,
        take: WuMindShotTake,
        updatedFraming: WuMindDramaCameraFraming? = nil,
        updatedVisualPrompt: String? = nil,
        updatedDialogue: String? = nil,
        keepDialogueAndVoice: Bool = true
    ) -> WuMindShortDramaProject {
        var next = project
        guard let idx = next.shots.firstIndex(where: { $0.id == shotID }) else {
            return next
        }
        var target = next.shots[idx]
        let wasAlreadyRendered = !target.takes.isEmpty

        if let updatedFraming {
            target.cameraFraming = updatedFraming
        }
        if let updatedVisualPrompt, !updatedVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target.visualPrompt = updatedVisualPrompt
        }
        if !keepDialogueAndVoice, let updatedDialogue {
            target.dialogue = updatedDialogue
            target.subtitleText = updatedDialogue
        }

        target.preferredEngine = take.engine
        target.takes.append(take)
        target.activeTakeID = take.id
        next.shots[idx] = target

        next.totalGenerations += 1
        if wasAlreadyRendered {
            next.singleShotReshoots += 1
        }
        next.estimatedTotalCostYuan = ((next.estimatedTotalCostYuan + take.estimatedCostYuan) * 100).rounded() / 100
        next.updatedAt = Date()
        return next
    }

    /// Switches the active take for a single shot (A/B comparison / instant rollback to previous take).
    public static func switchActiveTake(
        project: WuMindShortDramaProject,
        shotID: UUID,
        takeID: UUID
    ) -> WuMindShortDramaProject {
        var next = project
        guard let idx = next.shots.firstIndex(where: { $0.id == shotID }),
              let targetTake = next.shots[idx].takes.first(where: { $0.id == takeID }) else {
            return next
        }
        next.shots[idx].activeTakeID = takeID
        if next.shots[idx].userDidCustomTrim {
            let maxDur = max(1.0, targetTake.durationSeconds)
            let clampedStart = max(0.0, min(maxDur - 1.0, next.shots[idx].trimStartSeconds))
            let clampedEnd = max(clampedStart + 1.0, min(maxDur, next.shots[idx].trimEndSeconds))
            next.shots[idx].trimStartSeconds = (clampedStart * 10).rounded() / 10
            next.shots[idx].trimEndSeconds = (clampedEnd * 10).rounded() / 10
        }
        next.updatedAt = Date()
        return next
    }

    /// Reorders shots along the timeline without disturbing takes, trims, or character assignments.
    public static func moveShot(
        project: WuMindShortDramaProject,
        fromIndex: Int,
        toIndex: Int
    ) -> WuMindShortDramaProject {
        var next = project
        guard fromIndex != toIndex,
              next.shots.indices.contains(fromIndex),
              next.shots.indices.contains(toIndex) else {
            return next
        }
        let item = next.shots.remove(at: fromIndex)
        next.shots.insert(item, at: toIndex)
        next.updatedAt = Date()
        return next
    }

    /// Updates a shot's trim in/out window safely (clamped within `[0, effectiveClipDuration]`, minimum 1.0s).
    public static func updateTrim(
        project: WuMindShortDramaProject,
        shotID: UUID,
        trimStart: Double,
        trimEnd: Double
    ) -> WuMindShortDramaProject {
        var next = project
        guard let idx = next.shots.firstIndex(where: { $0.id == shotID }) else {
            return next
        }
        let dur = max(1.0, next.shots[idx].effectiveClipDuration)
        let clampedStart = max(0.0, min(dur - 1.0, trimStart))
        let clampedEnd = max(clampedStart + 1.0, min(dur, trimEnd))
        next.shots[idx].trimStartSeconds = (clampedStart * 10).rounded() / 10
        next.shots[idx].trimEndSeconds = (clampedEnd * 10).rounded() / 10
        next.shots[idx].userDidCustomTrim = true
        next.updatedAt = Date()
        return next
    }

    /// Restores a shot to export 100% of its actual rendered video clip without trimming.
    public static func resetTrimToFullClip(
        project: WuMindShortDramaProject,
        shotID: UUID
    ) -> WuMindShortDramaProject {
        var next = project
        guard let idx = next.shots.firstIndex(where: { $0.id == shotID }) else {
            return next
        }
        let full = max(1.0, next.shots[idx].effectiveClipDuration)
        next.shots[idx].trimStartSeconds = 0.0
        next.shots[idx].trimEndSeconds = (full * 10).rounded() / 10
        next.shots[idx].userDidCustomTrim = false
        next.updatedAt = Date()
        return next
    }

    public static func totalExportDuration(for project: WuMindShortDramaProject, renderedOnly: Bool = true) -> Double {
        let pool = renderedOnly ? project.shots.filter(\.isRendered) : project.shots
        let sum = pool.reduce(0.0) { $0 + $1.effectiveExportDuration }
        return (sum * 10).rounded() / 10
    }

    public static func totalTrimmedDuration(for project: WuMindShortDramaProject) -> Double {
        let sum = project.shots.reduce(0.0) { $0 + $1.trimmedDuration }
        return (sum * 10).rounded() / 10
    }

    public static func renderedShotCount(for project: WuMindShortDramaProject) -> Int {
        project.shots.filter(\.isRendered).count
    }

    public static func exportKind(for project: WuMindShortDramaProject) -> WuMindDramaExportKind {
        let total = project.shots.count
        guard total > 0 else { return .roughCutPreview }
        return renderedShotCount(for: project) == total ? .finalMaster : .roughCutPreview
    }

    public static func exportScriptMarkdown(for project: WuMindShortDramaProject) -> String {
        var lines: [String] = [
            "# \(project.title)",
            "",
            "- **题材**：\(project.genre.rawValue)",
            "- **目标时长**：\(project.targetDurationSeconds) 秒 · **画幅/分辨率**：\(project.aspectRatio.label) / \(project.resolution.label)",
            "- **故事梗概**：\(project.episodeSynopsis.isEmpty ? project.premise : project.episodeSynopsis)",
            "",
        ]
        if !project.characters.isEmpty {
            lines.append("## 角色设定")
            lines.append("")
            for c in project.characters {
                lines.append("- **\(c.name)**（\(c.roleSummary) · \(c.voicePreset.displayName)）：\(c.appearanceTag)")
            }
            lines.append("")
        }
        lines.append("## 分镜脚本（共 \(project.shots.count) 镜）")
        lines.append("")
        for (idx, shot) in project.shots.enumerated() {
            let speaker = project.character(for: shot)?.name ?? "旁白"
            let modelTag = shot.preferredManagedModelID ?? shot.preferredEngine.displayName
            let beat = shot.storyBeatTag.isEmpty ? "" : " [\(shot.storyBeatTag)]"
            lines.append("### 第 \(idx + 1) 镜 · \(shot.title)\(beat)（\(Int(shot.durationSeconds))s · \(shot.cameraFraming.label) · \(shot.cameraMovement)）")
            lines.append("- **模型**：\(modelTag)")
            if !shot.sceneSetting.isEmpty { lines.append("- **场景光影**：\(shot.sceneSetting)") }
            if !shot.actionBeat.isEmpty { lines.append("- **动作表演**：\(shot.actionBeat)") }
            lines.append("- **画面**：\(shot.visualPrompt)")
            if !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let emo = shot.emotionTone.isEmpty ? "" : "（语气：\(shot.emotionTone)）"
                lines.append("- **台词（\(speaker)）**\(emo)：\(shot.dialogue)")
            }
            if !shot.sfxCue.isEmpty { lines.append("- **音效**：\(shot.sfxCue)") }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func estimatedRemainingCostYuan(for project: WuMindShortDramaProject) -> Double {
        let raw = project.shots.filter { !$0.isRendered }.reduce(0.0) { acc, shot in
            let plan = shot.preferredEngine.generationPlan(timelineSeconds: shot.durationSeconds)
            return acc + plan.estimatedCostYuan
        }
        return (raw * 100).rounded() / 100
    }

    /// Computes exact contiguous subtitle time cues aligned to trimmed shot windows.
    public static func subtitleCues(for project: WuMindShortDramaProject) -> [WuMindSubtitleCue] {
        guard project.globalSubtitlesEnabled else { return [] }
        var cues: [WuMindSubtitleCue] = []
        var cursor: Double = 0.0
        for (idx, shot) in project.shots.enumerated() {
            let dur = shot.trimmedDuration
            let start = cursor
            let end = cursor + dur
            cursor = end
            let text = shot.subtitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard shot.subtitleEnabled, !text.isEmpty else { continue }
            let speaker = project.character(for: shot)?.name
            cues.append(WuMindSubtitleCue(
                shotIndex: idx,
                speakerName: speaker,
                text: text,
                startSeconds: (start * 100).rounded() / 100,
                endSeconds: (end * 100).rounded() / 100
            ))
        }
        return cues
    }

    /// Builds subtitle cues aligned strictly to measured AVComposition segment timings (zero drift).
    public static func subtitleCues(
        for project: WuMindShortDramaProject,
        segmentTimings: [(shotIndex: Int, startSeconds: Double, endSeconds: Double)]
    ) -> [WuMindSubtitleCue] {
        guard project.globalSubtitlesEnabled else { return [] }
        var cues: [WuMindSubtitleCue] = []
        for seg in segmentTimings {
            guard project.shots.indices.contains(seg.shotIndex) else { continue }
            let shot = project.shots[seg.shotIndex]
            let text = shot.subtitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard shot.subtitleEnabled, !text.isEmpty, seg.endSeconds > seg.startSeconds + 0.05 else { continue }
            let speaker = project.character(for: shot)?.name
            cues.append(WuMindSubtitleCue(
                shotIndex: seg.shotIndex,
                speakerName: speaker,
                text: text,
                startSeconds: (max(0.0, seg.startSeconds) * 100).rounded() / 100,
                endSeconds: (seg.endSeconds * 100).rounded() / 100
            ))
        }
        return cues
    }

    /// Honest warning when switching video generation engines across shots or takes of the same drama.
    public static func crossEngineConsistencyWarning(
        for project: WuMindShortDramaProject,
        shotID: UUID,
        targetEngine: WuMindDramaVideoEngine
    ) -> String? {
        let existingEngines = Set(project.shots.compactMap { $0.activeTake?.engine })
        guard !existingEngines.isEmpty, !existingEngines.contains(targetEngine) else {
            return nil
        }
        let others = existingEngines.map(\.shortBadge).sorted().joined(separator: " / ")
        return "当前其余镜头已使用 \(others) 生成，切换为 \(targetEngine.shortBadge) 后，即便携带角色参考图，也无法保证跨引擎人物脸部与画风完全一致。"
    }

    // MARK: - Private Parsing Helpers

    private struct RawDramaPayload: Decodable {
        struct RawCharacter: Decodable {
            let name: String?
            let roleSummary: String?
            let appearanceTag: String?
            let voice: String?
        }
        struct RawShot: Decodable {
            let title: String?
            let storyBeatTag: String?
            let sceneGroup: String?
            let sceneSetting: String?
            let framing: String?
            let cameraMovement: String?
            let cameraPreset: String?
            let transitionToNext: String?
            let actionBeat: String?
            let visualPrompt: String?
            let characterName: String?
            let appearingCharacters: [String]?
            let dialogue: String?
            let emotionTone: String?
            let sfxCue: String?
            let durationSeconds: Double?

            private enum CodingKeys: String, CodingKey {
                case title, storyBeatTag, sceneGroup, sceneSetting, framing, cameraMovement, cameraPreset, transitionToNext
                case actionBeat, visualPrompt, characterName, appearingCharacters, dialogue, emotionTone, sfxCue, durationSeconds
            }

            init(
                title: String? = nil,
                storyBeatTag: String? = nil,
                sceneGroup: String? = nil,
                sceneSetting: String? = nil,
                framing: String? = nil,
                cameraMovement: String? = nil,
                cameraPreset: String? = nil,
                transitionToNext: String? = nil,
                actionBeat: String? = nil,
                visualPrompt: String? = nil,
                characterName: String? = nil,
                appearingCharacters: [String]? = nil,
                dialogue: String? = nil,
                emotionTone: String? = nil,
                sfxCue: String? = nil,
                durationSeconds: Double? = nil
            ) {
                self.title = title
                self.storyBeatTag = storyBeatTag
                self.sceneGroup = sceneGroup
                self.sceneSetting = sceneSetting
                self.framing = framing
                self.cameraMovement = cameraMovement
                self.cameraPreset = cameraPreset
                self.transitionToNext = transitionToNext
                self.actionBeat = actionBeat
                self.visualPrompt = visualPrompt
                self.characterName = characterName
                self.appearingCharacters = appearingCharacters
                self.dialogue = dialogue
                self.emotionTone = emotionTone
                self.sfxCue = sfxCue
                self.durationSeconds = durationSeconds
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                title = try c.decodeIfPresent(String.self, forKey: .title)
                storyBeatTag = try c.decodeIfPresent(String.self, forKey: .storyBeatTag)
                sceneGroup = try c.decodeIfPresent(String.self, forKey: .sceneGroup)
                sceneSetting = try c.decodeIfPresent(String.self, forKey: .sceneSetting)
                framing = try c.decodeIfPresent(String.self, forKey: .framing)
                cameraMovement = try c.decodeIfPresent(String.self, forKey: .cameraMovement)
                cameraPreset = try c.decodeIfPresent(String.self, forKey: .cameraPreset)
                transitionToNext = try c.decodeIfPresent(String.self, forKey: .transitionToNext)
                actionBeat = try c.decodeIfPresent(String.self, forKey: .actionBeat)
                visualPrompt = try c.decodeIfPresent(String.self, forKey: .visualPrompt)
                characterName = try c.decodeIfPresent(String.self, forKey: .characterName)
                if let arr = try? c.decodeIfPresent([String].self, forKey: .appearingCharacters) {
                    appearingCharacters = arr
                } else if let single = try? c.decodeIfPresent(String.self, forKey: .appearingCharacters) {
                    let parts = single.components(separatedBy: CharacterSet(charactersIn: ",，、/")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    appearingCharacters = parts.isEmpty ? nil : parts
                } else {
                    appearingCharacters = nil
                }
                dialogue = try c.decodeIfPresent(String.self, forKey: .dialogue)
                emotionTone = try c.decodeIfPresent(String.self, forKey: .emotionTone)
                sfxCue = try c.decodeIfPresent(String.self, forKey: .sfxCue)
                if let d = try? c.decodeIfPresent(Double.self, forKey: .durationSeconds) {
                    durationSeconds = d
                } else if let i = try? c.decodeIfPresent(Int.self, forKey: .durationSeconds) {
                    durationSeconds = Double(i)
                } else if let s = try? c.decodeIfPresent(String.self, forKey: .durationSeconds),
                          let regex = try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#),
                          let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
                          let range = Range(match.range, in: s) {
                    durationSeconds = Double(s[range])
                } else {
                    durationSeconds = nil
                }
            }
        }
        let title: String?
        let episodeSynopsis: String?
        let visualStyleAnchor: String?
        let characters: [RawCharacter]?
        let shots: [RawShot]?
    }

    private static func coerceStringArray(_ value: Any?) -> [String]? {
        guard let value, !(value is NSNull) else { return nil }
        if let arr = value as? [Any] {
            let items = arr.compactMap { coerceString($0) }
            return items.isEmpty ? nil : items
        }
        if let str = coerceString(value) {
            let parts = str.components(separatedBy: CharacterSet(charactersIn: ",，、/")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts
        }
        return nil
    }

    private static func coerceString(_ value: Any?) -> String? {
        guard let value else { return nil }
        if value is NSNull { return nil }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let num = value as? NSNumber {
            return num.stringValue
        }
        if let arr = value as? [Any] {
            let parts = arr.compactMap { coerceString($0) }
            return parts.isEmpty ? nil : parts.joined(separator: " + ")
        }
        if let dict = value as? [String: Any] {
            let parts = dict.keys.sorted().compactMap { key in coerceString(dict[key]) }
            return parts.isEmpty ? nil : parts.joined(separator: "，")
        }
        return nil
    }

    private static func coerceDouble(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let num = value as? NSNumber { return num.doubleValue }
        if let s = value as? String,
           let regex = try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#),
           let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
           let range = Range(match.range, in: s) {
            return Double(s[range])
        }
        return nil
    }

    private static func pickValue(in dict: [String: Any], keys: [String]) -> Any? {
        for k in keys {
            if let v = dict[k], !(v is NSNull) { return v }
        }
        let lowered = Dictionary(dict.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        for k in keys {
            if let v = lowered[k.lowercased()], !(v is NSNull) { return v }
        }
        return nil
    }

    private static func parseFlexibleRawPayload(from data: Data) -> RawDramaPayload? {
        guard let rootObj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }

        var container: [String: Any] = [:]
        var rawShotArray: [Any]? = nil

        if let arr = rootObj as? [Any] {
            rawShotArray = arr
        } else if var dict = rootObj as? [String: Any] {
            // Unwrap common nested envelopes emitted by LLMs (e.g. { "script": { ... } }).
            let wrappers = ["drama", "script", "data", "result", "project", "episode"]
            for _ in 0..<2 {
                if pickValue(in: dict, keys: ["shots", "storyboard", "scenes", "分镜", "镜头"]) != nil {
                    break
                }
                if let nestedKey = wrappers.first(where: { dict[$0] is [String: Any] }),
                   let nested = dict[nestedKey] as? [String: Any] {
                    dict = nested
                } else {
                    break
                }
            }
            container = dict
            if let foundShots = pickValue(in: dict, keys: ["shots", "storyboard", "scenes", "shot_list", "shotList", "分镜", "镜头"]) as? [Any] {
                rawShotArray = foundShots
            }
        } else {
            return nil
        }

        guard let shotList = rawShotArray, !shotList.isEmpty else { return nil }

        let charsRaw = pickValue(in: container, keys: ["characters", "cast", "roles", "角色", "人物"]) as? [Any] ?? []
        let characters: [RawDramaPayload.RawCharacter] = charsRaw.compactMap { item in
            guard let c = item as? [String: Any] else { return nil }
            let name = coerceString(pickValue(in: c, keys: ["name", "character_name", "characterName", "姓名", "角色名"]))
            guard let validName = name, !validName.isEmpty else { return nil }
            return RawDramaPayload.RawCharacter(
                name: validName,
                roleSummary: coerceString(pickValue(in: c, keys: ["roleSummary", "role_summary", "role", "identity", "定位", "角色定位"])),
                appearanceTag: coerceString(pickValue(in: c, keys: ["appearanceTag", "appearance_tag", "appearance", "look", "costume", "外形", "外貌"])),
                voice: coerceString(pickValue(in: c, keys: ["voice", "voicePreset", "voice_preset", "音色"]))
            )
        }

        let shots: [RawDramaPayload.RawShot] = shotList.compactMap { item in
            guard let s = item as? [String: Any] else { return nil }
            return RawDramaPayload.RawShot(
                title: coerceString(pickValue(in: s, keys: ["title", "shot_title", "shotTitle", "name", "标题"])),
                storyBeatTag: coerceString(pickValue(in: s, keys: ["storyBeatTag", "story_beat_tag", "storyBeat", "beat", "节拍"])),
                sceneGroup: coerceString(pickValue(in: s, keys: ["sceneGroup", "scene_group", "location", "place", "场次", "地点"])),
                sceneSetting: coerceString(pickValue(in: s, keys: ["sceneSetting", "scene_setting", "scene", "setting", "environment", "lighting", "场景", "场景与光影"])),
                framing: coerceString(pickValue(in: s, keys: ["framing", "shotType", "shot_type", "cameraFraming", "camera_framing", "景别"])),
                cameraMovement: coerceString(pickValue(in: s, keys: ["cameraMovement", "camera_movement", "movement", "camera", "运镜"])),
                cameraPreset: coerceString(pickValue(in: s, keys: ["cameraPreset", "camera_preset", "preset"])),
                transitionToNext: coerceString(pickValue(in: s, keys: ["transitionToNext", "transition_to_next", "transition", "转场"])),
                actionBeat: coerceString(pickValue(in: s, keys: ["actionBeat", "action_beat", "action", "performance", "blocking", "动作", "表演"])),
                visualPrompt: coerceString(pickValue(in: s, keys: ["visualPrompt", "visual_prompt", "prompt", "visual", "description", "画面描述", "画面提示词"])),
                characterName: coerceString(pickValue(in: s, keys: ["characterName", "character_name", "speaker", "character", "角色"])),
                appearingCharacters: coerceStringArray(pickValue(in: s, keys: ["appearingCharacters", "appearing_characters", "cast", "charactersInFrame", "出镜角色"])),
                dialogue: coerceString(pickValue(in: s, keys: ["dialogue", "line", "lines", "speech", "subtitle", "台词"])),
                emotionTone: coerceString(pickValue(in: s, keys: ["emotionTone", "emotion_tone", "emotion", "tone", "情绪"])),
                sfxCue: coerceString(pickValue(in: s, keys: ["sfxCue", "sfx_cue", "sfx", "sound", "audio", "音效"])),
                durationSeconds: coerceDouble(pickValue(in: s, keys: ["durationSeconds", "duration_seconds", "duration", "seconds", "时长"]))
            )
        }
        guard !shots.isEmpty else { return nil }

        return RawDramaPayload(
            title: coerceString(pickValue(in: container, keys: ["title", "drama_title", "dramaTitle", "name", "剧名"])),
            episodeSynopsis: coerceString(pickValue(in: container, keys: ["episodeSynopsis", "episode_synopsis", "synopsis", "summary", "outline", "大纲"])),
            visualStyleAnchor: coerceString(pickValue(in: container, keys: ["visualStyleAnchor", "visual_style_anchor", "visualStyle", "styleAnchor", "style", "画风锚点"])),
            characters: characters.isEmpty ? nil : characters,
            shots: shots
        )
    }

    private static func sanitizeJSONControlChars(in raw: String) -> String {
        var result = String()
        result.reserveCapacity(raw.count)
        var inString = false
        var escaped = false
        for ch in raw {
            if inString {
                if escaped {
                    result.append(ch)
                    escaped = false
                    continue
                }
                if ch == "\\" {
                    result.append(ch)
                    escaped = true
                    continue
                }
                if ch == "\"" {
                    result.append(ch)
                    inString = false
                    continue
                }
                if ch == "\n" || ch == "\r" {
                    result.append(" ")
                    continue
                }
                if ch == "\t" {
                    result.append(" ")
                    continue
                }
                result.append(ch)
            } else {
                if ch == "\"" {
                    inString = true
                }
                result.append(ch)
            }
        }
        return result
    }

    private static func naturalTitleClause(from premise: String) -> String {
        let clean = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "都市反转微短剧" }
        let delimiters = CharacterSet(charactersIn: "，,。.;；!！?？\n")
        if let firstClause = clean.components(separatedBy: delimiters)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            let trimmed = sanitizedProjectTitle(firstClause)
            return String(trimmed.prefix(16))
        }
        return sanitizedProjectTitle(String(clean.prefix(16)))
    }

    private static func extractJSONObject(from text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 1. Strip <think>...</think> reasoning blocks AND orphan leading ...</think> emitted by reasoning models
        if let thinkRegex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#, options: [.caseInsensitive]) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            trimmed = thinkRegex.stringByReplacingMatches(in: trimmed, options: [], range: range, withTemplate: "")
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let orphanClose = trimmed.range(of: "</think>", options: .caseInsensitive) {
            trimmed = String(trimmed[orphanClose.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 2. Strip markdown code fences anywhere in text (```json ... ```)
        if let fenceRegex = try? NSRegularExpression(pattern: #"```(?:json)?\s*([\s\S]*?)```"#, options: [.caseInsensitive]),
           let match = fenceRegex.firstMatch(in: trimmed, options: [], range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
           let innerRange = Range(match.range(at: 1), in: trimmed) {
            let inner = String(trimmed[innerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if inner.contains("{") || inner.contains("[") {
                trimmed = inner
            }
        } else if let fenceStart = trimmed.range(of: "```") {
            let afterFence = trimmed[fenceStart.upperBound...]
            if let nl = afterFence.firstIndex(of: "\n") {
                trimmed = String(afterFence[afterFence.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 3. Slice from first '{' (or bare top-level '[') and handle balanced object OR truncated "shots": [...] salvage
        let firstObj = trimmed.firstIndex(of: "{")
        let firstArr = trimmed.firstIndex(of: "[")
        let isBareArray: Bool = {
            guard let a = firstArr else { return false }
            guard let o = firstObj else { return true }
            return a < o
        }()
        let removeTrailingCommas: (String) -> String = { raw in
            guard let regex = try? NSRegularExpression(pattern: #",\s*([}\]])"#) else { return raw }
            let r = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            return regex.stringByReplacingMatches(in: raw, options: [], range: r, withTemplate: "$1")
        }

        if isBareArray, let startArr = firstArr {
            let arrBody = String(trimmed[startArr...])
            var depth = 0
            var inString = false
            var escaped = false
            for idx in arrBody.indices {
                let ch = arrBody[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                    continue
                }
                if ch == "\"" {
                    inString = true
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        return sanitizeJSONControlChars(in: removeTrailingCommas(String(arrBody[...idx])))
                    }
                }
            }
            return sanitizeJSONControlChars(in: removeTrailingCommas(arrBody))
        }

        guard let first = firstObj else {
            return ""
        }
        let body = String(trimmed[first...])

        // Prefer the first balanced top-level JSON object (ignores trailing warning text like ⚠️ ...).
        var depth = 0
        var inString = false
        var escaped = false
        for idx in body.indices {
            let ch = body[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return sanitizeJSONControlChars(in: removeTrailingCommas(String(body[...idx])))
                }
            }
        }

        // 4. Truncated-JSON salvage: if output got cut off inside "shots": [ ... ], close after the last complete shot object.
        if let shotsRange = body.range(of: #""shots"\s*:\s*\["#, options: .regularExpression) {
            var arrDepth = 0
            var inStr = false
            var esc = false
            var lastCompleteShotEnd: String.Index? = nil
            var cursor = shotsRange.upperBound
            while cursor < body.endIndex {
                let ch = body[cursor]
                if inStr {
                    if esc {
                        esc = false
                    } else if ch == "\\" {
                        esc = true
                    } else if ch == "\"" {
                        inStr = false
                    }
                } else {
                    if ch == "\"" {
                        inStr = true
                    } else if ch == "{" {
                        arrDepth += 1
                    } else if ch == "}" {
                        arrDepth -= 1
                        if arrDepth == 0 {
                            lastCompleteShotEnd = cursor
                        }
                    } else if ch == "]" && arrDepth == 0 {
                        let candidate = String(body[...cursor]) + "}"
                        return sanitizeJSONControlChars(in: removeTrailingCommas(candidate))
                    }
                }
                cursor = body.index(after: cursor)
            }
            if let endIdx = lastCompleteShotEnd {
                let candidate = String(body[...endIdx]) + "]}"
                return sanitizeJSONControlChars(in: removeTrailingCommas(candidate))
            }
        }

        guard let last = body.lastIndex(of: "}"), body.startIndex < last else {
            return sanitizeJSONControlChars(in: body)
        }
        return sanitizeJSONControlChars(in: removeTrailingCommas(String(body[...last])))
    }

    private static func fallbackProject(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        defaultEngine: WuMindDramaVideoEngine
    ) -> WuMindShortDramaProject {
        let cleanPremise = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = cleanPremise.isEmpty ? "都市反转微短剧" : cleanPremise
        let shortTopic = naturalTitleClause(from: topic)
        let shotCount = max(5, min(20, Int((Double(max(30, min(180, targetDurationSeconds))) / 6.0).rounded())))
        let lead = WuMindDramaCharacter(
            name: "主角A",
            roleSummary: "核心主角",
            appearanceTag: "30岁中国青年，利落深色外套，高质感电影写实风格",
            voicePreset: .brightFemale
        )
        let rival = WuMindDramaCharacter(
            name: "对手B",
            roleSummary: "关键对手",
            appearanceTag: "34岁中国男性，深灰大衣，克制冷峻眼神",
            voicePreset: .deepMale
        )
        let framings: [WuMindDramaCameraFraming] = [.wide, .medium, .closeUp, .medium, .extremeCloseUp, .closeUp, .medium, .wide, .closeUp, .extremeCloseUp]
        struct FallbackBeat {
            let tag: String
            let title: String
            let scene: String
            let action: String
            let emotion: String
            let sfx: String
            let prompt: String
            let dialogue: String
        }
        let beats: [FallbackBeat] = [
            FallbackBeat(
                tag: "开场钩子",
                title: "开场钩子",
                scene: "\(genre.rawValue)主场景全景，冷蓝顶光切出纵深感",
                action: "\(lead.name)骤然停步抬头，屏幕倒影映在瞳孔里",
                emotion: "开场紧绷有钩子",
                sfx: "低频闷响 + 骤停警报音",
                prompt: "电影级写实画面，35mm 镜头缓慢推进，围绕「\(shortTopic)」建立危机氛围，冷暖反光，面光清晰。",
                dialogue: "所有备用链路刚刚全断了，不是故障。"
            ),
            FallbackBeat(
                tag: "异常信号",
                title: "异常信号",
                scene: "仪表控制台特写区，琥珀色警告灯闪烁",
                action: "\(rival.name)侧身压低声音，指尖迅速划过异常记录",
                emotion: "克制警惕",
                sfx: "细密键盘敲击 + 电流底噪",
                prompt: "中景跟拍，浅景深突出控制台红灯与人物紧锁眉头，写实胶片颗粒。",
                dialogue: "凌晨三点零七分，有人动过底层日志。"
            ),
            FallbackBeat(
                tag: "关键线索",
                title: "关键线索",
                scene: "窄长走廊玻璃幕墙前，雨滴顺着玻璃滑落",
                action: "\(lead.name)亮出截获的纸质回执，目光锁定对方",
                emotion: "冷静追问",
                sfx: "雨声渐起 + 纸张翻动",
                prompt: "特写推至回执与眼神交汇，冷调侧逆光勾勒人物轮廓。",
                dialogue: "签收栏的编号，只有你手里的卡能刷开。"
            ),
            FallbackBeat(
                tag: "正面交锋",
                title: "正面交锋",
                scene: "核心室中央通道，双人对立于灯带两侧",
                action: "\(rival.name)迎上视线迈前一步，语气冷静却暗藏锋芒",
                emotion: "剑拔弩张",
                sfx: "沉重脚步声 + 环境静音压迫",
                prompt: "过肩双人中景，手持微晃增强窒息感，高对比暗黑电影光影。",
                dialogue: "别急着扣帽子，你查过备份服务器了吗？"
            ),
            FallbackBeat(
                tag: "暗线浮现",
                title: "暗线浮现",
                scene: "副机房暗格角落，微弱绿光扫过金属机柜",
                action: "\(lead.name)蹲身拔出陌生转接器，神色骤变",
                emotion: "震惊顿悟",
                sfx: "金属卡扣弹开 + 脉冲嘀鸣",
                prompt: "极端特写由手部转接器上摇至人物瞳孔，弱光写实。",
                dialogue: "这不是外网入侵，指令是从内网发出来的。"
            ),
            FallbackBeat(
                tag: "信任裂痕",
                title: "信任裂痕",
                scene: "玻璃隔断两侧，两人各自站在明暗分界",
                action: "\(rival.name)缓缓放下门禁卡，眼神冷硬不再退让",
                emotion: "寒意与动摇",
                sfx: "门禁落锁轻响",
                prompt: "中景构图借玻璃反射形成双层人物关系，冷灰金属质感。",
                dialogue: "我替你挡了三次追查，现在你怀疑我？"
            ),
            FallbackBeat(
                tag: "真相反转",
                title: "真相反转",
                scene: "主控大屏前方，恢复的画面投射在墙面",
                action: "\(lead.name)按下回放键，屏幕定格出第三道身影",
                emotion: "豁然反转",
                sfx: "画面解码声 + 低音下潜",
                prompt: "强光影反差中景，大屏冷光照亮人物面部表情变化。",
                dialogue: "不对，修改时间比你进门还早十分钟。"
            ),
            FallbackBeat(
                tag: "绝地反击",
                title: "绝地反击",
                scene: "应急通道门前，警灯红蓝交替扫过墙面",
                action: "\(rival.name)果断合上总闸，拉住主角侧身冲向暗门",
                emotion: "果决紧迫",
                sfx: "闸刀拉合声 + 急促呼吸",
                prompt: "宽画幅动态跟拍，电影运动模糊与明暗频闪。",
                dialogue: "留在这儿就是靶子，跟我去顶层拿原盘！"
            ),
            FallbackBeat(
                tag: "最终抉择",
                title: "最终抉择",
                scene: "天台雨夜风口，远处城市灯火虚化成冷斑",
                action: "\(lead.name)紧握备份硬盘，转身直视逼近的电梯灯",
                emotion: "决绝担当",
                sfx: "高空风声 + 电梯抵达叮响",
                prompt: "逆光近景特写，雨水打湿衣领，眼神坚定锐利。",
                dialogue: "天亮前必须传出去，哪怕只剩这一次机会。"
            ),
            FallbackBeat(
                tag: "悬念尾镜",
                title: "悬念尾镜",
                scene: "黑暗屏幕骤亮，一通加密来电弹出",
                action: "\(rival.name)盯着屏幕上的未知号码，指尖停在接听键上方",
                emotion: "低沉悬念留白",
                sfx: "单声震动 + 尾音戛然而止",
                prompt: "极近特写屏幕冷光映出侧脸，极简暗黑收尾留白。",
                dialogue: "如果我说，真正签字的人还在楼下呢？"
            ),
        ]
        let shots: [WuMindDramaShot] = (0..<shotCount).map { i in
            let char = (i % 2 == 0) ? lead : rival
            let beat = beats[i % beats.count]
            let framing = framings[i % framings.count]
            let loopSuffix = i >= beats.count ? "（延续\(i / beats.count + 1)）" : ""
            return WuMindDramaShot(
                title: "\(beat.title)\(loopSuffix)",
                cameraFraming: framing,
                cameraMovement: i % 2 == 0 ? "缓慢推镜" : "手持微晃跟拍",
                sceneSetting: beat.scene,
                actionBeat: beat.action,
                emotionTone: beat.emotion,
                sfxCue: beat.sfx,
                storyBeatTag: beat.tag,
                visualPrompt: beat.prompt,
                dialogue: beat.dialogue,
                characterID: char.id,
                cameraPreset: i % 2 == 0 ? .slowPushIn : .handheld,
                durationSeconds: 6.0,
                preferredEngine: defaultEngine
            )
        }
        return WuMindShortDramaProject(
            title: shortTopic,
            premise: topic,
            genre: genre,
            targetDurationSeconds: targetDurationSeconds,
            visualStyleAnchor: defaultVisualStyleAnchor(for: genre),
            autoLockCharacterPortraits: true,
            audioMode: .smartAuto,
            characters: [lead, rival],
            shots: shots
        )
    }
}
