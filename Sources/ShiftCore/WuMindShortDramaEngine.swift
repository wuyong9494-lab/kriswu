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
/// Supports official bearer or legacy AK/SK credentials. Never use a consumer session or send credentials to CDN hosts.
public struct KlingOfficialVideoClient: Sendable {
    public static let defaultBaseURL = "https://api-beijing.klingai.com"
    public static let defaultModelName = "kling-v1-6"

    public struct Config: Equatable, Sendable {
        public var apiKey: String
        public var accessKey: String
        public var secretKey: String
        public var modelName: String
        public var mode: String
        public var baseURL: String?

        public init(
            apiKey: String = "",
            accessKey: String = "",
            secretKey: String = "",
            modelName: String = KlingOfficialVideoClient.defaultModelName,
            mode: String = "std",
            baseURL: String? = nil
        ) {
            self.apiKey = apiKey
            self.accessKey = accessKey
            self.secretKey = secretKey
            self.modelName = modelName
            self.mode = mode
            self.baseURL = baseURL
        }
    }

    public static func resolveBearerToken(config: Config) throws -> String {
        let trimmedAPIKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAPIKey.isEmpty {
            let clean = trimmedAPIKey.lowercased().hasPrefix("bearer ")
                ? String(trimmedAPIKey.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines) : trimmedAPIKey
            guard !clean.isEmpty, !clean.contains(where: { $0.isWhitespace || $0.isNewline }) else {
                throw MultiProviderAIError.invalidRequest
            }
            return clean
        }
        return try WuMindJWTAuth.makeKlingHS256JWT(accessKey: config.accessKey, secretKey: config.secretKey)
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

    /// The provider explicitly refused the POST. Lost or malformed responses never count as refusals.
    public struct SubmissionFailure: LocalizedError, Equatable, Sendable {
        let reason: String
        public var errorDescription: String? { reason }
    }

    public enum TaskFailure: LocalizedError, Equatable, Sendable {
        case terminal
        public var errorDescription: String? {
            "可灵已确认任务失败。请核对模型权限、参考图与时长，再决定是否重新生成。"
        }
    }

    public static func isOmni(_ name: String) -> Bool {
        ["kling-v3-omni", "kling-video-o1"].contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Accept an API origin, a version root or one of the official generation URLs.
    /// Never reuse query parameters, fragments or a previous task ID.
    private static func endpoint(_ config: Config, imageToVideo: Bool) throws -> URL {
        var base = try ShortDramaVideoHTTP.validatedBaseURL(config.baseURL, defaultURL: defaultBaseURL)
        guard base.query == nil, base.fragment == nil else { throw MultiProviderAIError.invalidRequest }
        let path = base.path.split(separator: "/").map(String.init)
        var suffix = path
        if ["text2video", "image2video", "omni-video"].contains(suffix.last ?? "") { suffix.removeLast() }
        if suffix.last == "videos" { suffix.removeLast() }
        if suffix.last == "v1" { suffix.removeLast() }
        guard !suffix.contains("videos"), !suffix.contains("v1") else { throw MultiProviderAIError.invalidRequest }
        for _ in suffix.count..<path.count { base.deleteLastPathComponent() }
        let operation = isOmni(config.modelName) ? "omni-video" : (imageToVideo ? "image2video" : "text2video")
        return try ShortDramaVideoHTTP.join(baseURL: base, path: "/v1/videos/" + operation)
    }

    static func checkedID(_ id: String?) throws -> String {
        guard let id, (1...256).contains(id.utf8.count),
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                                    (97...122).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw AIVideoToolError.invalidJobResponse
        }
        return id
    }

    private func response(url: URL, method: String, body: [String: Any]?, bearer: String) async throws -> KlingEnvelope {
        try Task.checkCancellation()
        let raw = try await ShortDramaVideoHTTP.sendJSON(
            url: url, method: method, body: body, bearerToken: bearer,
            maxBytes: Self.metadataByteLimit, transport: transport
        )
        let value = try decode(KlingEnvelope.self, from: raw)
        if let code = value.code, code != 0 {
            let hint: String
            switch code {
            case 1000...1009: hint = "请检查可灵开放平台的凭据和所选区域。"
            case 1100...1109: hint = "请检查可灵账户的可用额度与该模型的权限。"
            case 1200...1209: hint = "请核对模型、时长、画幅和参考图。"
            default: hint = method == "GET" ? "请稍后查询原任务。" : "请在可灵控制台核对模型权限与提交记录。"
            }
            if method == "POST", (1000...1299).contains(code) {
                throw SubmissionFailure(reason: "可灵返回错误码 \(code)。" + hint)
            }
            throw AIVideoToolError.generationFailed("可灵返回错误码 \(code)。" + hint)
        }
        return value
    }

    public func generate(
        prompt: String,
        aspectRatio: AIVideoTool.AspectRatio = .portrait9x16,
        durationSeconds: Int = 5,
        referenceImageBase64: String? = nil,
        config: Config,
        resumeTaskID: String? = nil,
        onWillSubmit: (@Sendable () async throws -> Void)? = nil,
        onSubmitted: (@Sendable (String) async -> Void)? = nil,
        onProgress: (@Sendable (AIVideoTool.ProgressUpdate) async -> Void)? = nil
    ) async throws -> Data {
        let cleanImage = stripDataURIPrefix(referenceImageBase64)
        if let resumeTaskID {
            return try await resume(taskID: resumeTaskID, imageToVideo: cleanImage != nil,
                                    config: config, onProgress: onProgress)
        }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= AIVideoTool.maxPromptBytes else {
            throw AIVideoToolError.invalidPrompt
        }
        let jwt = try Self.resolveBearerToken(config: config)
        let submitURL = try Self.endpoint(config, imageToVideo: cleanImage != nil)
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "model_name": model.isEmpty ? Self.defaultModelName : model,
            "prompt": text,
            "duration": durationSeconds >= 8 ? "10" : "5",
            "aspect_ratio": aspectRatio.rawValue,
            "mode": config.mode == "pro" ? "pro" : "std"
        ]
        if Self.isOmni(model) {
            if let cleanImage { body["image_list"] = [["image_url": cleanImage, "type": "first_frame"]] }
        } else {
            body["negative_prompt"] = "subtitles, captions, Chinese text, burned-in text, on-screen text, watermark, logo, two heads, double face, janus face, extra head, deformed face, split screen"
            if let cleanImage { body["image"] = cleanImage }
        }
        try Task.checkCancellation()
        try await onWillSubmit?()
        let started = Date()
        await onProgress?(.init(stage: "正在提交可灵开放平台任务…", percent: 8, elapsedSeconds: 0))
        let created = try await response(url: submitURL, method: "POST", body: body, bearer: jwt)
        let taskID = try Self.checkedID(created.data?.taskID)
        await onSubmitted?(taskID)
        await onProgress?(.init(stage: "可灵已受理，正在查询原任务", percent: 12,
                                elapsedSeconds: Date().timeIntervalSince(started), jobID: taskID))
        return try await finish(initial: created, taskID: taskID, endpoint: submitURL, bearer: jwt,
                                started: started, onProgress: onProgress)
    }

    /// This entry point can only issue GETs. It must not submit again, even on 404 or timeout.
    public func resume(
        taskID: String, imageToVideo: Bool, config: Config,
        onProgress: (@Sendable (AIVideoTool.ProgressUpdate) async -> Void)? = nil
    ) async throws -> Data {
        let id = try Self.checkedID(taskID)
        let endpoint = try Self.endpoint(config, imageToVideo: imageToVideo)
        let token = try Self.resolveBearerToken(config: config)
        return try await finish(initial: nil, taskID: id, endpoint: endpoint, bearer: token,
                                started: Date(), onProgress: onProgress)
    }

    private func finish(
        initial: KlingEnvelope?, taskID: String, endpoint: URL, bearer: String, started: Date,
        onProgress: (@Sendable (AIVideoTool.ProgressUpdate) async -> Void)?
    ) async throws -> Data {
        let url = endpoint.appendingPathComponent(taskID)
        var current = initial
        var queries = 0
        while true {
            try Task.checkCancellation()
            if let received = current?.data?.taskID, received != taskID {
                throw AIVideoToolError.invalidJobResponse
            }
            let status = current?.data?.taskStatus?.lowercased() ?? ""
            if ["succeed", "succeeded", "success"].contains(status) {
                guard let raw = current?.data?.taskResult?.videos?.first?.url, let media = URL(string: raw) else {
                    throw AIVideoToolError.invalidVideoData
                }
                await onProgress?(.init(stage: "正在下载可灵视频", percent: 94,
                                        elapsedSeconds: Date().timeIntervalSince(started), jobID: taskID, downloading: true))
                let mp4 = try await ShortDramaVideoHTTP.downloadMedia(
                    url: media, apiHost: endpoint.host ?? "", bearerToken: bearer,
                    maxBytes: Self.videoByteLimit, transport: transport
                )
                guard AIVideoTool.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                return mp4
            }
            if ["failed", "cancelled", "canceled"].contains(status) { throw TaskFailure.terminal }
            guard queries < maxPollAttempts else { throw MultiProviderAIError.timedOut }
            if current != nil {
                await onProgress?(.init(stage: "可灵正在渲染", percent: min(90, 14 + queries * 6),
                                        elapsedSeconds: Date().timeIntervalSince(started), jobID: taskID))
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            }
            queries += 1
            current = try await response(url: url, method: "GET", body: nil, bearer: bearer)
        }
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
                    let url: String?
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
            let message: String
            switch http.statusCode {
            case 401, 403: message = "请核对当前服务商凭据、区域与模型开通权限。"
            case 404: message = method == "GET" ? "未查到原任务，请核对提交时使用的账号与区域。" : "请核对服务地址和模型接口。"
            case 429: message = "请求过于频繁或额度不足，请在服务商平台核对。"
            default: message = method == "GET" ? "请稍后再查询原任务。" : "请在服务商平台检查提交记录，避免重复生成。"
            }
            if method == "POST", [400, 401, 403, 404, 405, 422, 429].contains(http.statusCode),
               url.path.hasPrefix("/v1/videos/") {
                throw KlingOfficialVideoClient.SubmissionFailure(reason: "HTTP \(http.statusCode) · " + message)
            }
            throw AIVideoToolError.generationFailed("HTTP \(http.statusCode) · " + message)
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
            let session = URLSession(configuration: cfg, delegate: BlockRedirects(), delegateQueue: nil)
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

    /// Explicit gender label for preventing voice-gender or portrait-gender mismatches.
    public var genderLabel: String? {
        switch self {
        case .warmFemale, .brightFemale: return "女性"
        case .steadyMale, .deepMale: return "男性"
        case .narrator: return nil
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

public enum WuMindDialoguePacingRepairMode: String, Sendable, Equatable {
    case expandToFit
    case tightenToFit
}

public enum WuMindScriptPolishMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case faithfulDetail
    case expandDurationSameScene

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .faithfulDetail: return "保真精修（不改剧情/台词）"
        case .expandDurationSameScene: return "同场扩时长（保留原戏）"
        }
    }

    public var shortLabel: String {
        switch self {
        case .faithfulDetail: return "保真精修"
        case .expandDurationSameScene: return "同场扩时长"
        }
    }

    public var detail: String {
        switch self {
        case .faithfulDetail:
            return "保持原镜数、剧情、角色与原台词不变，仅增强画面光影、动作微表情、运镜与音效"
        case .expandDurationSameScene:
            return "完整保留原剧情、角色与原台词，仅在同场景内穿插反应/空镜以补足目标时长"
        }
    }
}

public enum WuMindScriptImportMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case strictOriginal
    case expandToDuration

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .strictOriginal: return "严格按原脚本拆解（不改剧情/台词/不凑时长）"
        case .expandToDuration: return "按目标时长扩充拆解（保留原戏，同场补空镜）"
        }
    }

    public var shortLabel: String {
        switch self {
        case .strictOriginal: return "严格忠实原稿"
        case .expandToDuration: return "按时长扩充"
        }
    }

    public var detail: String {
        switch self {
        case .strictOriginal:
            return "逐句按原剧本顺序精准拆镜，绝不改台词、不加戏、不强凑目标时长，杜绝镜头重叠与时间倒流"
        case .expandToDuration:
            return "保留全部原角色与原台词顺序，在同场景穿插反应/空镜以匹配目标集长"
        }
    }
}

public enum WuMindContinuityIssueKind: String, Codable, Equatable, Sendable {
    case causalRewind
    case highOverlap
    case duplicateDialogue
    case propOrLogicMismatch
}

public struct WuMindContinuityIssue: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: WuMindContinuityIssueKind
    public let firstShotIndex: Int
    public let secondShotIndex: Int
    public let firstShotID: UUID
    public let secondShotID: UUID
    public let summary: String

    public init(
        kind: WuMindContinuityIssueKind,
        firstShotIndex: Int,
        secondShotIndex: Int,
        firstShotID: UUID,
        secondShotID: UUID,
        summary: String
    ) {
        self.id = "\(kind.rawValue)-\(firstShotIndex)-\(secondShotIndex)"
        self.kind = kind
        self.firstShotIndex = firstShotIndex
        self.secondShotIndex = secondShotIndex
        self.firstShotID = firstShotID
        self.secondShotID = secondShotID
        self.summary = summary
    }
}

public struct WuMindShotPacingFixOptions: Equatable, Sendable {
    public let effectiveSeconds: Int
    public let isUnderBudget: Bool
    public let isOverBudget: Bool
    public let directDurationTarget: Int?
    public let tightenToDurationTarget: Int?
    public let idealCharRangeForCurrentDuration: ClosedRange<Int>
    public let canSplitShot: Bool

    public init(
        effectiveSeconds: Int,
        isUnderBudget: Bool,
        isOverBudget: Bool,
        directDurationTarget: Int?,
        tightenToDurationTarget: Int?,
        idealCharRangeForCurrentDuration: ClosedRange<Int>,
        canSplitShot: Bool
    ) {
        self.effectiveSeconds = effectiveSeconds
        self.isUnderBudget = isUnderBudget
        self.isOverBudget = isOverBudget
        self.directDurationTarget = directDurationTarget
        self.tightenToDurationTarget = tightenToDurationTarget
        self.idealCharRangeForCurrentDuration = idealCharRangeForCurrentDuration
        self.canSplitShot = canSplitShot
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

public struct WuMindDialogueBeat: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var characterID: UUID?
    public var speakerName: String
    public var text: String
    public var emotionTone: String
    public var startSeconds: Double
    public var endSeconds: Double
    public var isVoiceOver: Bool
    public var listenerCharacterIDs: [UUID]

    public init(
        id: UUID = UUID(),
        characterID: UUID? = nil,
        speakerName: String,
        text: String,
        emotionTone: String = "",
        startSeconds: Double = 0.0,
        endSeconds: Double = 3.0,
        isVoiceOver: Bool = false,
        listenerCharacterIDs: [UUID] = []
    ) {
        self.id = id
        self.characterID = characterID
        self.speakerName = speakerName
        self.text = text
        self.emotionTone = emotionTone
        self.startSeconds = max(0.0, startSeconds)
        self.endSeconds = max(self.startSeconds + 0.5, endSeconds)
        self.isVoiceOver = isVoiceOver
        self.listenerCharacterIDs = listenerCharacterIDs
    }

    private enum CodingKeys: String, CodingKey {
        case id, characterID, speakerName, text, emotionTone, startSeconds, endSeconds, isVoiceOver, listenerCharacterIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let characterID = try c.decodeIfPresent(UUID.self, forKey: .characterID)
        let speakerName = try c.decodeIfPresent(String.self, forKey: .speakerName) ?? ""
        let text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        let emotionTone = try c.decodeIfPresent(String.self, forKey: .emotionTone) ?? ""
        let startSeconds = try c.decodeIfPresent(Double.self, forKey: .startSeconds) ?? 0.0
        let endSeconds = try c.decodeIfPresent(Double.self, forKey: .endSeconds) ?? (startSeconds + 3.0)
        let isVoiceOver = try c.decodeIfPresent(Bool.self, forKey: .isVoiceOver) ?? false
        let listenerCharacterIDs = try c.decodeIfPresent([UUID].self, forKey: .listenerCharacterIDs) ?? []
        self.init(
            id: id,
            characterID: characterID,
            speakerName: speakerName,
            text: text,
            emotionTone: emotionTone,
            startSeconds: startSeconds,
            endSeconds: endSeconds,
            isVoiceOver: isVoiceOver,
            listenerCharacterIDs: listenerCharacterIDs
        )
    }
}

public struct WuMindDramaSceneAsset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var layoutDescription: String
    public var lightingAndPalette: String
    public var keyProps: String
    public var stagingMap: String
    public var anchorImageBase64: String?
    public var stageMap: WuMindSceneStageMap?

    public init(
        id: UUID = UUID(),
        name: String,
        layoutDescription: String = "",
        lightingAndPalette: String = "",
        keyProps: String = "",
        stagingMap: String = "",
        anchorImageBase64: String? = nil,
        stageMap: WuMindSceneStageMap? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.layoutDescription = layoutDescription
        self.lightingAndPalette = lightingAndPalette
        self.keyProps = keyProps
        self.stagingMap = stagingMap
        self.anchorImageBase64 = anchorImageBase64
        self.stageMap = stageMap
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, layoutDescription, lightingAndPalette, keyProps, stagingMap, anchorImageBase64, stageMap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "主场景",
            layoutDescription: try c.decodeIfPresent(String.self, forKey: .layoutDescription) ?? "",
            lightingAndPalette: try c.decodeIfPresent(String.self, forKey: .lightingAndPalette) ?? "",
            keyProps: try c.decodeIfPresent(String.self, forKey: .keyProps) ?? "",
            stagingMap: try c.decodeIfPresent(String.self, forKey: .stagingMap) ?? "",
            anchorImageBase64: try c.decodeIfPresent(String.self, forKey: .anchorImageBase64),
            stageMap: try c.decodeIfPresent(WuMindSceneStageMap.self, forKey: .stageMap)
        )
    }
}

public enum WuMindQAStatus: String, Codable, CaseIterable, Equatable, Sendable {
    case unchecked
    case passed
    case warning
    case failed

    public var displayName: String {
        switch self {
        case .unchecked: return "待质检"
        case .passed: return "质检通过"
        case .warning: return "待复核"
        case .failed: return "质检未通过"
        }
    }
}

public struct WuMindShotQAReport: Codable, Equatable, Sendable {
    public var status: WuMindQAStatus
    public var score: Int
    public var dialogueMatchRatio: Double?
    public var transcribedDialogue: String?
    public var issues: [String]
    public var checkedAt: Date
    public var takeID: UUID?
    public var videoFilename: String?

    public init(
        status: WuMindQAStatus,
        score: Int,
        dialogueMatchRatio: Double? = nil,
        transcribedDialogue: String? = nil,
        issues: [String] = [],
        checkedAt: Date = Date(),
        takeID: UUID? = nil,
        videoFilename: String? = nil
    ) {
        self.status = status
        self.score = max(0, min(100, score))
        self.dialogueMatchRatio = dialogueMatchRatio
        self.transcribedDialogue = transcribedDialogue
        self.issues = issues
        self.checkedAt = checkedAt
        self.takeID = takeID
        self.videoFilename = videoFilename
    }

    private enum CodingKeys: String, CodingKey {
        case status, score, dialogueMatchRatio, transcribedDialogue, issues, checkedAt
        case takeID, videoFilename
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            status: try c.decodeIfPresent(WuMindQAStatus.self, forKey: .status) ?? .unchecked,
            score: try c.decodeIfPresent(Int.self, forKey: .score) ?? 0,
            dialogueMatchRatio: try c.decodeIfPresent(Double.self, forKey: .dialogueMatchRatio),
            transcribedDialogue: try c.decodeIfPresent(String.self, forKey: .transcribedDialogue),
            issues: try c.decodeIfPresent([String].self, forKey: .issues) ?? [],
            checkedAt: try c.decodeIfPresent(Date.self, forKey: .checkedAt) ?? Date(),
            takeID: try c.decodeIfPresent(UUID.self, forKey: .takeID),
            videoFilename: try c.decodeIfPresent(String.self, forKey: .videoFilename)
        )
    }
}

public struct WuMindDurationOptimizationPlan: Equatable, Sendable {
    public let originalBilledSeconds: Int
    public let optimizedBilledSeconds: Int
    public let savedSeconds: Int
    public let savedPercent: Double
    public let adjustedShotDurations: [UUID: Double]
    public let splitSuggestions: [UUID: String]
    public let summary: String

    public init(
        originalBilledSeconds: Int,
        optimizedBilledSeconds: Int,
        savedSeconds: Int,
        savedPercent: Double,
        adjustedShotDurations: [UUID: Double],
        splitSuggestions: [UUID: String],
        summary: String
    ) {
        self.originalBilledSeconds = originalBilledSeconds
        self.optimizedBilledSeconds = optimizedBilledSeconds
        self.savedSeconds = savedSeconds
        self.savedPercent = savedPercent
        self.adjustedShotDurations = adjustedShotDurations
        self.splitSuggestions = splitSuggestions
        self.summary = summary
    }
}

public struct WuMindEpisodeBudgetEstimate: Equatable, Sendable {
    public let pendingShotCount: Int
    public let lockedOrRenderedCount: Int
    public let timelineSeconds: Int
    public let billedVideoSeconds: Int
    public let wastedSeconds: Int
    public let videoCostYuan: Double
    public let videoCostUSD: Double
    public let imageCostYuan: Double
    public let ttsAndQACostYuan: Double
    public let reshootReserveYuan: Double
    public let totalEstimatedYuan: Double
    public let budgetCapYuan: Double?
    public let exceedsBudgetCap: Bool

    public init(
        pendingShotCount: Int,
        lockedOrRenderedCount: Int,
        timelineSeconds: Int,
        billedVideoSeconds: Int,
        wastedSeconds: Int,
        videoCostYuan: Double,
        videoCostUSD: Double,
        imageCostYuan: Double,
        ttsAndQACostYuan: Double,
        reshootReserveYuan: Double,
        totalEstimatedYuan: Double,
        budgetCapYuan: Double?,
        exceedsBudgetCap: Bool
    ) {
        self.pendingShotCount = pendingShotCount
        self.lockedOrRenderedCount = lockedOrRenderedCount
        self.timelineSeconds = timelineSeconds
        self.billedVideoSeconds = billedVideoSeconds
        self.wastedSeconds = wastedSeconds
        self.videoCostYuan = videoCostYuan
        self.videoCostUSD = videoCostUSD
        self.imageCostYuan = imageCostYuan
        self.ttsAndQACostYuan = ttsAndQACostYuan
        self.reshootReserveYuan = reshootReserveYuan
        self.totalEstimatedYuan = totalEstimatedYuan
        self.budgetCapYuan = budgetCapYuan
        self.exceedsBudgetCap = exceedsBudgetCap
    }
}

public struct WuMindEpisodeQASummary: Equatable, Sendable {
    public let totalShots: Int
    public let renderedShots: Int
    public let lockedShots: Int
    public let passedShots: Int
    public let warningShots: Int
    public let failedShots: Int
    public let uncheckedShots: Int
    public let actualDurationSeconds: Double
    public let targetDurationSeconds: Int
    public let durationMeetsTarget: Bool
    public let overBudgetDialogueShotIDs: [UUID]
    public let issues: [String]

    public init(
        totalShots: Int,
        renderedShots: Int,
        lockedShots: Int,
        passedShots: Int,
        warningShots: Int,
        failedShots: Int,
        uncheckedShots: Int,
        actualDurationSeconds: Double,
        targetDurationSeconds: Int,
        durationMeetsTarget: Bool,
        overBudgetDialogueShotIDs: [UUID],
        issues: [String]
    ) {
        self.totalShots = totalShots
        self.renderedShots = renderedShots
        self.lockedShots = lockedShots
        self.passedShots = passedShots
        self.warningShots = warningShots
        self.failedShots = failedShots
        self.uncheckedShots = uncheckedShots
        self.actualDurationSeconds = actualDurationSeconds
        self.targetDurationSeconds = targetDurationSeconds
        self.durationMeetsTarget = durationMeetsTarget
        self.overBudgetDialogueShotIDs = overBudgetDialogueShotIDs
        self.issues = issues
    }
}

public struct WuMindDramaCharacter: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var roleSummary: String
    public var appearanceTag: String
    public var voicePreset: WuMindDramaVoicePreset
    public var referenceImageBase64: String?
    public var actorKey: String
    public var wardrobeTag: String
    public var sideProfileImageBase64: String?
    public var fullBodyImageBase64: String?
    public var expressionNotes: String
    public var portraitRevision: Int

    public init(
        id: UUID = UUID(),
        name: String,
        roleSummary: String,
        appearanceTag: String,
        voicePreset: WuMindDramaVoicePreset,
        referenceImageBase64: String? = nil,
        actorKey: String = "",
        wardrobeTag: String = "",
        sideProfileImageBase64: String? = nil,
        fullBodyImageBase64: String? = nil,
        expressionNotes: String = "",
        portraitRevision: Int = 1
    ) {
        self.id = id
        self.name = name
        self.roleSummary = roleSummary
        self.appearanceTag = appearanceTag
        self.voicePreset = voicePreset
        self.referenceImageBase64 = referenceImageBase64
        let cleanKey = actorKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.actorKey = cleanKey.isEmpty ? name : cleanKey
        self.wardrobeTag = wardrobeTag
        self.sideProfileImageBase64 = sideProfileImageBase64
        self.fullBodyImageBase64 = fullBodyImageBase64
        self.expressionNotes = expressionNotes
        self.portraitRevision = max(1, portraitRevision)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, roleSummary, appearanceTag, voicePreset, referenceImageBase64
        case actorKey, wardrobeTag, sideProfileImageBase64, fullBodyImageBase64, expressionNotes
        case portraitRevision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let name = try c.decode(String.self, forKey: .name)
        let roleSummary = try c.decodeIfPresent(String.self, forKey: .roleSummary) ?? ""
        let appearanceTag = try c.decodeIfPresent(String.self, forKey: .appearanceTag) ?? ""
        let voicePreset = try c.decodeIfPresent(WuMindDramaVoicePreset.self, forKey: .voicePreset) ?? .steadyMale
        let ref = try c.decodeIfPresent(String.self, forKey: .referenceImageBase64)
        let actorKey = try c.decodeIfPresent(String.self, forKey: .actorKey) ?? ""
        let wardrobeTag = try c.decodeIfPresent(String.self, forKey: .wardrobeTag) ?? ""
        let sideProfile = try c.decodeIfPresent(String.self, forKey: .sideProfileImageBase64)
        let fullBody = try c.decodeIfPresent(String.self, forKey: .fullBodyImageBase64)
        let expressionNotes = try c.decodeIfPresent(String.self, forKey: .expressionNotes) ?? ""
        let portraitRevision = try c.decodeIfPresent(Int.self, forKey: .portraitRevision) ?? 1
        self.init(
            id: id,
            name: name,
            roleSummary: roleSummary,
            appearanceTag: appearanceTag,
            voicePreset: voicePreset,
            referenceImageBase64: ref,
            actorKey: actorKey,
            wardrobeTag: wardrobeTag,
            sideProfileImageBase64: sideProfile,
            fullBodyImageBase64: fullBody,
            expressionNotes: expressionNotes,
            portraitRevision: portraitRevision
        )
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
        case .unifiedNeuralDubbing: return "全片统一配音"
        case .nativeOnly: return "仅保留视频原生音"
        }
    }

    public var summary: String {
        switch self {
        case .smartAuto:
            return "优先保留原声，无声镜头使用本机语音或已开启的云端音色。"
        case .unifiedNeuralDubbing:
            return "使用本机语音或已开启的云端音色，配音时静音原声。"
        case .nativeOnly:
            return "仅保留原片音轨。"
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
    public var billedSeconds: Int?
    public var actualCostYuan: Double?
    public var hasVideoBillingReceipt: Bool?
    public var soundInputs: WuMindDramaSoundInputs?
    public var previousSound: WuMindDramaSoundVersion?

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
        createdAt: Date = Date(),
        billedSeconds: Int? = nil,
        actualCostYuan: Double? = nil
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
        self.billedSeconds = billedSeconds
        self.actualCostYuan = actualCostYuan
    }

    private enum CodingKeys: String, CodingKey {
        case id, takeNumber, engine, modelID, promptUsed, revisionNote
        case videoFilename, originalVideoFilename, durationSeconds, estimatedCostYuan
        case usedReferenceImage, hasNativeAudio, hasDubbedAudio, usedKeyframeAnchor, usedLastFrame, usedSubjectReference
        case gatewayJobID, upstreamRoute, isStarred, createdAt, billedSeconds, actualCostYuan, hasVideoBillingReceipt, soundInputs, previousSound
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
        self.billedSeconds = try c.decodeIfPresent(Int.self, forKey: .billedSeconds)
        self.actualCostYuan = try c.decodeIfPresent(Double.self, forKey: .actualCostYuan)
        self.hasVideoBillingReceipt = try c.decodeIfPresent(Bool.self, forKey: .hasVideoBillingReceipt)
        soundInputs = try c.decodeIfPresent(WuMindDramaSoundInputs.self, forKey: .soundInputs)
        previousSound = try c.decodeIfPresent(WuMindDramaSoundVersion.self, forKey: .previousSound)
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
    public var independentCaption: Bool?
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
    public var dialogueBeats: [WuMindDialogueBeat]
    public var cameraBlockingNote: String
    public var isLocked: Bool
    public var continuity: WuMindDramaContinuity?
    public var pendingOwnKling: WuMindOwnKlingReceipt?
    public var pendingGatewayJobID: String?
    public var pendingModelID: String?
    public var pendingRequestedSeconds: Int?
    public var pendingSubmittedAt: Date?
    public var pendingIdempotencyKey: String?
    public var pendingSubmission: WuMindDramaSubmission?
    public var qaReport: WuMindShotQAReport?
    public var performanceCues: [WuMindPerformanceCue]
    public var cameraRig: WuMindStageCameraRig?
    public var liveActionFusion: WuMindLiveActionFusionSpec?
    public var regionEditSpec: WuMindVideoRegionEditSpec?
    public var localizedTracks: [String: WuMindLocalizedShotTrack]
    public var mergedSceneGroupID: String?
    public var needsVisualReview: Bool
    public var keyframePortraitRevisions: [UUID: Int]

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
        voiceoverEnabled: Bool = true,
        dialogueBeats: [WuMindDialogueBeat] = [],
        cameraBlockingNote: String = "",
        isLocked: Bool = false,
        pendingOwnKling: WuMindOwnKlingReceipt? = nil,
        pendingGatewayJobID: String? = nil,
        pendingModelID: String? = nil,
        pendingRequestedSeconds: Int? = nil,
        pendingSubmittedAt: Date? = nil,
        pendingIdempotencyKey: String? = nil,
        qaReport: WuMindShotQAReport? = nil,
        performanceCues: [WuMindPerformanceCue] = [],
        cameraRig: WuMindStageCameraRig? = nil,
        liveActionFusion: WuMindLiveActionFusionSpec? = nil,
        regionEditSpec: WuMindVideoRegionEditSpec? = nil,
        localizedTracks: [String: WuMindLocalizedShotTrack] = [:],
        mergedSceneGroupID: String? = nil,
        needsVisualReview: Bool = false,
        keyframePortraitRevisions: [UUID: Int] = [:]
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
        self.appearingCharacterIDs = Array(appearingCharacterIDs.prefix(6))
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
        self.dialogueBeats = dialogueBeats
        self.cameraBlockingNote = cameraBlockingNote
        self.isLocked = isLocked
        self.pendingOwnKling = pendingOwnKling
        self.pendingGatewayJobID = pendingGatewayJobID
        self.pendingModelID = pendingModelID
        self.pendingRequestedSeconds = pendingRequestedSeconds
        self.pendingSubmittedAt = pendingSubmittedAt
        self.pendingIdempotencyKey = pendingIdempotencyKey
        self.qaReport = qaReport
        self.performanceCues = performanceCues
        self.cameraRig = cameraRig
        self.liveActionFusion = liveActionFusion
        self.regionEditSpec = regionEditSpec
        self.localizedTracks = localizedTracks
        self.mergedSceneGroupID = mergedSceneGroupID
        self.needsVisualReview = needsVisualReview
        self.keyframePortraitRevisions = keyframePortraitRevisions
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, cameraFraming, cameraMovement
        case sceneSetting, sceneGroup, actionBeat, emotionTone, sfxCue, storyBeatTag
        case visualPrompt, dialogue, subtitleText, independentCaption
        case characterID, appearingCharacterIDs, keyframeImageBase64, endKeyframeImageBase64, extraReferenceImagesBase64, cameraPreset, transitionToNext, userDidCustomTrim
        case durationSeconds, trimStartSeconds, trimEndSeconds
        case preferredEngine, preferredManagedModelID, preferredResolution, preferredAudioMode
        case takes, activeTakeID, subtitleEnabled, voiceoverEnabled
        case dialogueBeats, cameraBlockingNote, isLocked, continuity
        case pendingOwnKling, pendingGatewayJobID, pendingModelID, pendingRequestedSeconds, pendingSubmittedAt, pendingIdempotencyKey, pendingSubmission
        case qaReport
        case performanceCues, cameraRig, liveActionFusion, regionEditSpec, localizedTracks, mergedSceneGroupID
        case needsVisualReview, keyframePortraitRevisions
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
        let dialogueBeats = try c.decodeIfPresent([WuMindDialogueBeat].self, forKey: .dialogueBeats) ?? []
        let cameraBlockingNote = try c.decodeIfPresent(String.self, forKey: .cameraBlockingNote) ?? ""
        let isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        let pendingJobID = try c.decodeIfPresent(String.self, forKey: .pendingGatewayJobID)
        let pendingModelID = try c.decodeIfPresent(String.self, forKey: .pendingModelID)
        let pendingSec = try c.decodeIfPresent(Int.self, forKey: .pendingRequestedSeconds)
        let pendingAt = try c.decodeIfPresent(Date.self, forKey: .pendingSubmittedAt)
        let pendingIdem = try c.decodeIfPresent(String.self, forKey: .pendingIdempotencyKey)
        let qaReport = try c.decodeIfPresent(WuMindShotQAReport.self, forKey: .qaReport)
        let performanceCues = try c.decodeIfPresent([WuMindPerformanceCue].self, forKey: .performanceCues) ?? []
        let cameraRig = try c.decodeIfPresent(WuMindStageCameraRig.self, forKey: .cameraRig)
        let liveActionFusion = try c.decodeIfPresent(WuMindLiveActionFusionSpec.self, forKey: .liveActionFusion)
        let regionEditSpec = try c.decodeIfPresent(WuMindVideoRegionEditSpec.self, forKey: .regionEditSpec)
        let localizedTracks = try c.decodeIfPresent([String: WuMindLocalizedShotTrack].self, forKey: .localizedTracks) ?? [:]
        let mergedSceneGroupID = try c.decodeIfPresent(String.self, forKey: .mergedSceneGroupID)
        let needsVisualReview = try c.decodeIfPresent(Bool.self, forKey: .needsVisualReview) ?? false
        let keyframePortraitRevisions = try c.decodeIfPresent([UUID: Int].self, forKey: .keyframePortraitRevisions) ?? [:]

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
            voiceoverEnabled: voiceoverEnabled,
            dialogueBeats: dialogueBeats,
            cameraBlockingNote: cameraBlockingNote,
            isLocked: isLocked,
            pendingOwnKling: try c.decodeIfPresent(WuMindOwnKlingReceipt.self, forKey: .pendingOwnKling),
            pendingGatewayJobID: pendingJobID,
            pendingModelID: pendingModelID,
            pendingRequestedSeconds: pendingSec,
            pendingSubmittedAt: pendingAt,
            pendingIdempotencyKey: pendingIdem,
            qaReport: qaReport,
            performanceCues: performanceCues,
            cameraRig: cameraRig,
            liveActionFusion: liveActionFusion,
            regionEditSpec: regionEditSpec,
            localizedTracks: localizedTracks,
            mergedSceneGroupID: mergedSceneGroupID,
            needsVisualReview: needsVisualReview,
            keyframePortraitRevisions: keyframePortraitRevisions
        )
        independentCaption = try c.decodeIfPresent(Bool.self, forKey: .independentCaption)
        continuity = try c.decodeIfPresent(WuMindDramaContinuity.self, forKey: .continuity)
        pendingSubmission = try c.decodeIfPresent(WuMindDramaSubmission.self, forKey: .pendingSubmission)
    }

    public var activeTake: WuMindShotTake? {
        if let activeTakeID, let match = takes.first(where: { $0.id == activeTakeID }) {
            return match
        }
        return takes.last
    }

    /// Returns `qaReport` ONLY if it strictly matches the currently active take version and video file.
    /// Prevents stale QA pass results from an earlier take from falsely approving a newly reshot or switched take.
    public var activeTakeQAReport: WuMindShotQAReport? {
        guard let report = qaReport else { return nil }
        if let active = activeTake {
            guard report.takeID == active.id else { return nil }
            if let repFile = report.videoFilename, !repFile.isEmpty, repFile != active.videoFilename {
                return nil
            }
            return report
        }
        return report.takeID == nil ? report : nil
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
    public var sceneLibrary: [WuMindDramaSceneAsset]
    public var budgetCapYuan: Double?
    public var allowSilentRefFallback: Bool
    public var actualSpentYuan: Double
    public var storyBible: WuMindStoryBible
    public var postGradePreset: WuMindPostGradePreset
    public var activeDirectorCutStyle: WuMindDirectorCutStyle
    public var snapshots: [WuMindProjectSnapshot]
    public var sourceScriptText: String?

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
        updatedAt: Date = Date(),
        sceneLibrary: [WuMindDramaSceneAsset] = [],
        budgetCapYuan: Double? = nil,
        allowSilentRefFallback: Bool = false,
        actualSpentYuan: Double = 0.0,
        storyBible: WuMindStoryBible = WuMindStoryBible(),
        postGradePreset: WuMindPostGradePreset = .cinemaNeutral,
        activeDirectorCutStyle: WuMindDirectorCutStyle = .original,
        snapshots: [WuMindProjectSnapshot] = [],
        sourceScriptText: String? = nil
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
        self.sceneLibrary = sceneLibrary
        self.budgetCapYuan = budgetCapYuan
        self.allowSilentRefFallback = allowSilentRefFallback
        self.actualSpentYuan = max(0.0, actualSpentYuan)
        self.storyBible = storyBible
        self.postGradePreset = postGradePreset
        self.activeDirectorCutStyle = activeDirectorCutStyle
        self.snapshots = snapshots
        self.sourceScriptText = sourceScriptText
    }

    private enum CodingKeys: String, CodingKey {
        case id, seriesID, seriesTitle, episodeNumber, previousEpisodeSummary
        case title, premise, genre, targetDurationSeconds, episodeSynopsis, resolution, aspectRatio
        case visualStyleAnchor, autoLockCharacterPortraits, sequentialContinuityMode, audioMode, defaultManagedModelID, transitionStyle, subtitleStyle
        case bgmTrackPreset, bgmCustomFilename, bgmVolume, bgmAutoDucking, kenBurnsEnabled, showSafeAreaGuides, exportPreset
        case characters, shots, globalSubtitlesEnabled, globalVoiceoverEnabled
        case totalGenerations, singleShotReshoots, estimatedTotalCostYuan, createdAt, updatedAt
        case sceneLibrary, budgetCapYuan, allowSilentRefFallback, actualSpentYuan
        case storyBible, postGradePreset, activeDirectorCutStyle, snapshots, sourceScriptText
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
        let sceneLibrary = try c.decodeIfPresent([WuMindDramaSceneAsset].self, forKey: .sceneLibrary) ?? []
        let budgetCap = try c.decodeIfPresent(Double.self, forKey: .budgetCapYuan)
        let allowSilent = try c.decodeIfPresent(Bool.self, forKey: .allowSilentRefFallback) ?? false
        let actualSpent = try c.decodeIfPresent(Double.self, forKey: .actualSpentYuan) ?? cost
        let storyBible = try c.decodeIfPresent(WuMindStoryBible.self, forKey: .storyBible) ?? WuMindStoryBible()
        let postGradePreset = try c.decodeIfPresent(WuMindPostGradePreset.self, forKey: .postGradePreset) ?? .cinemaNeutral
        let activeCutStyle = try c.decodeIfPresent(WuMindDirectorCutStyle.self, forKey: .activeDirectorCutStyle) ?? .original
        let snapshots = try c.decodeIfPresent([WuMindProjectSnapshot].self, forKey: .snapshots) ?? []
        let sourceScriptText = try c.decodeIfPresent(String.self, forKey: .sourceScriptText)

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
            updatedAt: updatedAt,
            sceneLibrary: sceneLibrary,
            budgetCapYuan: budgetCap,
            allowSilentRefFallback: allowSilent,
            actualSpentYuan: actualSpent,
            storyBible: storyBible,
            postGradePreset: postGradePreset,
            activeDirectorCutStyle: activeCutStyle,
            snapshots: snapshots,
            sourceScriptText: sourceScriptText
        )
    }

    public func character(for shot: WuMindDramaShot) -> WuMindDramaCharacter? {
        guard let cid = shot.characterID else { return nil }
        return characters.first(where: { $0.id == cid })
    }

    public func sceneAsset(for shot: WuMindDramaShot) -> WuMindDramaSceneAsset? {
        guard !sceneLibrary.isEmpty else { return nil }
        let key = WuMindShortDramaEngine.normalizedSceneGroup(for: shot).lowercased()
        return sceneLibrary.first(where: {
            let nk = $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return nk == key || (!key.isEmpty && (nk.contains(key) || key.contains(nk)))
        })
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
            // Avoid wasting credits, slowing speech, or triggering off-script filler actions on coarse ladders
            // (e.g. [5, 10] for a 6s shot, or [5, 10, 15, 20, 30] on Wan 3.0 where 10s comfortably covers ~10s dialogue).
            if autoExtendForDialogue,
               let lower = sorted.last(where: { $0 < covering }) {
                let gap = Double(covering) - Double(lower)
                let deadAirIfCovering = Double(covering) - audit.estimatedSpeechSeconds
                if Double(covering) - shot.durationSeconds > 1.5,
                   shot.durationSeconds - Double(lower) <= 1.5 {
                    let safetyMargin = gap >= 3.0 ? 0.15 : 0.5
                    if Double(lower) >= audit.estimatedSpeechSeconds + safetyMargin {
                        return lower
                    }
                }
                if gap >= 4.0,
                   deadAirIfCovering >= 3.8,
                   Double(lower) >= 8.0,
                   audit.estimatedSpeechSeconds <= Double(lower) + 0.7 {
                    return lower
                }
            }
            return covering
        }
        return sorted.last ?? targetInt
    }

    public static func idealDialogueCharRange(forSeconds seconds: Int) -> ClosedRange<Int> {
        let s = max(3, seconds)
        switch s {
        case ...4: return 7...10
        case 5: return 10...13
        case 6: return 13...16
        case 7: return 16...20
        case 8: return 19...24
        case 9: return 22...28
        case 10: return 25...32
        case 11...12: return 29...37
        case 13...15: return 38...48
        default:
            let low = max(10, Int((Double(s) - 2.2) * 3.5))
            let high = max(low + 4, Int((Double(s) - 0.9) * 3.7))
            return low...high
        }
    }

    public static func pacingFixOptions(
        for shot: WuMindDramaShot,
        allowedDurations: [Int]
    ) -> WuMindShotPacingFixOptions {
        let sorted = Array(Set(allowedDurations.filter { $0 > 0 })).sorted()
        let ladder = sorted.isEmpty ? [5, 10] : sorted
        let effectiveSec = recommendedGenerationDuration(
            for: shot,
            allowedDurations: ladder,
            autoExtendForDialogue: !shot.userDidCustomTrim
        )
        let audit = dialogueSpeechAudit(dialogue: shot.dialogue, shotSeconds: Double(effectiveSec))
        let spokenLen = audit.charCount

        var directTarget: Int?
        var tightenTarget: Int?

        if audit.isUnderBudget {
            // Largest allowed step shorter than current effective duration that already fits existing dialogue.
            let fittingShorter = ladder.filter { $0 < effectiveSec && Double($0) >= audit.estimatedSpeechSeconds + 0.15 }
            if let best = fittingShorter.last {
                directTarget = best
            } else if let nextShorter = ladder.last(where: { $0 < effectiveSec }) {
                tightenTarget = nextShorter
            }
        } else if audit.isOverBudget {
            // Smallest allowed step longer than current effective duration that accommodates existing dialogue.
            if let best = ladder.first(where: { $0 > effectiveSec && Double($0) >= audit.estimatedSpeechSeconds + 0.5 }) {
                directTarget = best
            }
        }

        let canSplit = audit.isOverBudget && !shot.isLocked && spokenLen >= 10
        return WuMindShotPacingFixOptions(
            effectiveSeconds: effectiveSec,
            isUnderBudget: audit.isUnderBudget,
            isOverBudget: audit.isOverBudget,
            directDurationTarget: directTarget,
            tightenToDurationTarget: tightenTarget,
            idealCharRangeForCurrentDuration: idealDialogueCharRange(forSeconds: effectiveSec),
            canSplitShot: canSplit
        )
    }

    public static func singleShotDialoguePacingRepairPrompt(
        shot: WuMindDramaShot,
        characterName: String,
        projectTitle: String,
        targetSeconds: Int,
        mode: WuMindDialoguePacingRepairMode
    ) -> String {
        let range = idealDialogueCharRange(forSeconds: targetSeconds)
        let actionDesc = mode == .expandToFit
            ? "在不改变原意、剧情走向、人物性格与语气的前提下，自然丰富台词细节与压迫感/情绪张力，把汉字数控制在 \(range.lowerBound)~\(range.upperBound) 字（适配 \(targetSeconds) 秒正常语速，不拖慢）。"
            : "在不丢失核心信息、冲突点与人物口吻的前提下，精简赘余字词，把汉字数控制在 \(range.lowerBound)~\(range.upperBound) 字（适配 \(targetSeconds) 秒自然语速，不抢拍不漏词）。"
        return """
        你是顶级微短剧台词精修编剧。请只修改《\(sanitizedProjectTitle(projectTitle))》这一镜的一句对白，严格只返回 JSON 对象：{"dialogue":"新台词"}（禁止 markdown 代码块、禁止解释文字、禁止在台词里使用英文双引号）。

        - 说话角色：\(characterName)
        - 情绪语气：\(shot.emotionTone.isEmpty ? "自然贴合情境" : shot.emotionTone)
        - 场景动作：\(shot.actionBeat.isEmpty ? shot.visualPrompt : shot.actionBeat)
        - 目标镜头时长：\(targetSeconds) 秒
        - 目标字数范围（不含标点）：\(range.lowerBound)~\(range.upperBound) 字
        - 原台词：\(shot.dialogue)
        - 修改要求：\(actionDesc)
        """
    }

    public static func batchDialoguePacingRepairPrompt(
        shots: [(index: Int, shot: WuMindDramaShot, characterName: String, targetSeconds: Int, mode: WuMindDialoguePacingRepairMode)],
        projectTitle: String
    ) -> String {
        var lines: [String] = []
        for entry in shots {
            let range = idealDialogueCharRange(forSeconds: entry.targetSeconds)
            let modeLabel = entry.mode == .expandToFit ? "适度丰富补足" : "精简凝练"
            let actionSnippet = (entry.shot.actionBeat.isEmpty ? entry.shot.visualPrompt : entry.shot.actionBeat)
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(80)
            lines.append("""
            - id: "\(entry.shot.id.uuidString)" | 第\(entry.index + 1)镜 | 角色：\(entry.characterName) | 情绪：\(entry.shot.emotionTone.isEmpty ? "自然" : entry.shot.emotionTone) | 目标时长：\(entry.targetSeconds)s | 要求：\(modeLabel)至 \(range.lowerBound)~\(range.upperBound) 个汉字（不含标点） | 画面：\(actionSnippet) | 原台词：\(entry.shot.dialogue)
            """)
        }
        return """
        你是顶级微短剧台词精修编剧。请一次性精修《\(sanitizedProjectTitle(projectTitle))》中节奏偏短或偏长的镜头对白，保留原剧情逻辑、人物关系与语气张力，严禁改动无关信息或引入新场景。

        严格只输出合法 JSON（禁止 markdown 代码块与解释文字），格式：
        {"repairs":[{"id":"镜头UUID","dialogue":"修改后的台词"}]}

        待精修镜头：
        \(lines.joined(separator: "\n"))
        """
    }

    public static func parseDialoguePacingRepairMap(from rawText: String) -> [String: String] {
        var result: [String: String] = [:]
        let cleanedObj = extractJSONObject(from: rawText)
        guard let data = cleanedObj.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return result
        }

        func sanitize(_ value: String) -> String {
            var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if (s.hasPrefix("“") && s.hasSuffix("”")) || (s.hasPrefix("\"") && s.hasSuffix("\"")) {
                if s.count >= 2 {
                    s.removeFirst()
                    s.removeLast()
                }
            }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let repairs = json["repairs"] as? [[String: Any]] {
            for item in repairs {
                guard let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let dialogueRaw = item["dialogue"] as? String,
                      !id.isEmpty else { continue }
                let clean = sanitize(dialogueRaw)
                if !clean.isEmpty {
                    result[id] = clean
                }
            }
        }
        if result.isEmpty, let single = json["dialogue"] as? String {
            let clean = sanitize(single)
            if !clean.isEmpty {
                result["dialogue"] = clean
            }
        }
        if result.isEmpty {
            for (k, v) in json {
                guard let str = v as? String else { continue }
                let clean = sanitize(str)
                let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty && !clean.isEmpty {
                    result[key] = clean
                }
            }
        }
        return result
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

    /// Tail-frame inheritance is safe ONLY for true single-camera continuations (same room, same framing, same speaker,
    /// neither shot is a flashback). Across framing cuts (`中景→近景`) or speaker cuts (`助理→吴少`), blindly copying
    /// the previous shot's tail frame produces identical overlapping keyframes!
    public static func shouldInheritTailFrameAsKeyframe(
        from prev: WuMindDramaShot,
        to cur: WuMindDramaShot
    ) -> Bool {
        guard isSameScene(prev, cur),
              !isFlashbackShot(prev),
              !isFlashbackShot(cur),
              prev.cameraFraming == cur.cameraFraming,
              prev.characterID == cur.characterID else {
            return false
        }
        return true
    }

    private static let vehicleKeywords: [String] = [
        "豪车", "轿车", "汽车", "车门", "车灯", "车库", "车内", "车厢",
        "方向盘", "副驾驶", "主驾驶", "驾驶座", "开车", "座驾",
        "SUV", "suv", "跑车", "越野车", "奔驰", "宝马", "迈巴赫", "保时捷", "劳斯莱斯"
    ]

    public static func shotInvolvesVehicle(_ shot: WuMindDramaShot) -> Bool {
        let hay = "\(shot.title) \(shot.sceneGroup) \(shot.sceneSetting) \(shot.actionBeat) \(shot.visualPrompt) \(shot.dialogue)"
        return vehicleKeywords.contains(where: { hay.contains($0) })
    }

    public static func projectHasDedicatedDriver(_ project: WuMindShortDramaProject) -> Bool {
        let driverRoles = ["司机", "驾驶员", "专车", "代驾"]
        if project.characters.contains(where: { c in
            driverRoles.contains(where: { c.name.contains($0) || c.roleSummary.contains($0) })
        }) {
            return true
        }
        let explicitDriverCues = ["专车司机", "司机开车", "助理开车"]
        return project.shots.contains(where: { s in
            explicitDriverCues.contains(where: { s.dialogue.contains($0) })
        })
    }

    public static func extractedVehicleColor(in text: String) -> String? {
        let colors = ["黑色", "白色", "银色", "红色", "蓝色", "灰色", "绿色", "金色", "暗灰"]
        let vehicleNouns = ["豪车", "轿车", "汽车", "SUV", "suv", "跑车", "越野车", "座驾", "车", "奔驰", "宝马", "迈巴赫", "保时捷", "劳斯莱斯"]
        for color in colors {
            for noun in vehicleNouns {
                if text.contains("\(color)\(noun)") || text.contains("\(color)的\(noun)") {
                    return color
                }
            }
        }
        return nil
    }

    public static func vehicleAndPropContinuityDirective(
        for shot: WuMindDramaShot,
        project: WuMindShortDramaProject
    ) -> String? {
        guard shotInvolvesVehicle(shot) else { return nil }
        var anchorCandidate = ""
        for scene in project.sceneLibrary {
            let text = "\(scene.keyProps) \(scene.layoutDescription)"
            if vehicleKeywords.contains(where: { text.contains($0) }) {
                let clean = scene.keyProps.trimmingCharacters(in: .whitespacesAndNewlines)
                anchorCandidate = clean.isEmpty ? scene.layoutDescription.trimmingCharacters(in: .whitespacesAndNewlines) : clean
                break
            }
        }
        if anchorCandidate.isEmpty {
            for s in project.shots where shotInvolvesVehicle(s) {
                let hay = "\(s.title) \(s.sceneSetting) \(s.visualPrompt)"
                if let color = extractedVehicleColor(in: hay) {
                    anchorCandidate = "\(color)同款座驾（保持完全一致的车型、车身颜色、车灯造型与内饰色调）"
                    break
                }
            }
        }
        let vehicleAnchor = anchorCandidate.isEmpty
            ? "与全剧同一辆固定座驾（完全一致的车型、车身颜色、车灯造型与内饰色调）"
            : String(anchorCandidate.prefix(60))

        if !projectHasDedicatedDriver(project) {
            return "【自驾与载具物理逻辑铁律（中国左舵）】本剧无专职司机，由主角亲自驾驶！全剧锁定同一辆座驾（\(vehicleAnchor)），跨镜/跨场/跨集严禁换车、严禁更换车身颜色或内饰！上车镜必须走向并拉开左侧主驾驶车门（严禁开右侧副驾驶门），上车前主驾驶座与车内必须空无一人，绝对禁止凭空出现剧本未写明的司机或乘客！驾驶镜必须由主角本人坐左侧主驾驶位手握方向盘，副驾驶位保持无人（除非剧本明确写明同乘角色）。"
        }
        return "【载具一致性铁律】全剧锁定同一辆座驾（\(vehicleAnchor)），跨镜/跨场/跨集严禁换车、严禁更改车型/颜色/内饰，严禁凭空增减乘车人数或互换司机与乘客座位。"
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

    // MARK: - Voice Gender Guard, Off-Screen Detection, Speaker Attribution & Smart Auto-Trim

    /// Detects phone-only, voiceover-only, or off-screen characters that should NOT receive generated portraits
    /// or be counted as visible on-screen actors.
    public static func isOffScreenVoiceOnlyCharacter(_ character: WuMindDramaCharacter) -> Bool {
        let combined = "\(character.roleSummary) \(character.appearanceTag) \(character.wardrobeTag)"
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !combined.isEmpty else { return false }
        let markers = [
            "不出镜", "不露脸", "仅电话", "只通过电话", "只通过车载电话", "电话音",
            "画外音", "仅声音", "纯声音", "仅配音", "纯旁白", "仅语音",
            "off-screen", "offscreen", "voice-only", "voice only", "phone-only"
        ]
        return markers.contains { combined.contains($0) }
    }

    private static let strongFemaleKeywords: [String] = [
        "女助理", "女秘书", "女性", "女孩", "女生", "少女", "姑娘", "小姐", "女士",
        "夫人", "太太", "母亲", "妈妈", "老妈", "女儿", "姐姐", "妹妹", "女友",
        "女朋友", "妻子", "老婆", "女主", "闺蜜", "阿姨", "婆婆", "嫂子", "表妹",
        "学妹", "学姐", "太后", "皇后", "公主", "王妃", "娘娘", "丫鬟", "女总",
        "女老板", "女总裁", "女医生", "女警", "御姐", "萝莉", "女声",
        "female", "woman", "girl", "lady"
    ]

    private static let strongMaleKeywords: [String] = [
        "男助理", "男性", "男孩", "男生", "少年", "小伙", "先生", "父亲", "爸爸",
        "老爸", "儿子", "哥哥", "弟弟", "男友", "男朋友", "丈夫", "老公", "男主",
        "兄弟", "哥们", "死党", "二牛", "大叔", "老爷", "少爷", "吴少", "皇上",
        "皇帝", "太子", "王爷", "丞相", "将军", "侍卫", "男总", "男老板", "男总裁",
        "男医生", "男警", "霸总", "司机", "保安", "男声",
        "male", "man", "boy"
    ]

    /// Resolves a character's voice preset with fuzzy localized string matching and explicit gender-contradiction guard.
    /// Prevents missing/localized LLM voice strings (or contradictory male defaults) from assigning male voices to female roles.
    public static func resolveVoicePreset(
        raw: String?,
        name: String,
        roleSummary: String,
        appearanceTag: String
    ) -> WuMindDramaVoicePreset {
        let cleanRaw = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerRaw = cleanRaw.lowercased()
        let bio = "\(name) \(roleSummary) \(appearanceTag)".lowercased()

        let hasNarrator = bio.contains("旁白") || bio.contains("narrator")
        let hasStrongFemale = strongFemaleKeywords.contains { bio.contains($0) }
        let hasStrongMale = strongMaleKeywords.contains { bio.contains($0) }
        let hasBareFemaleOnly = !hasStrongMale && (bio.contains("女") || bio.contains("她")) && !bio.contains("男") && !bio.contains("男女")
        let hasBareMaleOnly = !hasStrongFemale && (bio.contains("男") || bio.contains("他")) && !bio.contains("女") && !bio.contains("男女")
        let inferredFemale = (hasStrongFemale && !hasStrongMale) || hasBareFemaleOnly
        let inferredMale = (hasStrongMale && !hasStrongFemale) || hasBareMaleOnly

        let prefersBrightFemale = bio.contains("助理") || bio.contains("秘书") || bio.contains("干练")
            || bio.contains("锐利") || bio.contains("总裁") || bio.contains("经理") || bio.contains("清亮")
            || bio.contains("御姐") || bio.contains("女警") || bio.contains("冷艳")
        let prefersDeepMale = bio.contains("低沉") || bio.contains("老总") || bio.contains("父亲")
            || bio.contains("皇上") || bio.contains("皇帝") || bio.contains("丞相") || bio.contains("大叔")
            || bio.contains("威严") || bio.contains("霸道") || bio.contains("成熟")

        // Step 1: exact enum or localized fuzzy match on raw
        var parsed: WuMindDramaVoicePreset? = WuMindDramaVoicePreset(rawValue: cleanRaw)
        if parsed == nil && !lowerRaw.isEmpty {
            if lowerRaw.contains("brightfemale") || lowerRaw.contains("干练女") || lowerRaw.contains("清亮女") || lowerRaw.contains("御姐") {
                parsed = .brightFemale
            } else if lowerRaw.contains("warmfemale") || lowerRaw.contains("温润女") || lowerRaw.contains("温柔女") || lowerRaw.contains("少女") || lowerRaw.contains("女声") || lowerRaw.contains("女") || lowerRaw.contains("female") {
                parsed = prefersBrightFemale ? .brightFemale : .warmFemale
            } else if lowerRaw.contains("deepmale") || lowerRaw.contains("低沉男") || lowerRaw.contains("磁性低") || lowerRaw.contains("大叔") || lowerRaw.contains("成熟男") {
                parsed = .deepMale
            } else if lowerRaw.contains("steadymale") || lowerRaw.contains("沉稳男") || lowerRaw.contains("男声") || lowerRaw.contains("男") || lowerRaw.contains("male") {
                parsed = prefersDeepMale ? .deepMale : .steadyMale
            } else if lowerRaw.contains("narrator") || lowerRaw.contains("旁白") || lowerRaw.contains("解说") {
                parsed = .narrator
            }
        }

        // Step 2: narrator priority when explicitly a narrator role
        if hasNarrator && (parsed == nil || parsed == .narrator) {
            return .narrator
        }

        // Step 3: gender-contradiction guard (e.g., female assistant wrongly defaulted to steadyMale)
        if inferredFemale {
            if let p = parsed, (p == .warmFemale || p == .brightFemale) {
                return p
            }
            return prefersBrightFemale ? .brightFemale : .warmFemale
        }
        if inferredMale {
            if let p = parsed, (p == .steadyMale || p == .deepMale) {
                return p
            }
            return prefersDeepMale ? .deepMale : .steadyMale
        }

        return parsed ?? .steadyMale
    }

    /// Matches the true speaker for a dialogue line, guarding against attributing addressed lines
    /// like "吴总，您父亲投的城南新酒店…" to the addressee ("吴少") instead of the speaker ("助理").
    public static func matchSpeakerCharacter(
        rawName: String?,
        dialogue: String,
        actionBeat: String,
        visualPrompt: String,
        characters: [WuMindDramaCharacter]
    ) -> WuMindDramaCharacter? {
        guard !characters.isEmpty else { return nil }
        let cleanRaw = (rawName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDialogue = dialogue.trimmingCharacters(in: .whitespacesAndNewlines)

        // Detect addressee in patterns like "吴总，您…" / "少爷，您…" / "陈队，您…"
        let addressedCharacter: WuMindDramaCharacter? = {
            guard !cleanDialogue.isEmpty else { return nil }
            let head = String(cleanDialogue.prefix(16))
            let honorificPattern = #"^([\p{Han}]{1,2})(总|少|爷|哥|姐|小姐|先生|医生|老师|警官|经理|老板|董|教授|主任|队长|陛下|殿下|大人)[，,：:\s]"#
            guard let regex = try? NSRegularExpression(pattern: honorificPattern),
                  let match = regex.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
                  let stemRange = Range(match.range(at: 1), in: head) else {
                return nil
            }
            let stem = String(head[stemRange])
            let fullMatchRange = Range(match.range(at: 0), in: head)
            let rest = fullMatchRange.map { String(head[$0.upperBound...]) } ?? ""
            let clearlyAddressingOther = rest.contains("您") || rest.contains("你") || cleanDialogue.contains("您父亲") || cleanDialogue.contains("您母亲") || cleanDialogue.contains("您的")
            guard clearlyAddressingOther, !stem.isEmpty else { return nil }
            return characters.first(where: { c in
                let cn = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return cn == stem || (stem.count == 1 && cn.hasPrefix(stem)) || (stem.count >= 2 && cn.contains(stem))
            })
        }()

        func matchByNameOrRole(_ target: String) -> WuMindDramaCharacter? {
            guard !target.isEmpty else { return nil }
            if let exact = characters.first(where: { $0.name == target }) {
                return exact
            }
            if let sub = characters.first(where: { $0.name.contains(target) || target.contains($0.name) }) {
                return sub
            }
            return characters.first(where: { c in
                let role = c.roleSummary.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !role.isEmpty && role != "核心角色" else { return false }
                return role.contains(target) || target.contains(role)
            })
        }

        let rawMatched = matchByNameOrRole(cleanRaw)
        if let rawMatched {
            // If raw speaker equals the person being politely addressed ("吴总，您…"), switch to another speaker.
            if let addressed = addressedCharacter, rawMatched.id == addressed.id, characters.count >= 2 {
                let hay = "\(actionBeat) \(visualPrompt)"
                let speechVerbs = ["说", "开口", "汇报", "提醒", "轻声", "低声", "道", "问", "答", "回应"]
                if let explicitOther = characters.first(where: { c in
                    c.id != addressed.id && !isOffScreenVoiceOnlyCharacter(c) &&
                    speechVerbs.contains(where: { hay.contains("\(c.name)\($0)") })
                }) {
                    return explicitOther
                }
                if let roleOther = characters.first(where: { c in
                    c.id != addressed.id && !isOffScreenVoiceOnlyCharacter(c) &&
                    (c.roleSummary.contains("助理") || c.roleSummary.contains("秘书") || c.name.contains("助理") || c.name.contains("秘书"))
                }) {
                    return roleOther
                }
                if let anyOther = characters.first(where: { $0.id != addressed.id && !isOffScreenVoiceOnlyCharacter($0) }) {
                    return anyOther
                }
            }
            return rawMatched
        }

        // No rawName match: inspect actionBeat/visualPrompt for speech verbs, avoiding the addressee.
        let hay = "\(actionBeat) \(visualPrompt)"
        let speechVerbs = ["说", "开口", "汇报", "提醒", "道", "问", "答", "笑", "叹", "冷笑"]
        if let verbal = characters.first(where: { c in
            (addressedCharacter == nil || c.id != addressedCharacter?.id) &&
            speechVerbs.contains(where: { hay.contains("\(c.name)\($0)") })
        }) {
            return verbal
        }
        if let addressed = addressedCharacter,
           let other = characters.first(where: { $0.id != addressed.id && !isOffScreenVoiceOnlyCharacter($0) }) {
            return other
        }
        return characters.first
    }

    /// Computes a smart trim window from normalized `[0, 1]` audio RMS envelope bins to remove
    /// silent lead-in and bloated dead-air tails (e.g., a 15s Wan 3.0 clip whose dialogue ends at 6.5s).
    /// Returns `nil` when no meaningful trimming is needed (`< 0.8s` saved).
    public static func computeSmartTrimWindow(
        envelopeBins: [Float],
        binDurationSeconds: Double,
        clipDurationSeconds: Double,
        hasDialogue: Bool,
        estimatedSpeechSeconds: Double,
        targetShotSeconds: Double
    ) -> (startSeconds: Double, endSeconds: Double)? {
        guard clipDurationSeconds >= 2.0, binDurationSeconds > 0 else { return nil }

        if !envelopeBins.isEmpty {
            let sorted = envelopeBins.sorted()
            let floorIdx = min(sorted.count - 1, max(0, Int(Double(sorted.count) * 0.25)))
            let noiseFloor = sorted[floorIdx]
            let threshold = max(0.08, min(0.28, noiseFloor * 2.2 + 0.04))

            var activeIndices: [Int] = []
            for (idx, amp) in envelopeBins.enumerated() where amp >= threshold {
                activeIndices.append(idx)
            }
            // Prefer sustained >= 2 consecutive active bins to avoid single-frame click spikes.
            var firstIdx: Int?
            var lastIdx: Int?
            if activeIndices.count >= 2 {
                for i in 0..<(activeIndices.count - 1) where activeIndices[i + 1] == activeIndices[i] + 1 {
                    if firstIdx == nil { firstIdx = activeIndices[i] }
                    lastIdx = activeIndices[i + 1]
                }
            }
            if firstIdx == nil {
                firstIdx = activeIndices.first
                lastIdx = activeIndices.last
            }

            if hasDialogue, let f = firstIdx, let l = lastIdx {
                let leadPad = 0.25
                let tailPad = 0.65
                var start = max(0.0, Double(f) * binDurationSeconds - leadPad)
                var end = min(clipDurationSeconds, Double(l + 1) * binDurationSeconds + tailPad)
                let minSafeDur = min(clipDurationSeconds, max(1.8, estimatedSpeechSeconds * 0.72))
                if end - start < minSafeDur {
                    end = min(clipDurationSeconds, start + minSafeDur)
                    if end - start < minSafeDur {
                        start = max(0.0, end - minSafeDur)
                    }
                }
                let savings = clipDurationSeconds - (end - start)
                return savings >= 0.8 ? (start, end) : nil
            }

            if !hasDialogue {
                let desired = max(2.5, min(targetShotSeconds > 0 ? targetShotSeconds + 0.8 : 4.5, 5.5))
                guard clipDurationSeconds > desired + 0.8 else { return nil }
                if let f = firstIdx {
                    let actionStart = max(0.0, Double(f) * binDurationSeconds - 0.3)
                    let clampedStart = min(actionStart, max(0.0, clipDurationSeconds - desired))
                    return (clampedStart, min(clipDurationSeconds, clampedStart + desired))
                }
                return (0.0, desired)
            }
        }

        // Fallback when audio track is silent or unavailable
        if hasDialogue && estimatedSpeechSeconds > 0 {
            let idealEnd = min(clipDurationSeconds, max(2.5, estimatedSpeechSeconds + 1.0))
            return (clipDurationSeconds - idealEnd >= 1.8) ? (0.0, idealEnd) : nil
        } else if !hasDialogue {
            let idealEnd = min(clipDurationSeconds, max(2.5, min(targetShotSeconds > 0 ? targetShotSeconds : 4.5, 5.5)))
            return (clipDurationSeconds - idealEnd >= 1.2) ? (0.0, idealEnd) : nil
        }
        return nil
    }

    /// Returns up to 6 deduplicated on-screen characters visible in frame (speaker first, then explicit co-stars,
    /// then any project cast member mentioned by name in title/visualPrompt/actionBeat).
    /// Off-screen phone/voiceover-only characters are excluded.
    public static func appearingCharacters(
        in shot: WuMindDramaShot,
        project: WuMindShortDramaProject
    ) -> [WuMindDramaCharacter] {
        var result: [WuMindDramaCharacter] = []
        var seenIDs = Set<UUID>()
        func appendIfPresent(_ id: UUID?) {
            guard let id, !seenIDs.contains(id), result.count < 6,
                  let found = project.characters.first(where: { $0.id == id }),
                  !isOffScreenVoiceOnlyCharacter(found) else { return }
            seenIDs.insert(id)
            result.append(found)
        }
        appendIfPresent(shot.characterID)
        for cid in shot.appearingCharacterIDs {
            appendIfPresent(cid)
        }
        let hay = "\(shot.title) \(shot.visualPrompt) \(shot.actionBeat)"
        for c in project.characters where result.count < 6 {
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

    public static let unidirectionalTimelineRule: String = """
    【时间线严格单向推进 & 相邻分镜零重叠铁律（极重要）】：
    - 第 N+1 镜的起点必须严格发生在第 N 镜结束后的下一秒，严禁时间倒流或回溯！
    - 严禁“先离场再补走前说话”的因果倒置：若剧情为“说完话再转身离开”，必须要么同镜完成「说话→转身离开」，要么第 N 镜「说完台词（人仍在场、不离场）」→第 N+1 镜「转身离开/听者反应」；绝对禁止第 N 镜无台词先走、第 N+1 镜又倒回离开前说台词！
    - 相邻两镜严禁重复描写同一动作或台词：第 N 镜已做完的动作（如转身、推门、放下杯子、离场）绝不可在第 N+1 镜的 `actionBeat` 或 `visualPrompt` 中重演，每镜只推进新的动作与对白。
    - 载具/座位/道具物理逻辑全剧统一：若主角独自开车（无剧本指定司机），严禁上车镜开副驾驶门或车内凭空坐司机、下镜又变自驾或换车型；重要道具与座驾必须在 sceneLibrary[].keyProps 写死品牌/车型/颜色与内饰，跨镜跨集严格一致。
    """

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
        \(unidirectionalTimelineRule)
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

    // MARK: - Phase 2: Model-Ladder Duration Optimizer, Dialogue Split, Full-Pipeline Budget & QA

    /// Aligns shot durations strictly to a video model's supported billing ladder (`e.g. [5, 10]`)
    /// to eliminate paying for 10s when a shot only needs 6s, and flags over-budget dialogue lines for splitting.
    public static func optimizeShotDurationsForModelLadder(
        project: WuMindShortDramaProject,
        allowedDurations: [Int]
    ) -> WuMindDurationOptimizationPlan {
        let ladder = Array(Set(allowedDurations.filter { $0 > 0 })).sorted()
        let effectiveLadder = ladder.isEmpty ? [5, 10] : ladder
        let minStep = effectiveLadder.first ?? 5
        let maxStep = effectiveLadder.last ?? 10

        var originalBilled = 0
        var optimizedBilled = 0
        var adjusted: [UUID: Double] = [:]
        var splitSuggestions: [UUID: String] = [:]

        for shot in project.shots {
            let curBilled = recommendedGenerationDuration(
                for: shot,
                allowedDurations: effectiveLadder,
                autoExtendForDialogue: !shot.userDidCustomTrim
            )
            originalBilled += curBilled

            let cleanDialogue = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanDialogue.isEmpty {
                let target = min(max(shot.durationSeconds, Double(minStep)), Double(maxStep))
                let chosen = effectiveLadder.first(where: { Double($0) >= target - 0.1 }) ?? minStep
                optimizedBilled += chosen
                if abs(shot.durationSeconds - Double(chosen)) >= 0.5 && !shot.isLocked && !shot.isRendered {
                    adjusted[shot.id] = Double(chosen)
                }
                continue
            }

            let audit = dialogueSpeechAudit(dialogue: cleanDialogue, shotSeconds: shot.durationSeconds)
            let neededSeconds = max(Double(audit.recommendedMinShotSeconds), ceil(audit.estimatedSpeechSeconds + 0.8))
            if let exactFit = effectiveLadder.first(where: { Double($0) >= neededSeconds }) {
                optimizedBilled += exactFit
                if abs(shot.durationSeconds - Double(exactFit)) >= 0.5 && !shot.isLocked && !shot.isRendered {
                    adjusted[shot.id] = Double(exactFit)
                }
            } else {
                optimizedBilled += maxStep
                let formattedNeed = String(format: "%.1f", audit.estimatedSpeechSeconds)
                splitSuggestions[shot.id] = "台词预计需 \(formattedNeed)s，超过当前模型单镜上限 \(maxStep)s，建议拆分为两镜避免截断或赶词。"
                if abs(shot.durationSeconds - Double(maxStep)) >= 0.5 && !shot.isLocked && !shot.isRendered {
                    adjusted[shot.id] = Double(maxStep)
                }
            }
        }

        // Also detect coarse-ladder waste (e.g., 10x6s on [5,10] bills 100s instead of 60s when lines fit 5s or regroup into 5+10).
        let saved = max(0, originalBilled - optimizedBilled)
        let pct = originalBilled > 0 ? (Double(saved) / Double(originalBilled) * 100.0) : 0.0
        let summary: String
        if saved > 0 {
            summary = "按档位 \(effectiveLadder.map(String.init).joined(separator: "/"))s 对齐：预计计费 \(originalBilled)s -> \(optimizedBilled)s（省 \(saved)s / \(Int(pct.rounded()))%）"
        } else if !splitSuggestions.isEmpty {
            summary = "当前档位已最优，但有 \(splitSuggestions.count) 镜台词超时，建议拆镜防漏词。"
        } else {
            summary = "当前全部镜头时长已与模型档位 \(effectiveLadder.map(String.init).joined(separator: "/"))s 对齐。"
        }
        return WuMindDurationOptimizationPlan(
            originalBilledSeconds: originalBilled,
            optimizedBilledSeconds: optimizedBilled,
            savedSeconds: saved,
            savedPercent: (pct * 10).rounded() / 10,
            adjustedShotDurations: adjusted,
            splitSuggestions: splitSuggestions,
            summary: summary
        )
    }

    /// Applies a `WuMindDurationOptimizationPlan` to unlocked, unrendered shots only.
    public static func applyDurationOptimization(
        _ plan: WuMindDurationOptimizationPlan,
        to project: WuMindShortDramaProject
    ) -> WuMindShortDramaProject {
        var next = project
        for i in next.shots.indices {
            let shot = next.shots[i]
            guard !shot.isLocked, !shot.isRendered,
                  let newDur = plan.adjustedShotDurations[shot.id] else { continue }
            next.shots[i].durationSeconds = max(2.0, min(30.0, newDur))
            if !shot.userDidCustomTrim {
                next.shots[i].trimEndSeconds = next.shots[i].durationSeconds
            }
        }
        next.updatedAt = Date()
        return next
    }

    /// Splits a shot with over-budget dialogue near midpoint on Chinese punctuation into two coherent consecutive shots
    /// (`主镜` + `反应正反打`), preserving scene, cast, and tight billing-ladder durations.
    public static func splitOverBudgetDialogueShot(
        project: WuMindShortDramaProject,
        shotID: UUID,
        allowedDurations: [Int]
    ) -> WuMindShortDramaProject {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return project }
        let original = project.shots[idx]
        guard !original.isLocked else { return project }
        let text = original.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 10 else { return project }

        let chars = Array(text)
        let mid = chars.count / 2
        let splitChars = Set("。！？；，、,.!?;:")
        var splitIndex = mid
        for offset in 0..<(chars.count / 2) {
            let right = mid + offset
            let left = mid - offset
            if right < chars.count - 2, splitChars.contains(chars[right]) {
                splitIndex = right + 1
                break
            }
            if left > 2, splitChars.contains(chars[left]) {
                splitIndex = left + 1
                break
            }
        }
        let part1 = String(chars[0..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let part2 = String(chars[splitIndex..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !part1.isEmpty, !part2.isEmpty else { return project }

        let ladder = Array(Set(allowedDurations.filter { $0 > 0 })).sorted()
        let effectiveLadder = ladder.isEmpty ? [5, 10] : ladder
        let durFor: (String) -> Double = { line in
            let audit = dialogueSpeechAudit(dialogue: line, shotSeconds: 5.0)
            let need = max(Double(audit.recommendedMinShotSeconds), ceil(audit.estimatedSpeechSeconds + 0.8))
            return Double(effectiveLadder.first(where: { Double($0) >= need }) ?? effectiveLadder.last ?? 6)
        }

        let cleanTitle = strippedShotTitle(original.title)
        var first = original
        first.title = "\(cleanTitle.isEmpty ? "分镜" : cleanTitle)·前半"
        first.dialogue = part1
        first.subtitleText = part1
        let origActionClean = original.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
        first.actionBeat = origActionClean.isEmpty
            ? "人物保持当前站位自然说出前半句台词，暂不触发离场或收尾动作。"
            : "\(origActionClean)（本镜仅演绎前半段台词与动作，人物保持在场未离场，不要提前触发后半段收尾或离场动作）"
        first.visualPrompt = "\(original.visualPrompt)（前半镜：聚焦前半句对白与神态，保持当前站位未离场）"
        first.durationSeconds = durFor(part1)
        first.trimStartSeconds = 0
        first.trimEndSeconds = first.durationSeconds
        first.userDidCustomTrim = false
        first.transitionToNext = .hardCut
        first.takes = []
        first.activeTakeID = nil
        first.qaReport = nil

        let secondFraming: WuMindDramaCameraFraming = (original.cameraFraming == .closeUp) ? .medium : .closeUp
        let sceneLabel = normalizedSceneGroup(for: original)
        let settingText = original.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "延续同一光影与服化"
            : original.sceneSetting
        let second = WuMindDramaShot(
            title: "\(cleanTitle.isEmpty ? "分镜" : cleanTitle)·接镜",
            cameraFraming: secondFraming,
            cameraMovement: "微推聚焦神态",
            sceneSetting: original.sceneSetting,
            sceneGroup: original.sceneGroup,
            actionBeat: "紧接上一镜尾帧继续推进（严禁重复上一镜已做动作），神态微转自然说完后半句台词并完成收尾动作，唇部清晰。",
            emotionTone: original.emotionTone,
            sfxCue: original.sfxCue,
            storyBeatTag: original.storyBeatTag,
            visualPrompt: "紧接上一镜尾帧无缝切至\(secondFraming.label)（不重复上一镜动作）：同场次「\(sceneLabel)」，\(settingText)，聚焦人物说完后半句台词的微表情与收尾动作。",
            dialogue: part2,
            subtitleText: part2,
            characterID: original.characterID,
            appearingCharacterIDs: original.appearingCharacterIDs,
            cameraPreset: .slowPushIn,
            transitionToNext: original.transitionToNext,
            durationSeconds: durFor(part2),
            preferredEngine: original.preferredEngine,
            preferredManagedModelID: original.preferredManagedModelID,
            preferredResolution: original.preferredResolution,
            preferredAudioMode: original.preferredAudioMode,
            subtitleEnabled: original.subtitleEnabled,
            voiceoverEnabled: original.voiceoverEnabled,
            cameraBlockingNote: original.cameraBlockingNote
        )

        var next = project
        next.shots.remove(at: idx)
        next.shots.insert(contentsOf: [first, second], at: idx)
        next.updatedAt = Date()
        return next
    }

    /// Computes full-pipeline pre-flight episode budget (video + ungenerated images + TTS/QA + optional reshoot reserve),
    /// excluding locked or already-rendered shots and skipping image spend when the target model rejects reference images.
    public static func estimateEpisodeBudget(
        project: WuMindShortDramaProject,
        perSecondYuan: Double,
        perSecondUSD: Double,
        allowedDurations: [Int],
        modelSupportsReferenceImages: Bool,
        perImageYuan: Double = 0.25,
        perTTSShotYuan: Double = 0.08,
        includeReshootReserve: Bool = true
    ) -> WuMindEpisodeBudgetEstimate {
        let ladder = Array(Set(allowedDurations.filter { $0 > 0 })).sorted()
        let effectiveLadder = ladder.isEmpty ? [5, 10] : ladder
        let pending = project.shots.filter { !$0.isRendered && !$0.isLocked }
        let lockedOrRendered = project.shots.count - pending.count

        var timelineSeconds = 0
        var billedSeconds = 0
        var missingKeyframes = 0
        var ttsShots = 0
        var referencedCharIDs = Set<UUID>()

        for shot in pending {
            timelineSeconds += Int(shot.durationSeconds.rounded())
            billedSeconds += recommendedGenerationDuration(
                for: shot,
                allowedDurations: effectiveLadder,
                autoExtendForDialogue: !shot.userDidCustomTrim
            )
            if (shot.keyframeImageBase64 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                missingKeyframes += 1
            }
            if !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ttsShots += 1
            }
            for c in appearingCharacters(in: shot, project: project) {
                referencedCharIDs.insert(c.id)
            }
        }

        let missingPortraits = referencedCharIDs.filter { cid in
            let ref = project.characters.first(where: { $0.id == cid })?.referenceImageBase64 ?? ""
            return ref.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count

        let shouldChargeImages = modelSupportsReferenceImages && project.autoLockCharacterPortraits
        let imageCount = shouldChargeImages ? (missingPortraits + missingKeyframes) : 0
        let imageCostYuan = Double(imageCount) * max(0.0, perImageYuan)
        let videoCostYuan = Double(billedSeconds) * max(0.0, perSecondYuan)
        let videoCostUSD = Double(billedSeconds) * max(0.0, perSecondUSD)
        let ttsAndQACostYuan = Double(ttsShots) * max(0.0, perTTSShotYuan)
        let reshootReserveYuan = includeReshootReserve ? (videoCostYuan * 0.25) : 0.0
        let totalEstimatedYuan = videoCostYuan + imageCostYuan + ttsAndQACostYuan + reshootReserveYuan
        let wasted = max(0, billedSeconds - timelineSeconds)
        let exceedsCap: Bool = {
            guard let cap = project.budgetCapYuan, cap > 0 else { return false }
            return (project.actualSpentYuan + totalEstimatedYuan) > cap
        }()

        return WuMindEpisodeBudgetEstimate(
            pendingShotCount: pending.count,
            lockedOrRenderedCount: lockedOrRendered,
            timelineSeconds: timelineSeconds,
            billedVideoSeconds: billedSeconds,
            wastedSeconds: wasted,
            videoCostYuan: (videoCostYuan * 100).rounded() / 100,
            videoCostUSD: (videoCostUSD * 1000).rounded() / 1000,
            imageCostYuan: (imageCostYuan * 100).rounded() / 100,
            ttsAndQACostYuan: (ttsAndQACostYuan * 100).rounded() / 100,
            reshootReserveYuan: (reshootReserveYuan * 100).rounded() / 100,
            totalEstimatedYuan: (totalEstimatedYuan * 100).rounded() / 100,
            budgetCapYuan: project.budgetCapYuan,
            exceedsBudgetCap: exceedsCap
        )
    }

    /// Detailed order- and negation-aware transcript audit result for automated dialogue QA.
    public struct WuMindDialogueTranscriptAudit: Equatable, Sendable {
        public let similarity: Double
        public let orderPreservingScore: Double
        public let polarityReversed: Bool
        public let outOfOrderSpeakers: [String]
        public let missingClauseCount: Int
        public let issues: [String]

        public init(
            similarity: Double,
            orderPreservingScore: Double,
            polarityReversed: Bool,
            outOfOrderSpeakers: [String] = [],
            missingClauseCount: Int = 0,
            issues: [String] = []
        ) {
            self.similarity = max(0.0, min(1.0, similarity))
            self.orderPreservingScore = max(0.0, min(1.0, orderPreservingScore))
            self.polarityReversed = polarityReversed
            self.outOfOrderSpeakers = outOfOrderSpeakers
            self.missingClauseCount = missingClauseCount
            self.issues = issues
        }
    }

    private static let chineseNegationTokens: [String] = [
        "并非", "绝不", "不会", "不能", "不想", "不是", "没有",
        "不", "没", "别", "非", "未", "无", "莫"
    ]

    private static func stripDialogueNoise(_ input: String) -> [Character] {
        let lowered = input.lowercased()
        let drop = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        let filtered = lowered.unicodeScalars.filter { !drop.contains($0) }
        return Array(String(String.UnicodeScalarView(filtered)))
    }

    private static func splitDialogueClauses(_ input: String) -> [String] {
        let seps = CharacterSet(charactersIn: "，。！？；：、,.!?;:\n\r")
        return input
            .components(separatedBy: seps)
            .map { String(stripDialogueNoise($0)) }
            .filter { !$0.isEmpty }
    }

    private static func lcsLength(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = Array(repeating: 0, count: b.count + 1)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = 0
            for j in 1...b.count {
                if a[i - 1] == b[j - 1] {
                    curr[j] = prev[j - 1] + 1
                } else {
                    curr[j] = max(prev[j], curr[j - 1])
                }
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }

    private static func levenshteinDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }

    private static func extractNegationScopes(from chars: [Character]) -> [String] {
        var scopes: [String] = []
        var i = 0
        while i < chars.count {
            var matchedTokenLen = 0
            for tok in chineseNegationTokens {
                let tc = Array(tok)
                if i + tc.count <= chars.count && Array(chars[i..<(i + tc.count)]) == tc {
                    matchedTokenLen = tc.count
                    break
                }
            }
            if matchedTokenLen > 0 {
                let start = i + matchedTokenLen
                let end = min(chars.count, start + 3)
                let predicate = start < end ? String(chars[start..<end]) : ""
                scopes.append(predicate)
                i = start
            } else {
                i += 1
            }
        }
        return scopes
    }

    private static func clausePolarityMap(from rawText: String) -> [String: Bool] {
        var map: [String: Bool] = [:]
        for clause in splitDialogueClauses(rawText) {
            var negated = false
            var stripped = clause
            for tok in chineseNegationTokens {
                if let range = stripped.range(of: tok) {
                    negated = true
                    stripped.removeSubrange(range)
                    break
                }
            }
            if !stripped.isEmpty {
                map[stripped] = !negated
            }
        }
        return map
    }

    /// Evaluates spoken ASR transcript against scripted dialogue using order-preserving LCS,
    /// Levenshtein similarity, Chinese negation-scope polarity checking, and multi-speaker beat ordering.
    public static func evaluateDialogueTranscript(
        expected: String,
        actual: String,
        dialogueBeats: [WuMindDialogueBeat] = []
    ) -> WuMindDialogueTranscriptAudit {
        let a = stripDialogueNoise(expected)
        let b = stripDialogueNoise(actual)
        if a.isEmpty && b.isEmpty {
            return WuMindDialogueTranscriptAudit(similarity: 1.0, orderPreservingScore: 1.0, polarityReversed: false)
        }
        if a.isEmpty || b.isEmpty {
            return WuMindDialogueTranscriptAudit(
                similarity: 0.0,
                orderPreservingScore: 0.0,
                polarityReversed: false,
                missingClauseCount: splitDialogueClauses(expected).count,
                issues: [b.isEmpty ? "未识别到有效台词语音。" : "出现剧本外的多余台词。"]
            )
        }
        if a == b {
            return WuMindDialogueTranscriptAudit(similarity: 1.0, orderPreservingScore: 1.0, polarityReversed: false)
        }

        let lcs = lcsLength(a, b)
        let lcsRatio = Double(2 * lcs) / Double(a.count + b.count)
        let dist = levenshteinDistance(a, b)
        let editSim = 1.0 - (Double(dist) / Double(max(a.count, b.count)))
        var score = max(0.0, min(1.0, 0.5 * lcsRatio + 0.5 * editSim))
        var issues: [String] = []

        // 1. Negation-scope & clause polarity reversal guard
        let expScopes = extractNegationScopes(from: a)
        let actScopes = extractNegationScopes(from: b)
        var polarityReversed = false

        let expClauses = clausePolarityMap(from: expected)
        let actClauses = clausePolarityMap(from: actual)
        for (stem, expPositive) in expClauses {
            if let actPositive = actClauses[stem], actPositive != expPositive {
                polarityReversed = true
                break
            }
        }
        if !polarityReversed {
            if expScopes.count != actScopes.count {
                polarityReversed = true
            } else if !expScopes.isEmpty {
                let pairsMatch = zip(expScopes, actScopes).allSatisfy { e, ac in
                    if e == ac { return true }
                    // Allow minor trailing variation only when prefix of at least 2 chars aligns
                    let ep = e.prefix(2)
                    let ap = ac.prefix(2)
                    return !ep.isEmpty && ep == ap && (e.count >= 2 && ac.count >= 2 && e.prefix(3) == ac.prefix(3))
                }
                if !pairsMatch && Set(expScopes) != Set(actScopes) {
                    polarityReversed = true
                }
            }
        }
        if polarityReversed {
            score = min(score, 0.35)
            issues.append("检测到台词否定词/语义反转（原句与实说意思相反）。")
        }

        // 2. Clause completeness check
        let expClauseList = splitDialogueClauses(expected)
        let actNorm = String(b)
        var missingClauses = 0
        for cl in expClauseList where cl.count >= 2 {
            let clChars = Array(cl)
            if !actNorm.contains(cl) && lcsLength(clChars, b) < max(2, Int(ceil(Double(clChars.count) * 0.6))) {
                missingClauses += 1
            }
        }
        if missingClauses > 0 {
            issues.append("检测到 \(missingClauses) 句台词缺失或严重失真。")
        }

        // 3. Multi-speaker beat order check
        var outOfOrderSpeakers: [String] = []
        let activeBeats = dialogueBeats
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startSeconds < $1.startSeconds }
        if activeBeats.count >= 2 {
            var lastEndOffset = -1
            for beat in activeBeats {
                let bc = stripDialogueNoise(beat.text)
                guard !bc.isEmpty else { continue }
                let probe = String(bc.prefix(min(4, bc.count)))
                if let range = actNorm.range(of: probe) {
                    let offset = actNorm.distance(from: actNorm.startIndex, to: range.lowerBound)
                    if offset < lastEndOffset {
                        outOfOrderSpeakers.append(beat.speakerName.isEmpty ? "角色" : beat.speakerName)
                    } else {
                        lastEndOffset = offset
                    }
                } else {
                    outOfOrderSpeakers.append("\(beat.speakerName.isEmpty ? "角色" : beat.speakerName)(漏句)")
                }
            }
            if !outOfOrderSpeakers.isEmpty {
                score = min(score, 0.50)
                issues.append("多人对白语序错位或漏句：\(outOfOrderSpeakers.joined(separator: "、"))。")
            }
        }

        return WuMindDialogueTranscriptAudit(
            similarity: score,
            orderPreservingScore: lcsRatio,
            polarityReversed: polarityReversed,
            outOfOrderSpeakers: outOfOrderSpeakers,
            missingClauseCount: missingClauses,
            issues: issues
        )
    }

    /// Decides whether Stage 4 should replace or supply the clip's dialogue audio using exact Cloud Neural TTS.
    public static func shouldAutoDubNativeAudio(
        audioMode: WuMindDramaAudioMode,
        hasNativeAudio: Bool,
        hasExpectedDialogue: Bool,
        transcriptAudit: WuMindDialogueTranscriptAudit?
    ) -> Bool {
        switch audioMode {
        case .nativeOnly:
            return false
        case .unifiedNeuralDubbing:
            return hasExpectedDialogue
        case .smartAuto:
            guard hasExpectedDialogue else { return false }
            if !hasNativeAudio { return true }
            if let audit = transcriptAudit {
                return audit.polarityReversed || !audit.outOfOrderSpeakers.isEmpty || audit.similarity < 0.62
            }
            return false
        }
    }

    /// Computes order- and negation-aware transcript similarity (`0.0...1.0`) between scripted dialogue and ASR transcript.
    public static func dialogueTranscriptSimilarity(expected: String, actual: String) -> Double {
        evaluateDialogueTranscript(expected: expected, actual: actual).similarity
    }

    /// Strict two-sided master duration acceptance (`target ± 0.5s`, e.g. `59.5s...60.5s` for a 60s episode).
    public static func isStrictMasterDurationCompliant(actualSeconds: Double, targetSeconds: Int) -> Bool {
        guard targetSeconds > 0, actualSeconds.isFinite else { return false }
        return abs(actualSeconds - Double(targetSeconds)) <= 0.5
    }

    /// Hard pre-flight budget check accounting for ALREADY spent money + upcoming prep (portraits/keyframes) + upcoming video cost.
    public static func canAffordNextAction(
        actualSpentYuan: Double,
        prepCostYuan: Double,
        videoCostYuan: Double,
        budgetCapYuan: Double?
    ) -> Bool {
        guard let cap = budgetCapYuan, cap > 0 else { return true }
        let projected = actualSpentYuan + max(0.0, prepCostYuan) + max(0.0, videoCostYuan)
        return projected <= cap + 0.0001
    }

    /// Increments a character's portrait revision, clears stale side profile, clears keyframes on EVERY shot
    /// where this character appears (primary OR co-star, unless locked), and marks already-rendered shots for visual review.
    public static func invalidateAffectedShotsForCharacterPortraitChange(
        project: WuMindShortDramaProject,
        characterID: UUID
    ) -> (project: WuMindShortDramaProject, invalidatedKeyframeShotIDs: [UUID], reviewNeededShotIDs: [UUID]) {
        var next = project
        guard let cIdx = next.characters.firstIndex(where: { $0.id == characterID }) else {
            return (next, [], [])
        }
        next.characters[cIdx].portraitRevision += 1
        next.characters[cIdx].sideProfileImageBase64 = nil

        var invalidatedKF: [UUID] = []
        var reviewNeeded: [UUID] = []
        for sIdx in next.shots.indices {
            let shot = next.shots[sIdx]
            let isAffected = shot.characterID == characterID
                || shot.appearingCharacterIDs.contains(characterID)
                || appearingCharacters(in: shot, project: next).contains(where: { $0.id == characterID })
            guard isAffected else { continue }
            if !shot.isLocked {
                if shot.keyframeImageBase64 != nil || !shot.keyframePortraitRevisions.isEmpty {
                    next.shots[sIdx].keyframeImageBase64 = nil
                    next.shots[sIdx].keyframePortraitRevisions = [:]
                    invalidatedKF.append(shot.id)
                }
            }
            if shot.isRendered {
                next.shots[sIdx].needsVisualReview = true
                reviewNeeded.append(shot.id)
            }
        }
        next.updatedAt = Date()
        return (next, invalidatedKF, reviewNeeded)
    }

    /// Aggregates episode-level QA status, strict target ± 0.5s duration compliance, and over-budget dialogue diagnostics.
    public static func buildEpisodeQASummary(for project: WuMindShortDramaProject) -> WuMindEpisodeQASummary {
        let total = project.shots.count
        var rendered = 0
        var locked = 0
        var passed = 0
        var warning = 0
        var failed = 0
        var unchecked = 0
        var overBudgetIDs: [UUID] = []
        var issues: [String] = []

        for (idx, shot) in project.shots.enumerated() {
            if shot.isRendered { rendered += 1 }
            if shot.isLocked { locked += 1 }
            let effectiveQA = shot.activeTakeQAReport
            switch effectiveQA?.status ?? .unchecked {
            case .passed: passed += 1
            case .warning: warning += 1
            case .failed: failed += 1
            case .unchecked: unchecked += 1
            }
            if shot.needsVisualReview {
                issues.append("第 \(idx + 1) 镜「\(shot.title)」：关联角色定妆照已更新，需重新核对或重绘。")
            }
            let spokenText = shot.dialogueBeats.isEmpty
                ? shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                : shot.dialogueBeats.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !spokenText.isEmpty {
                let audit = dialogueSpeechAudit(dialogue: spokenText, shotSeconds: shot.durationSeconds)
                if audit.isOverBudget {
                    overBudgetIDs.append(shot.id)
                    issues.append("第 \(idx + 1) 镜「\(shot.title)」台词预计超预算（需约 \(String(format: "%.1f", audit.estimatedSpeechSeconds))s）")
                }
            }
            if let rep = effectiveQA, rep.status == .failed || rep.status == .warning {
                for issue in rep.issues.prefix(2) {
                    issues.append("第 \(idx + 1) 镜：\(issue)")
                }
            }
        }

        let continuityIssues = auditStoryboardContinuityAndOverlap(for: project)
        for ci in continuityIssues {
            issues.append(ci.summary)
        }

        let actualDur = totalExportDuration(for: project, renderedOnly: rendered > 0)
        let targetSec = Double(project.targetDurationSeconds)
        let meetsTarget = isStrictMasterDurationCompliant(actualSeconds: actualDur, targetSeconds: project.targetDurationSeconds)
        if !meetsTarget {
            let lowStr = String(format: "%.1f", max(0.0, targetSec - 0.5))
            let highStr = String(format: "%.1f", targetSec + 0.5)
            if actualDur < targetSec - 0.5 {
                issues.append("当前成片/工程总时长 \(String(format: "%.1f", actualDur))s，短于严格目标区间 \(lowStr)–\(highStr)s。")
            } else {
                issues.append("当前成片/工程总时长 \(String(format: "%.1f", actualDur))s，超出严格目标区间 \(lowStr)–\(highStr)s。")
            }
        }
        return WuMindEpisodeQASummary(
            totalShots: total,
            renderedShots: rendered,
            lockedShots: locked,
            passedShots: passed,
            warningShots: warning,
            failedShots: failed,
            uncheckedShots: unchecked,
            actualDurationSeconds: actualDur,
            targetDurationSeconds: project.targetDurationSeconds,
            durationMeetsTarget: meetsTarget,
            overBudgetDialogueShotIDs: overBudgetIDs,
            issues: issues
        )
    }

    public static func storyboardSystemPrompt(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16,
        allowedVideoDurations: [Int] = [5, 6, 8, 10]
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        let cleanLadder = Array(Set(allowedVideoDurations.filter { $0 > 0 })).sorted()
        let ladderText = (cleanLadder.isEmpty ? [5, 6, 8, 10] : cleanLadder).map(String.init).joined(separator: "、")
        return """
        你是国内头部爆款微短剧（红果 / 抖音 / 可灵 / 即梦标准）6 角色智能导演室（统一输出一份单一事实来源 JSON）：
        - 【总导演】：把控主题、钩子、节奏密度、反转与卡点；
        - 【编剧】：保持人物性格、动机与剧情逻辑严谨；
        - 【分镜导演】：编排远/全/中/近/特景别、正反打、反应镜头、道具特写、人物站位与视线方向（`cameraBlockingNote`）；
        - 【连戏监督】：建立固定 `sceneLibrary`（空间布局/光源色温/关键道具/人物固定站位图）与角色 `wardrobeTag`，切特写再回全景时严禁站位与服化错乱；
        - 【剪辑师】：严格按视频模型计费档位 **[\(ladderText)] 秒** 分配每镜 `durationSeconds`（杜绝 6 秒需求被迫买 10 秒浪费），并控制台词与反应时间；
        - 【质检员】：校验总时长必须达标、台词绝不超时、同框非说话人标注闭口倾听。
        请将用户创意撰写成一部剧情完整、冲突密集、人物立得住、台词精准贴合时长、且空间场景严格连贯适合手机端沉浸观看的 \(aspectRatio.label) 分集短剧脚本。
        核心硬性要求：
        1. 【时长与镜数硬性指标（绝对不可偷工减料）】：目标总时长 **\(clampedDuration) 秒**，共 **\(budget.targetShots) 个分镜**（不少于 \(budget.minShots) 个，不超过 \(budget.maxShots) 个）；每镜 `durationSeconds` **仅允许取 \(ladderText) 秒**（数字）；**所有分镜 `durationSeconds` 累加总时长必须达到 \(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**！严禁只输出 8 个镜头应付 \(clampedDuration) 秒需求！
        2. 严格按四幕爆款结构编排（必须在 storyBeatTag 标明）：黄金钩子(开场3秒炸裂) → 悬念推进 → 冲突升级 → 高潮反转 → 卡点尾钩。
        3. 【空间忠实与场次连续铁律（最高优先级）】：
           - 若用户创意指定了单一地点（如“都在咖啡馆内”“就在办公室”），100% 的镜头必须留在同一室内空间，通过全景/中景/近景/过肩/道具特写切换制造电影节奏，绝对禁止擅自编造街头、校园、回忆闪回等额外场景！
           - 若剧情确实需要换场，整集最多不超过 2 个场次；同一地点所有镜头的 `sceneGroup` 字段必须写完全一致的短标签（如 `"太和金殿"` / `"咖啡馆"`）；跨场或回忆切换必须在上一镜 `transitionToNext` 标明（同场写 `hardCut`，跨场写 `crossDissolve`，回忆闪回写 `flashWhite`）。
        \(unidirectionalTimelineRule)
        4. 给出 `episodeSynopsis`（60~100字分集故事大纲）、全片统一的 `visualStyleAnchor`、以及 `sceneLibrary` 场景库数组（每个场景包含 `name`/`layoutDescription`/`lightingAndPalette`/`keyProps`/`stagingMap`）。
        5. 设定核心角色（按剧情需要 2~5 人），严禁使用“主角A/对手B/路人甲”等占位名！每位角色包含 `appearanceTag`（年龄/脸型五官/发型）、`wardrobeTag`（固定服装材质颜色配饰）、`expressionNotes`（气质神态）。
        6. 严禁照搬示例剧情！每个镜头必须包含以下全部字段：
           - `title`：简洁镜头名（不要带“第N镜·”前缀）
           - `storyBeatTag`：黄金钩子 / 悬念推进 / 冲突升级 / 高潮反转 / 卡点尾钩
           - `sceneGroup`：短场次标签（必须与 `sceneLibrary[].name` 完全一致）
           - `sceneSetting`：具体地点、时间天气、主辅光源与色温氛围（20~40字，同场保持光影一致）
           - `framing`：远景 / 全景 / 中景 / 近景 / 特写
           - `cameraMovement`：具体运镜方式描述
           - `cameraPreset`：仅可取 staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom
           - `cameraBlockingNote`：机位角度、人物左右站位与视线方向（如"皇帝居中坐龙椅俯视，太子立左前方，视线指向右侧丞相"）
           - `transitionToNext`：衔接下一镜的转场，仅取 `hardCut` / `crossDissolve` / `dipToBlack` / `flashWhite`
           - `actionBeat`：起→承→转肢体动作、眼神与微表情节拍，确保说话镜唇部清晰，同框倾听者闭口反应（30~60字）
           - `visualPrompt`：60~120字可直接投喂可灵/即梦/Wan/Sora 的电影级中文画面描述
           - `characterName`：出镜说话角色名
           - `appearingCharacters`：本镜画面内可见的全部角色姓名数组（单人镜写1人，最多3人）
           - `dialogue`：极具冲突感与潜台词的口语化中文台词，【严格控字数防漏词与拖慢】：5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字
           - `dialogueBeats`（可选）：多人接话时按时间切分 `[{ "speakerName": "...", "text": "...", "emotionTone": "...", "startSeconds": 0, "endSeconds": 3.0, "isVoiceOver": false, "listenerNames": ["..."] }]`
           - `emotionTone`：说话情绪与语气指导
           - `sfxCue`：环境声与动作音效设计
           - `durationSeconds`：仅取 \(ladderText)（数字类型）
        7. 只输出严格合法的 JSON，不要任何解释文字、思考过程或多余说明。JSON 示例：
        {
          "title": "深夜值班室",
          "episodeSynopsis": "暴雨夜主控长发现异常断联日志的工号竟是巡检员，对峙中揭开循环真相。",
          "visualStyleAnchor": "电影级写实摄影，冷蓝与暖琥珀高对比光影，35mm 镜头质感，肤色自然真实，全片色调与服化道严格统一",
          "sceneLibrary": [
            {
              "name": "总控室",
              "layoutDescription": "环形控制台正对落地玻璃幕墙，右侧为玻璃入口门",
              "lightingAndPalette": "冷蓝主屏光配红色告警频闪，窗外暴雨暗灰",
              "keyProps": "主控操作台、告警按键、值班日志平板",
              "stagingMap": "林岚固定坐控制台中央偏左，陈默站在右侧入口门框前"
            }
          ],
          "characters": [
            { "name": "林岚", "roleSummary": "主控值班长", "appearanceTag": "28岁中国女性，鹅蛋脸丹凤眼，乌黑高马尾，左耳小银钉", "wardrobeTag": "深蓝防雨战术夹克内搭炭灰高领针织衫", "expressionNotes": "冷峻克制、震惊时瞳孔微缩", "voice": "brightFemale" }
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
              "cameraBlockingNote": "林岚居画面中央微朝右看门方向，控制台位于前景下方",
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
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16,
        allowedVideoDurations: [Int] = [5, 6, 8, 10],
        mode: WuMindScriptImportMode = .strictOriginal
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        let cleanLadder = Array(Set(allowedVideoDurations.filter { $0 > 0 })).sorted()
        let ladderText = (cleanLadder.isEmpty ? [5, 6, 8, 10] : cleanLadder).map(String.init).joined(separator: "、")
        let trimmed = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cappedScript = trimmed.count > 10_000 ? String(trimmed.prefix(10_000)) : trimmed
        let durationRule: String = {
            switch mode {
            case .strictOriginal:
                return "4. 【严格按原脚本自然拆镜（严禁凑时长加戏）】：完全以用户原文的实际段落、分镜编号与对白顺序为准，原文有几镜/几轮对话就按原顺序精准拆成对应数量的镜头，严禁为了凑 60 秒或固定镜数而凭空加戏、拉长动作或把同一动作拆成重叠两镜！每镜 `durationSeconds` 按该镜台词自然语速取 **\(ladderText)** 中最贴合的一档。"
            case .expandToDuration:
                return "4. 【时长与镜数要求】：拆解目标总时长 **\(clampedDuration) 秒**（建议共 **\(budget.targetShots) 个分镜**，不少于 \(budget.minShots) 个，所有分镜 `durationSeconds` 累加总时长达到 **\(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**；若原文较短，可在不篡改台词和地点的前提下适当拆分动作/反应/空镜特写，严禁偷工减料只输出 8 镜）。"
            }
        }()
        return """
        你是专业影视分镜统筹与 6 角色执行导演室。用户提供了一份【现有剧本 / 小说节选 / 对白稿】，请将其忠实拆解为可直接拍摄的 \(aspectRatio.label) 结构化分镜脚本 JSON。
        绝对忠实原则（最高优先级）：
        1. 严禁篡改原故事走向、严禁删减或调换动作与对白的先后顺序、严禁替换或捏造人物姓名（严格保留原文中的角色名称，严禁改成“主角A/对手B”）。
        2. 每一句原文台词必须一字不差按原时间顺序出现在对应镜头中！先说话再离开就绝不能写成先离开再说话；若单句台词过长超过单镜自然语速，只允许拆分为相邻两镜衔接，不要重写台词含义。
        3. 【空间忠实原则】：严格忠实于原文发生地点！建立固定 `sceneLibrary`（空间布局/光影色温/关键道具/人物固定站位图），若原文发生在单一场景（如太和金殿/咖啡馆），全部镜头必须保持相同的 `sceneGroup`，禁止擅自增加原文没有的外景。
        \(durationRule)
        \(unidirectionalTimelineRule)
        5. 请以专业导演标准补齐全部拍摄细节字段：
           - `storyBeatTag`：黄金钩子 / 悬念推进 / 冲突升级 / 高潮反转 / 卡点尾钩
           - `sceneGroup`：短场次标签（与 `sceneLibrary[].name` 完全一致）
           - `sceneSetting`：具体地点、时间天气、主辅光源与色温氛围（20~40字）
           - `framing`：远景 / 全景 / 中景 / 近景 / 特写
           - `cameraMovement`：具体运镜方式描述
           - `cameraPreset`：仅可取 staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom
           - `cameraBlockingNote`：人物左右站位与视线方向
           - `transitionToNext`：仅可取 `hardCut` / `crossDissolve` / `dipToBlack` / `flashWhite`
           - `actionBeat`：起→承→转肢体动作、眼神与微表情节拍，说话镜确保嘴唇清晰，倾听者闭口反应（30~60字）
           - `visualPrompt`：60~120字电影级中文画面描述
           - `appearingCharacters`：本镜画面内可见的全部角色姓名数组（最多3人）
           - `emotionTone`：说话情绪与语气指导
           - `sfxCue`：环境声与动作音效设计
           - `durationSeconds`：仅取 **\(ladderText)**（数字类型），匹配当前视频模型计费档位减少浪费。
        6. 为每位出场角色生成严谨的 `appearanceTag`、`wardrobeTag`、`expressionNotes` 与合适的 `voice`（warmFemale / brightFemale / steadyMale / deepMale / narrator）。
        7. 字符串内部引用请用「」或“”，禁止未转义英文双引号 `"`，只输出严格合法的 JSON，不要任何解释文字。
        {
          "title": "从剧本提取的剧名",
          "episodeSynopsis": "60~100字忠实概括原文情节",
          "visualStyleAnchor": "统一摄影风格、镜头质感与光影色温",
          "sceneLibrary": [
            { "name": "主场景", "layoutDescription": "空间布局", "lightingAndPalette": "光源与色温", "keyProps": "核心道具", "stagingMap": "人物固定站位" }
          ],
          "characters": [
            { "name": "原角色名", "roleSummary": "角色定位", "appearanceTag": "固定外形", "wardrobeTag": "固定服装", "expressionNotes": "气质神态", "voice": "brightFemale" }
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
              "cameraBlockingNote": "人物站位与视线",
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

    public static func isGenericPlaceholderCharacterName(_ name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return true }
        let exactPlaceholders: Set<String> = [
            "主角", "主角A", "主角B", "主角C", "女主", "男主", "反派",
            "对手", "对手A", "对手B", "配角", "配角A", "配角B",
            "路人", "路人甲", "路人乙", "群众", "甲", "乙", "丙", "未命名角色"
        ]
        if exactPlaceholders.contains(clean) { return true }
        let pattern = #"^(?:主角|对手|角色|人物|配角|路人)[A-Za-z0-9一二三四五六甲乙丙丁]*$"#
        return clean.range(of: pattern, options: .regularExpression) != nil
    }

    public static func textBigramOverlap(_ a: String, _ b: String) -> Double {
        let strip: (String) -> [Character] = { raw in
            Array(raw.lowercased().filter { !$0.isWhitespace && !"，。！？；：、,.!?;:「」“”\"'()（）·—-~…".contains($0) })
        }
        let ca = strip(a)
        let cb = strip(b)
        guard !ca.isEmpty, !cb.isEmpty else { return 0.0 }
        if ca == cb { return 1.0 }
        if ca.count <= 2 || cb.count <= 2 {
            let sa = Set(ca)
            let sb = Set(cb)
            return Double(sa.intersection(sb).count) / Double(max(1, min(sa.count, sb.count)))
        }
        let toBigrams: ([Character]) -> Set<String> = { chars in
            var set = Set<String>()
            for i in 0..<(chars.count - 1) {
                set.insert(String([chars[i], chars[i + 1]]))
            }
            return set
        }
        let ba = toBigrams(ca)
        let bb = toBigrams(cb)
        guard !ba.isEmpty, !bb.isEmpty else { return 0.0 }
        return Double(ba.intersection(bb).count) / Double(min(ba.count, bb.count))
    }

    public static func scriptPolishSystemPrompt(
        for project: WuMindShortDramaProject,
        targetDurationOverride: Int? = nil,
        allowedVideoDurations: [Int] = [5, 6, 8, 10],
        mode: WuMindScriptPolishMode = .faithfulDetail
    ) -> String {
        let draft = exportScriptMarkdown(for: project)
        let targetSec = max(30, min(180, targetDurationOverride ?? project.targetDurationSeconds))
        let budget = recommendedShotCountRange(for: targetSec)
        let targetShots = max(project.shots.count, budget.targetShots)
        let cleanLadder = Array(Set(allowedVideoDurations.filter { $0 > 0 })).sorted()
        let ladderText = (cleanLadder.isEmpty ? [5, 6, 8, 10] : cleanLadder).map(String.init).joined(separator: "、")
        let existingGroups = Array(Set(project.shots.map { normalizedSceneGroup(for: $0) })).sorted()
        let cleanTitle = sanitizedProjectTitle(project.title)
        let lockedTitleRule = (!cleanTitle.isEmpty && cleanTitle != "未命名短剧" && cleanTitle != "未命名新剧")
            ? "固定剧名必须保留为「\(cleanTitle)」，禁止改名。"
            : "若原剧名为空可拟定贴合原内容的简洁剧名。"

        let realCast = project.characters.filter { !isGenericPlaceholderCharacterName($0.name) }
        let placeholderCast = project.characters.filter { isGenericPlaceholderCharacterName($0.name) }
        let castLockLine: String = {
            if !realCast.isEmpty && placeholderCast.isEmpty {
                return "锁定原角色名单【\(realCast.map(\.name).joined(separator: "、"))】，严禁改名、删减、替换关系或凭空新增主角！"
            } else if !realCast.isEmpty {
                return "锁定已有真实角色【\(realCast.map(\.name).joined(separator: "、"))】一字不改；仅可为占位名【\(placeholderCast.map(\.name).joined(separator: "、"))】起贴合题材的中文姓名并同步更新各镜引用。"
            }
            return "若草稿中仅存在“主角A/对手B”等通用占位名，可改为贴合题材的中文姓名，并同步更新每一镜的 `characterName`、`appearingCharacters` 与 `visualPrompt`。"
        }()

        let lockedSceneRule = existingGroups.count <= 2
            ? "现有草稿主要位于【\(existingGroups.joined(separator: " / "))】，必须严格留在该空间内，严禁擅自编造街头、校园、回忆闪回等原草稿没有的新地点！"
            : "必须忠实沿用原草稿的场次地点（\(existingGroups.joined(separator: " / "))），同一地点 `sceneGroup` 必须完全一致，严禁无故跳场。"

        let canonShotLines = project.shots.enumerated().map { idx, shot in
            let speaker = project.character(for: shot)?.name ?? "旁白"
            let group = normalizedSceneGroup(for: shot)
            let lockFlag = shot.isLocked ? "｜[已锁定原镜，必须原样保留]" : ""
            let lineText = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let dialPart = lineText.isEmpty ? "（无台词）" : "“\(lineText)”"
            return "第\(idx + 1)镜｜场次：\(group)｜说话人：\(speaker)｜原台词：\(dialPart)｜时长：\(Int(shot.durationSeconds))s\(lockFlag)"
        }.joined(separator: "\n")

        let headerAndRules: String
        switch mode {
        case .faithfulDetail:
            headerAndRules = """
            你是影视级短剧摄影指导与分镜精修师（**保真精修模式**）。你的唯一任务是在**绝对不改动原剧本剧情、角色、场次、镜数与台词**的前提下，补强画面电影感、运镜调度、动作微表情与音效：
            1. 【原剧本绝对保真铁律】：严禁改写故事剧情、冲突、反转或结局！严禁更换人物姓名/关系/性格！\(lockedTitleRule)\(castLockLine)
            2. 【严格 1:1 镜数与原台词锁定】：必须严格按原草稿顺序输出 **恰好 \(project.shots.count) 个分镜**（严禁增删镜数或打乱顺序）；每一镜的 `characterName`、`sceneGroup` 与 `durationSeconds` 保持原镜设定；**已有台词必须忠实保留原话与原意（严禁重写成别的台词）**，仅当原台词为空且画面需要时才可补一句极简呼吸/旁白。
            3. 【空间忠实铁律】：\(lockedSceneRule) 请同时补全 `sceneLibrary` 固定场景布局、光源色温、关键道具与站位图。
            4. 【精修维度（只做加法不做篡改）】：仅丰富每镜的 `sceneSetting`（光影/色温/景深）、`actionBeat`（30~60字微表情与肢体细节）、`visualPrompt`（60~120字电影级构图提示词）、`cameraMovement`/`cameraPreset`/`cameraBlockingNote`、`emotionTone`、`sfxCue`、`transitionToNext`，以及角色空白的 `appearanceTag`、`wardrobeTag`、`expressionNotes`。
            """
        case .expandDurationSameScene:
            headerAndRules = """
            你是爆款微短剧剧本精修 6 角色导演室（**同场扩时长模式**）。请在不篡改原故事主线与原台词的前提下，仅通过同场反应镜/细节镜/过渡镜将草稿扩充至目标时长：
            1. 【原剧情与原台词绝对保真】：完整保留原草稿全部 **\(project.shots.count) 个原有情节点与全部原台词**（按原顺序出现，严禁改写核心台词、人物关系、冲突与结局）。\(lockedTitleRule)\(castLockLine)
            2. 【空间忠实铁律】：\(lockedSceneRule) 请同时补全 `sceneLibrary` 固定场景布局、光源色温、关键道具与站位图。
            3. 【同场穿插扩时长】：目标总时长 **\(targetSec) 秒**，输出 **\(targetShots) 个分镜**（不少于 \(max(project.shots.count, budget.minShots)) 个，每镜 `durationSeconds` 仅取 **\(ladderText)**）；**所有分镜 `durationSeconds` 累加总时长达到 \(budget.minTotalSeconds)~\(targetSec + 12) 秒**。新增镜头只能是同一 `sceneGroup` 内的环境空镜、道具特写、对手眼神/反应镜头或自然衔接动作，禁止编造与原剧本无关的新支线或新地点。
            4. 每一镜补足 `storyBeatTag` / `sceneGroup` / `sceneSetting` / `transitionToNext` / `cameraBlockingNote`、`appearingCharacters`（最多3人，多人镜标注非说话人闭口倾听）、`actionBeat`（30~60字）、`visualPrompt`（60~120字）、`emotionTone`、`sfxCue`；新增镜台词克制（5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字）。
            """
        }

        return """
        \(headerAndRules)
        - 画幅：\(project.aspectRatio.label)。
        - 字符串内部引用请用「」或“”，禁止出现未转义英文双引号 `"`，不要任何解释文字。严格按以下 JSON 字段输出：
        {
          "title": "\(cleanTitle)",
          "episodeSynopsis": "忠实概括本集原剧情（不新增未出现的情节）",
          "visualStyleAnchor": "统一画风锚点",
          "sceneLibrary": [
            { "name": "原场景名", "layoutDescription": "空间布局", "lightingAndPalette": "光源与色温", "keyProps": "核心道具", "stagingMap": "人物固定站位" }
          ],
          "characters": [
            { "name": "原角色姓名", "roleSummary": "定位", "appearanceTag": "固定外形", "wardrobeTag": "固定服装", "expressionNotes": "气质神态", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "镜头短标题",
              "storyBeatTag": "黄金钩子",
              "sceneGroup": "原场景名",
              "sceneSetting": "地点时间光影",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "cameraBlockingNote": "人物站位与视线",
              "transitionToNext": "hardCut",
              "actionBeat": "动作与微表情节拍",
              "visualPrompt": "60~120字电影级画面描述",
              "characterName": "原角色姓名",
              "appearingCharacters": ["原角色姓名"],
              "dialogue": "保留原剧本台词",
              "emotionTone": "情绪与语气",
              "sfxCue": "环境音与音效",
              "durationSeconds": 6
            }
          ]
        }
        voice 仅可取：warmFemale / brightFemale / steadyMale / deepMale / narrator；cameraPreset 仅可取：staticLock / slowPushIn / slowPullOut / panLeft / panRight / orbit / lowAngle / handheld / dollyZoom。

        \(unidirectionalTimelineRule)
        【必须锁定的原剧本清单（不可篡改）】：
        \(canonShotLines)
        \((project.sourceScriptText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? "\n【用户原始导入剧本（绝对基准，严禁违背）】：\n\(String(project.sourceScriptText!.prefix(4_000)))\n" : "")
        原始创意：\(project.premise)
        \(WuMindProductionIntelligence.storyBiblePromptContext(for: project))
        现有草稿：
        \(draft)
        """
    }

    /// Deterministically detects adjacent-shot causal rewinds (exit before speaking),
    /// duplicate dialogue lines, and high visual/action overlap.
    public static func auditStoryboardContinuityAndOverlap(
        for project: WuMindShortDramaProject
    ) -> [WuMindContinuityIssue] {
        guard project.shots.count >= 2 else { return [] }
        let departureKeywords = [
            "转身离开", "转身就走", "转身离去", "推门走出", "走出门", "走出房间",
            "走出咖啡馆", "走出大厅", "径直离开", "拂袖而去", "头也不回",
            "走了出去", "关门离开", "摔门而出", "迈步离开", "大步离去",
            "离开了现场", "转身走了"
        ]
        let returnKeywords = [
            "折返", "回头停住", "停住脚步", "停下脚步", "又推门", "重新走进",
            "拦住", "拉住", "叫住", "追出去", "追上", "回忆", "闪回"
        ]
        let rewindKeywords = ["走之前", "离开前", "临走前", "临走时", "出门前", "还没走"]

        var results: [WuMindContinuityIssue] = []
        for idx in 0..<(project.shots.count - 1) {
            let a = project.shots[idx]
            let b = project.shots[idx + 1]

            // 1. Causal rewind (departure in shot N followed by speech/rewind in shot N+1 in the same scene)
            let aText = "\(a.title) \(a.actionBeat) \(a.visualPrompt)"
            let bText = "\(b.title) \(b.actionBeat) \(b.visualPrompt) \(b.dialogue)"
            let aExits = departureKeywords.contains(where: { aText.contains($0) })
            let bReturns = returnKeywords.contains(where: { bText.contains($0) }) || isFlashbackShot(b)
            let bRewinds = rewindKeywords.contains(where: { bText.contains($0) })
            let bDialogueClean = b.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let sameSpeaker = (a.characterID != nil && a.characterID == b.characterID)
                || (!bDialogueClean.isEmpty && a.characterID != nil && b.appearingCharacterIDs.contains(a.characterID!))
            if aExits && !bReturns && isSameScene(a, b) && (bRewinds || (sameSpeaker && !bDialogueClean.isEmpty)) {
                results.append(WuMindContinuityIssue(
                    kind: .causalRewind,
                    firstShotIndex: idx,
                    secondShotIndex: idx + 1,
                    firstShotID: a.id,
                    secondShotID: b.id,
                    summary: "第 \(idx + 1) 镜人物已出现离场动作，第 \(idx + 2) 镜却在同场景继续说话/倒带，请调整为先说完话再离场。"
                ))
            }

            // 2. Duplicate dialogue across adjacent shots
            let aDialogueClean = a.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            if aDialogueClean.count >= 4 && bDialogueClean.count >= 4
                && textBigramOverlap(aDialogueClean, bDialogueClean) >= 0.72 {
                results.append(WuMindContinuityIssue(
                    kind: .duplicateDialogue,
                    firstShotIndex: idx,
                    secondShotIndex: idx + 1,
                    firstShotID: a.id,
                    secondShotID: b.id,
                    summary: "第 \(idx + 1) 镜与第 \(idx + 2) 镜台词高度重复，建议去重以免两镜说出相同内容。"
                ))
            }

            // 3. High visual/action overlap across adjacent shots
            let aAction = a.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
            let bAction = b.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
            let aVisual = "\(aAction) \(a.visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines))"
            let bVisual = "\(bAction) \(b.visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines))"
            let actionScore = (aAction.count >= 8 && bAction.count >= 8) ? textBigramOverlap(aAction, bAction) : 0.0
            let visualScore = (aVisual.count >= 16 && bVisual.count >= 16) ? textBigramOverlap(aVisual, bVisual) : 0.0
            if actionScore >= 0.65 || visualScore >= 0.62 {
                let pct = Int((max(actionScore, visualScore) * 100).rounded())
                results.append(WuMindContinuityIssue(
                    kind: .highOverlap,
                    firstShotIndex: idx,
                    secondShotIndex: idx + 1,
                    firstShotID: a.id,
                    secondShotID: b.id,
                    summary: "第 \(idx + 1) 镜与第 \(idx + 2) 镜画面/动作重叠度达 \(pct)%，容易拍出两段重复画面。"
                ))
            }

            // 4. Vehicle/seat/driver logic mismatch across consecutive vehicle shots
            if shotInvolvesVehicle(a) && shotInvolvesVehicle(b) {
                let passengerOrDriverCues = ["副驾驶", "司机", "后排", "专车"]
                let selfDriveCues = ["自己开车", "主驾驶", "握方向盘", "亲自驾驶", "独自开车"]
                let aFull = "\(a.title) \(a.actionBeat) \(a.visualPrompt) \(a.dialogue)"
                let bFull = "\(b.title) \(b.actionBeat) \(b.visualPrompt) \(b.dialogue)"
                let aPassenger = passengerOrDriverCues.contains(where: { aFull.contains($0) })
                let bPassenger = passengerOrDriverCues.contains(where: { bFull.contains($0) })
                let aSelfDrive = selfDriveCues.contains(where: { aFull.contains($0) })
                let bSelfDrive = selfDriveCues.contains(where: { bFull.contains($0) })
                let hasDriverCast = projectHasDedicatedDriver(project)
                if !hasDriverCast && ((aPassenger && bSelfDrive) || (aSelfDrive && bPassenger)) {
                    results.append(WuMindContinuityIssue(
                        kind: .propOrLogicMismatch,
                        firstShotIndex: idx,
                        secondShotIndex: idx + 1,
                        firstShotID: a.id,
                        secondShotID: b.id,
                        summary: "第 \(idx + 1) 镜与第 \(idx + 2) 镜存在自驾/副驾司机逻辑冲突（本剧未设定专职司机），建议统一为左侧主驾驶位自驾。"
                    ))
                }
                if let colorA = extractedVehicleColor(in: aFull),
                   let colorB = extractedVehicleColor(in: bFull),
                   colorA != colorB {
                    results.append(WuMindContinuityIssue(
                        kind: .propOrLogicMismatch,
                        firstShotIndex: idx,
                        secondShotIndex: idx + 1,
                        firstShotID: a.id,
                        secondShotID: b.id,
                        summary: "第 \(idx + 1) 镜（\(colorA)车）与第 \(idx + 2) 镜（\(colorB)车）座驾颜色前后不一致，建议统一车型与配色。"
                    ))
                }
            }
        }
        return results
    }

    public static func continuityOverlapRepairPrompt(
        for project: WuMindShortDramaProject,
        issues: [WuMindContinuityIssue]
    ) -> String {
        var affectedIndices = Set<Int>()
        for issue in issues {
            affectedIndices.insert(issue.firstShotIndex)
            affectedIndices.insert(issue.secondShotIndex)
        }
        let sortedIndices = affectedIndices.sorted().filter { $0 >= 0 && $0 < project.shots.count }
        let issueLines = issues.map { "- \($0.summary)" }.joined(separator: "\n")
        let shotLines = sortedIndices.map { idx in
            let s = project.shots[idx]
            let speaker = project.character(for: s)?.name ?? "旁白"
            return """
            {
              "id": "\(s.id.uuidString)",
              "index": \(idx + 1),
              "speaker": "\(speaker)",
              "sceneGroup": "\(normalizedSceneGroup(for: s))",
              "actionBeat": "\(s.actionBeat.replacingOccurrences(of: "\"", with: "”"))",
              "visualPrompt": "\(s.visualPrompt.replacingOccurrences(of: "\"", with: "”"))",
              "dialogue": "\(s.dialogue.replacingOccurrences(of: "\"", with: "”"))"
            }
            """
        }.joined(separator: ",\n")
        let sourceBlock = (project.sourceScriptText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? "\n【用户原始剧本（绝对事实基准）】：\n\(String(project.sourceScriptText!.prefix(4_000)))\n"
            : ""

        return """
        你是专业影视连戏监督。系统检测到当前短剧存在以下相邻分镜的【重叠或时序因果倒置】问题：
        \(issueLines)

        \(unidirectionalTimelineRule)
        \(sourceBlock)
        请**仅修复**下面列出的问题分镜，做到：
        1. 若出现“先离场再说话/走之前说话”倒置，务必改为：前一镜人物仍在场把话说完（移除提前离场动作），后一镜承接上一镜尾帧再做转身/离开或听者反应（绝不删掉原台词！）。
        2. 若相邻两镜画面/动作或台词高度重复，保留各自唯一职责，删去后镜对前镜已完成动作/台词的重复描写。
        3. 严禁编造新剧情、严禁更换人物姓名与地点、严禁改动未列出的其他镜头。
        4. 只输出严格合法 JSON，不要 markdown 解释文字：
        {"repairs":[{"id":"<镜头UUID>","actionBeat":"修复后的动作节拍","visualPrompt":"修复后的电影级画面描述","dialogue":"保留原意/原台词，仅在重复或位置错乱时微调"}]}

        待修复分镜：
        [\(shotLines)]
        """
    }

    public static func parseContinuityRepairList(
        from raw: String
    ) -> [(id: UUID, actionBeat: String?, visualPrompt: String?, dialogue: String?)] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let jsonCandidate: String = {
            if let fenceStart = trimmed.range(of: "```"),
               let bodyStart = trimmed.range(of: "\n", range: fenceStart.upperBound..<trimmed.endIndex),
               let fenceEnd = trimmed.range(of: "```", range: bodyStart.upperBound..<trimmed.endIndex) {
                return String(trimmed[bodyStart.upperBound..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let first = trimmed.firstIndex(of: "{"),
               let last = trimmed.lastIndex(of: "}"),
               first <= last {
                return String(trimmed[first...last])
            }
            return trimmed
        }()
        guard let data = jsonCandidate.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let repairs = obj["repairs"] as? [[String: Any]] else {
            return []
        }
        var out: [(id: UUID, actionBeat: String?, visualPrompt: String?, dialogue: String?)] = []
        for entry in repairs {
            guard let idStr = entry["id"] as? String,
                  let uid = UUID(uuidString: idStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                continue
            }
            let action = (entry["actionBeat"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let visual = (entry["visualPrompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dial = (entry["dialogue"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append((
                id: uid,
                actionBeat: (action?.isEmpty == false) ? action : nil,
                visualPrompt: (visual?.isEmpty == false) ? visual : nil,
                dialogue: dial
            ))
        }
        return out
    }

    /// Deterministically merges an LLM-polished script back onto the original project while safeguarding
    /// title, premise, real cast names/portraits, scene assets, locked shots, and original dialogue lines.
    public static func mergePolishedProjectPreservingOriginal(
        original: WuMindShortDramaProject,
        polished: WuMindShortDramaProject,
        mode: WuMindScriptPolishMode
    ) -> (project: WuMindShortDramaProject, preservedLockedShots: Int, dialogueFidelityRestoredCount: Int) {
        var upgraded = polished

        // Preserve project identity, multi-episode linkage, studio settings, billing, and snapshots.
        upgraded.id = original.id
        upgraded.seriesID = original.seriesID
        upgraded.seriesTitle = original.seriesTitle
        upgraded.episodeNumber = original.episodeNumber
        upgraded.previousEpisodeSummary = original.previousEpisodeSummary
        upgraded.resolution = original.resolution
        upgraded.aspectRatio = original.aspectRatio
        upgraded.defaultManagedModelID = original.defaultManagedModelID
        upgraded.audioMode = original.audioMode
        upgraded.transitionStyle = original.transitionStyle
        upgraded.subtitleStyle = original.subtitleStyle
        upgraded.autoLockCharacterPortraits = original.autoLockCharacterPortraits
        upgraded.globalSubtitlesEnabled = original.globalSubtitlesEnabled
        upgraded.globalVoiceoverEnabled = original.globalVoiceoverEnabled
        upgraded.totalGenerations = original.totalGenerations
        upgraded.singleShotReshoots = original.singleShotReshoots
        upgraded.estimatedTotalCostYuan = original.estimatedTotalCostYuan
        upgraded.actualSpentYuan = original.actualSpentYuan
        upgraded.createdAt = original.createdAt
        upgraded.storyBible = original.storyBible
        upgraded.postGradePreset = original.postGradePreset
        upgraded.activeDirectorCutStyle = original.activeDirectorCutStyle
        upgraded.snapshots = original.snapshots
        upgraded.sourceScriptText = original.sourceScriptText
        upgraded.updatedAt = Date()

        let origTitle = sanitizedProjectTitle(original.title)
        if !origTitle.isEmpty && origTitle != "未命名短剧" && origTitle != "未命名新剧" {
            upgraded.title = original.title
        }
        if !original.premise.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            upgraded.premise = original.premise
        }
        if mode == .faithfulDetail {
            upgraded.targetDurationSeconds = original.targetDurationSeconds
        }

        // Preserve sceneLibrary assets (anchors + stage maps) and retain dropped original scenes.
        var mergedScenes: [WuMindDramaSceneAsset] = []
        let normSceneKey: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let oldSceneByKey = Dictionary(
            original.sceneLibrary.map { (normSceneKey($0.name), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seenSceneKeys = Set<String>()
        for var newScene in polished.sceneLibrary {
            let key = normSceneKey(newScene.name)
            guard !key.isEmpty, !seenSceneKeys.contains(key) else { continue }
            seenSceneKeys.insert(key)
            if let oldScene = oldSceneByKey[key] {
                newScene.id = oldScene.id
                if newScene.anchorImageBase64?.isEmpty != false {
                    newScene.anchorImageBase64 = oldScene.anchorImageBase64
                }
                if newScene.stageMap == nil {
                    newScene.stageMap = oldScene.stageMap
                }
                if newScene.layoutDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    newScene.layoutDescription = oldScene.layoutDescription
                }
                if newScene.lightingAndPalette.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    newScene.lightingAndPalette = oldScene.lightingAndPalette
                }
                if newScene.keyProps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    newScene.keyProps = oldScene.keyProps
                }
                if newScene.stagingMap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    newScene.stagingMap = oldScene.stagingMap
                }
            }
            mergedScenes.append(newScene)
        }
        for oldScene in original.sceneLibrary {
            let key = normSceneKey(oldScene.name)
            if !seenSceneKeys.contains(key) {
                mergedScenes.append(oldScene)
                seenSceneKeys.insert(key)
            }
        }
        upgraded.sceneLibrary = mergedScenes

        // Preserve original cast identity, real names, voice presets, actor keys, and portraits.
        let polishedCharsByName = Dictionary(
            polished.characters.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var mergedChars: [WuMindDramaCharacter] = []
        var polishedCharIDToCanonical: [UUID: UUID] = [:]
        var usedPolishedCharIDs = Set<UUID>()

        for (idx, oldChar) in original.characters.enumerated() {
            let oldNameClean = oldChar.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedPolished: WuMindDramaCharacter? = {
                if let exact = polishedCharsByName[oldNameClean] { return exact }
                if idx < polished.characters.count, !usedPolishedCharIDs.contains(polished.characters[idx].id) {
                    return polished.characters[idx]
                }
                return nil
            }()
            var kept = oldChar
            if let p = matchedPolished {
                usedPolishedCharIDs.insert(p.id)
                polishedCharIDToCanonical[p.id] = oldChar.id
                // Only replace name if original was a generic placeholder like "主角A".
                if isGenericPlaceholderCharacterName(oldNameClean) {
                    let pName = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pName.isEmpty && !isGenericPlaceholderCharacterName(pName) {
                        kept.name = pName
                    }
                }
                if kept.roleSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    kept.roleSummary = p.roleSummary
                }
                if kept.appearanceTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (p.appearanceTag.count > kept.appearanceTag.count && kept.appearanceTag.count < 16) {
                    kept.appearanceTag = p.appearanceTag
                }
                if kept.wardrobeTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (p.wardrobeTag.count > kept.wardrobeTag.count && kept.wardrobeTag.count < 10) {
                    kept.wardrobeTag = p.wardrobeTag
                }
                if kept.expressionNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    kept.expressionNotes = p.expressionNotes
                }
                if kept.referenceImageBase64?.isEmpty != false {
                    kept.referenceImageBase64 = p.referenceImageBase64
                }
                if kept.sideProfileImageBase64?.isEmpty != false {
                    kept.sideProfileImageBase64 = p.sideProfileImageBase64
                }
                if kept.fullBodyImageBase64?.isEmpty != false {
                    kept.fullBodyImageBase64 = p.fullBodyImageBase64
                }
            }
            mergedChars.append(kept)
        }
        // Only allow brand-new characters in duration-expansion mode (never sneak new cast into faithful polish).
        if mode == .expandDurationSameScene {
            for p in polished.characters where !usedPolishedCharIDs.contains(p.id) {
                if !mergedChars.contains(where: { $0.name == p.name }) {
                    mergedChars.append(p)
                    polishedCharIDToCanonical[p.id] = p.id
                }
            }
        } else if mergedChars.isEmpty {
            mergedChars = polished.characters
        }
        upgraded.characters = mergedChars
        let validCharIDs = Set(mergedChars.map(\.id))

        let remapCharID: (UUID?) -> UUID? = { rawID in
            guard let rawID else { return nil }
            if let mapped = polishedCharIDToCanonical[rawID] { return mapped }
            return validCharIDs.contains(rawID) ? rawID : nil
        }

        let mergeShotDetails: (WuMindDramaShot, WuMindDramaShot, Bool) -> (WuMindDramaShot, Bool) = { oldShot, pShot, keepDuration in
            var s = oldShot
            var restoredDialogue = false

            let oldDialogueClean = oldShot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let newDialogueClean = pShot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !oldDialogueClean.isEmpty {
                if newDialogueClean.isEmpty || textBigramOverlap(oldDialogueClean, newDialogueClean) < 0.55 {
                    s.dialogue = oldShot.dialogue
                    s.subtitleText = oldShot.subtitleText
                    restoredDialogue = true
                } else {
                    s.updateSpokenLine(pShot.dialogue)
                }
            } else if !newDialogueClean.isEmpty {
                s.updateSpokenLine(pShot.dialogue)
            }

            if !pShot.visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.visualPrompt = pShot.visualPrompt
            }
            if !pShot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.actionBeat = pShot.actionBeat
            }
            if !pShot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.sceneSetting = pShot.sceneSetting
            }
            if !pShot.cameraMovement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.cameraMovement = pShot.cameraMovement
            }
            if let preset = pShot.cameraPreset {
                s.cameraPreset = preset
            }
            if !pShot.cameraBlockingNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.cameraBlockingNote = pShot.cameraBlockingNote
            }
            if !pShot.emotionTone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.emotionTone = pShot.emotionTone
            }
            if !pShot.sfxCue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.sfxCue = pShot.sfxCue
            }
            if !pShot.storyBeatTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.storyBeatTag = pShot.storyBeatTag
            }
            if let transition = pShot.transitionToNext {
                s.transitionToNext = transition
            }
            // Keep original title/speaker/sceneGroup so the shot never drifts into a different scene or character.
            if oldShot.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !pShot.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.title = pShot.title
            }
            if oldShot.sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !pShot.sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.sceneGroup = pShot.sceneGroup
            }
            if oldShot.characterID == nil {
                s.characterID = remapCharID(pShot.characterID)
            }
            if oldShot.appearingCharacterIDs.isEmpty {
                s.appearingCharacterIDs = pShot.appearingCharacterIDs.compactMap(remapCharID)
            }
            if !keepDuration && !oldShot.userDidCustomTrim {
                s.durationSeconds = pShot.durationSeconds
                s.trimStartSeconds = 0
                s.trimEndSeconds = pShot.durationSeconds
            }
            // Always retain user preferences and locked/rendered media compatibly.
            s.preferredManagedModelID = oldShot.preferredManagedModelID
            s.preferredEngine = oldShot.preferredEngine
            s.preferredResolution = oldShot.preferredResolution
            s.preferredAudioMode = oldShot.preferredAudioMode
            s.userDidCustomTrim = oldShot.userDidCustomTrim
            if oldShot.userDidCustomTrim {
                s.trimStartSeconds = oldShot.trimStartSeconds
                s.trimEndSeconds = oldShot.trimEndSeconds
            }
            s.subtitleEnabled = oldShot.subtitleEnabled
            s.voiceoverEnabled = oldShot.voiceoverEnabled
            // Always preserve already-rendered paid takes and existing keyframes across faithful script polish.
            s.takes = oldShot.takes
            s.activeTakeID = oldShot.activeTakeID
            if s.keyframeImageBase64 == nil {
                s.keyframeImageBase64 = oldShot.keyframeImageBase64
            }
            if s.endKeyframeImageBase64 == nil {
                s.endKeyframeImageBase64 = oldShot.endKeyframeImageBase64
            }
            return (s, restoredDialogue)
        }

        var preservedLockedShots = 0
        var dialogueFidelityRestoredCount = 0

        switch mode {
        case .faithfulDetail:
            var finalShots: [WuMindDramaShot] = []
            finalShots.reserveCapacity(original.shots.count)
            for (idx, oldShot) in original.shots.enumerated() {
                if oldShot.isLocked {
                    preservedLockedShots += 1
                    finalShots.append(oldShot)
                    continue
                }
                guard idx < polished.shots.count else {
                    finalShots.append(oldShot)
                    continue
                }
                let merged = mergeShotDetails(oldShot, polished.shots[idx], true)
                if merged.1 {
                    dialogueFidelityRestoredCount += 1
                }
                finalShots.append(merged.0)
            }
            upgraded.shots = finalShots

        case .expandDurationSameScene:
            var matchedOldIndices = Set<Int>()
            var finalShots: [WuMindDramaShot] = []
            finalShots.reserveCapacity(max(original.shots.count, polished.shots.count))
            for (idx, pShot) in polished.shots.enumerated() {
                let matchedOldIdx: Int? = {
                    let pDial = pShot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pDial.isEmpty {
                        var best: (idx: Int, score: Double)?
                        for (oi, oldS) in original.shots.enumerated() where !matchedOldIndices.contains(oi) {
                            let oDial = oldS.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !oDial.isEmpty else { continue }
                            let score = textBigramOverlap(oDial, pDial)
                            if score >= 0.55 && (best == nil || score > best!.score) {
                                best = (oi, score)
                            }
                        }
                        if let best { return best.idx }
                    }
                    if idx < original.shots.count && !matchedOldIndices.contains(idx) {
                        return idx
                    }
                    return nil
                }()

                if let oi = matchedOldIdx {
                    matchedOldIndices.insert(oi)
                    let oldShot = original.shots[oi]
                    if oldShot.isLocked {
                        preservedLockedShots += 1
                        finalShots.append(oldShot)
                    } else {
                        let merged = mergeShotDetails(oldShot, pShot, false)
                        if merged.1 {
                            dialogueFidelityRestoredCount += 1
                        }
                        finalShots.append(merged.0)
                    }
                } else {
                    var extra = pShot
                    extra.characterID = remapCharID(pShot.characterID)
                    extra.appearingCharacterIDs = pShot.appearingCharacterIDs.compactMap(remapCharID)
                    finalShots.append(extra)
                }
            }
            // Ensure no locked original shot was silently dropped during expansion.
            for (oi, oldShot) in original.shots.enumerated() where !matchedOldIndices.contains(oi) && oldShot.isLocked {
                preservedLockedShots += 1
                finalShots.insert(oldShot, at: min(oi, finalShots.count))
            }
            upgraded.shots = finalShots
        }

        return (upgraded, preservedLockedShots, dialogueFidelityRestoredCount)
    }

    /// Generates a strict continuation prompt for Episode N+1, preserving locked cast, visual style anchor,
    /// scene library, and picking up seamlessly from the previous episode's cliffhanger.
    public static func nextEpisodeSystemPrompt(
        previousEpisode: WuMindShortDramaProject,
        nextEpisodeNumber: Int,
        directionHint: String,
        targetDurationSeconds: Int,
        aspectRatio: WuMindDramaAspectRatio = .portrait9x16,
        allowedVideoDurations: [Int] = [5, 6, 8, 10]
    ) -> String {
        let clampedDuration = max(30, min(180, targetDurationSeconds))
        let budget = recommendedShotCountRange(for: clampedDuration)
        let cleanLadder = Array(Set(allowedVideoDurations.filter { $0 > 0 })).sorted()
        let ladderText = (cleanLadder.isEmpty ? [5, 6, 8, 10] : cleanLadder).map(String.init).joined(separator: "、")
        let rosterLines = previousEpisode.characters.map { c in
            let w = c.wardrobeTag.isEmpty ? "" : "｜套装：\(c.wardrobeTag)"
            return "- 姓名：\(c.name)｜定位：\(c.roleSummary)｜固定外形（禁止改动）：\(c.appearanceTag)\(w)｜voice：\(c.voicePreset.rawValue)"
        }.joined(separator: "\n")
        let sceneLines = previousEpisode.sceneLibrary.map { s in
            "- 场景：\(s.name)｜布局：\(s.layoutDescription)｜固定站位：\(s.stagingMap)｜道具：\(s.keyProps)"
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
        你是国内头部爆款连续微短剧 6 角色总导演室。请紧接上一集结尾，创作《\(sanitizedProjectTitle(previousEpisode.seriesTitle))》第 \(nextEpisodeNumber) 集的完整分镜剧本（\(aspectRatio.label)）。
        【上集衔接信息】
        - 上集标题：《\(sanitizedProjectTitle(previousEpisode.title))》（第 \(previousEpisode.episodeNumber) 集）
        - 上集大纲：\(previousEpisode.episodeSynopsis.isEmpty ? previousEpisode.premise : previousEpisode.episodeSynopsis)
        - 统一画风锚点（严格延续）：\(previousEpisode.visualStyleAnchor.isEmpty ? defaultVisualStyleAnchor(for: previousEpisode.genre) : previousEpisode.visualStyleAnchor)
        - 锁定角色名单（姓名/外形/服装/音色必须一字不差沿用，禁止换脸换装）：
        \(rosterLines)
        \(sceneLines.isEmpty ? "" : "- 既有场景库（同场次严禁改变布局与站位）：\n\(sceneLines)\n")\(WuMindProductionIntelligence.storyBiblePromptContext(for: previousEpisode).isEmpty ? "" : "\(WuMindProductionIntelligence.storyBiblePromptContext(for: previousEpisode))\n")- 上集最后 2 镜悬念尾钩：
        \(tailShots)
        - \(directionBlock)

        【本集硬性要求】
        1. 【时长与镜数硬性指标】：目标总时长 **\(clampedDuration) 秒**，共 **\(budget.targetShots) 个分镜**（不少于 \(budget.minShots) 个，每镜 `durationSeconds` 仅取数字 **\(ladderText)**）；**所有分镜 `durationSeconds` 累加总时长必须达到 \(budget.minTotalSeconds)~\(clampedDuration + 12) 秒**！
        2. 开场第 1 镜必须直接承接上集末尾危机/对白，3 秒抓人。
        \(unidirectionalTimelineRule)
        3. 【严控台词防漏词与拖慢】：5~6秒镜 12~18 字、8秒镜 18~24 字、10秒镜 24~32 字，禁止过短导致拖慢语速，也禁止过长导致吞字。
        4. `title` 为简洁本集副标题（不要带"第X集"或逗号），每镜 `title` 不要带"第N镜·"前缀。
        5. 字符串内部引用请用「」或“”，禁止出现未转义英文双引号 `"`，不要任何解释文字。严格按以下 JSON 字段输出：
        {
          "title": "本集副标题",
          "episodeSynopsis": "本集大纲",
          "visualStyleAnchor": "统一画风锚点",
          "sceneLibrary": [
            { "name": "主场景", "layoutDescription": "空间布局", "lightingAndPalette": "光源与色温", "keyProps": "核心道具", "stagingMap": "人物固定站位" }
          ],
          "characters": [
            { "name": "角色姓名", "roleSummary": "定位", "appearanceTag": "固定外形", "wardrobeTag": "固定服装", "expressionNotes": "神态", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "镜头短标题",
              "storyBeatTag": "黄金钩子",
              "sceneGroup": "主场景",
              "sceneSetting": "地点时间光影",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "cameraBlockingNote": "人物站位与视线",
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
            let roleSummary = (c.roleSummary ?? "核心角色").trimmingCharacters(in: .whitespacesAndNewlines)
            let appearanceTag = (c.appearanceTag ?? "现代写实电影造型").trimmingCharacters(in: .whitespacesAndNewlines)
            let voice = resolveVoicePreset(
                raw: c.voice,
                name: name,
                roleSummary: roleSummary,
                appearanceTag: appearanceTag
            )
            return WuMindDramaCharacter(
                name: name,
                roleSummary: roleSummary,
                appearanceTag: appearanceTag,
                voicePreset: voice,
                actorKey: name,
                wardrobeTag: (c.wardrobeTag ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                expressionNotes: (c.expressionNotes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

        let shots: [WuMindDramaShot] = rawShots.enumerated().map { _, item in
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
            let cameraBlockingNote = (item.cameraBlockingNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let visual = (item.visualPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? "电影感构图，\(premise)"
            let dialogue = (item.dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dur = max(4.0, min(15.0, item.durationSeconds ?? 6.0))
            let matchedChar = matchSpeakerCharacter(
                rawName: item.characterName,
                dialogue: dialogue,
                actionBeat: actionBeat,
                visualPrompt: visual,
                characters: characters
            )
            var appearingIDs: [UUID] = []
            if let names = item.appearingCharacters {
                for rawName in names {
                    let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanName.isEmpty else { continue }
                    if let found = characters.first(where: { $0.name == cleanName || $0.name.contains(cleanName) || cleanName.contains($0.name) }),
                       !isOffScreenVoiceOnlyCharacter(found),
                       !appearingIDs.contains(found.id) {
                        appearingIDs.append(found.id)
                    }
                    if appearingIDs.count >= 6 { break }
                }
            }
            let beats: [WuMindDialogueBeat] = (item.dialogueBeats ?? []).compactMap { rb in
                let text = (rb.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let spkName = (rb.speakerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let spkChar = matchSpeakerCharacter(
                    rawName: spkName,
                    dialogue: text,
                    actionBeat: actionBeat,
                    visualPrompt: visual,
                    characters: characters
                )
                let listeners: [UUID] = (rb.listenerNames ?? []).compactMap { ln in
                    let cleanLN = ln.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanLN.isEmpty else { return nil }
                    return characters.first(where: { $0.name == cleanLN || $0.name.contains(cleanLN) || cleanLN.contains($0.name) })?.id
                }
                return WuMindDialogueBeat(
                    characterID: spkChar?.id,
                    speakerName: spkChar?.name ?? (spkName.isEmpty ? (matchedChar?.name ?? "角色") : spkName),
                    text: text,
                    emotionTone: (rb.emotionTone ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    startSeconds: rb.startSeconds ?? 0.0,
                    endSeconds: rb.endSeconds ?? min(dur, (rb.startSeconds ?? 0.0) + 3.0),
                    isVoiceOver: rb.isVoiceOver ?? false,
                    listenerCharacterIDs: listeners
                )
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
                preferredEngine: defaultEngine,
                dialogueBeats: beats,
                cameraBlockingNote: cameraBlockingNote
            )
        }

        let rawProjectTitle = (decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? naturalTitleClause(from: premise)
        let title = sanitizedProjectTitle(rawProjectTitle)
        let synopsis = (decoded.episodeSynopsis ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let styleAnchor = (decoded.visualStyleAnchor?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? defaultVisualStyleAnchor(for: genre)

        var sceneAssets: [WuMindDramaSceneAsset] = (decoded.sceneLibrary ?? []).compactMap { rs in
            let name = (rs.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return WuMindDramaSceneAsset(
                name: name,
                layoutDescription: (rs.layoutDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                lightingAndPalette: (rs.lightingAndPalette ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                keyProps: (rs.keyProps ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                stagingMap: (rs.stagingMap ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        if sceneAssets.isEmpty {
            var seen = Set<String>()
            for shot in shots {
                let grp = normalizedSceneGroup(for: shot)
                if !grp.isEmpty && !seen.contains(grp) {
                    seen.insert(grp)
                    sceneAssets.append(WuMindDramaSceneAsset(
                        name: grp,
                        layoutDescription: shot.sceneSetting,
                        lightingAndPalette: styleAnchor
                    ))
                }
            }
        }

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
            shots: shots,
            sceneLibrary: sceneAssets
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
        let resolvedVoice = resolveVoicePreset(
            raw: character.voicePreset.rawValue,
            name: character.name,
            roleSummary: character.roleSummary,
            appearanceTag: character.appearanceTag
        )
        let genderClause = resolvedVoice.genderLabel.map { "性别锁定：\($0)（必须生成\($0)肖像，严禁画错性别）。" } ?? ""
        return "3:4 竖版角色定妆照，影视级真人写实人像摄影，正面微侧半身胸部以上构图，面部五官清晰立体、眼神有戏。\(genderClause)角色「\(character.name)」（\(character.roleSummary)）：\(character.appearanceTag)。画面风格：\(resolvedStyle)。柔和干净的中性浅灰影棚背景，无文字、无水印、无边框、无多人。单人单头自然解剖比例，禁止双头、双面脸或五官畸形。"
    }

    /// Generates a clean studio side/3-quarter turnaround portrait prompt for actor library multi-angle locking.
    public static func characterSideProfilePrompt(
        for character: WuMindDramaCharacter,
        project: WuMindShortDramaProject
    ) -> String {
        let style = project.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStyle = style.isEmpty ? defaultVisualStyleAnchor(for: project.genre) : style
        let resolvedVoice = resolveVoicePreset(
            raw: character.voicePreset.rawValue,
            name: character.name,
            roleSummary: character.roleSummary,
            appearanceTag: character.appearanceTag
        )
        let genderClause = resolvedVoice.genderLabel.map { "性别锁定：\($0)（必须生成\($0)肖像，严禁画错性别）。" } ?? ""
        let wardrobeClause = character.wardrobeTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "，服装套装：\(character.wardrobeTag)"
        return "3:4 竖版角色侧面定妆照，影视级真人写实人像摄影，严格延续参考正面照同一张脸与骨相特征的 45°~90° 侧颜半身构图，耳廓、下颌线、发型与服装细节完全一致。\(genderClause)角色「\(character.name)」（\(character.roleSummary)）：\(character.appearanceTag)\(wardrobeClause)。画面风格：\(resolvedStyle)。柔和干净的中性浅灰影棚背景，无文字、无水印、无边框、无多人。单人单头自然解剖比例，禁止双头、双面脸或五官畸形。"
    }

    /// Generates an empty-set establishing master reference prompt for a reusable scene asset (`场景库基准图`).
    public static func sceneAnchorPrompt(
        for asset: WuMindDramaSceneAsset,
        project: WuMindShortDramaProject
    ) -> String {
        let style = project.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStyle = style.isEmpty ? defaultVisualStyleAnchor(for: project.genre) : style
        var parts: [String] = [
            "\(project.aspectRatio.label)电影级空镜场景基准图，场景名称：「\(asset.name)」。",
            "画面风格：\(resolvedStyle)。",
        ]
        if !asset.layoutDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("建筑与空间布局：\(asset.layoutDescription)。")
        }
        if !asset.lightingAndPalette.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("主辅光源与色调：\(asset.lightingAndPalette)。")
        }
        if !asset.keyProps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("固定关键道具：\(asset.keyProps)。")
        }
        if !asset.stagingMap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("机位预留空间参考（不要画人物）：\(asset.stagingMap)。")
        }
        parts.append("无人物、无文字、无水印、无边框，透视严谨、光影真实，用于后续所有同场次分镜保持统一空间连续性。")
        return parts.joined(separator: " ")
    }

    /// Generates a 9:16 vertical first-frame keyframe prompt via `image_edit` to anchor the exact character into the shot scene.
    public static func shotKeyframePrompt(
        for shot: WuMindDramaShot,
        character: WuMindDramaCharacter?,
        project: WuMindShortDramaProject,
        reshootInstruction: String = "",
        appearingCharacters: [WuMindDramaCharacter] = [],
        referenceLabels: [String] = [],
        hasSceneReference: Bool = false,
        isSameFramingContinuation: Bool = false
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
        if let asset = project.sceneAsset(for: shot) {
            var lockItems: [String] = []
            if !asset.layoutDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lockItems.append("布局=\(asset.layoutDescription)")
            }
            if !asset.stagingMap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lockItems.append("固定站位=\(asset.stagingMap)")
            }
            if !asset.keyProps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lockItems.append("关键道具=\(asset.keyProps)")
            }
            if !lockItems.isEmpty {
                parts.append("【场景库与固定站位锁定】场景「\(asset.name)」：\(lockItems.joined(separator: "；"))。")
            }
            if let stageMap = asset.stageMap {
                let stageText = WuMindProductionIntelligence.compileStageBlockingPrompt(
                    stageMap: stageMap,
                    cameraRig: shot.cameraRig,
                    appearingActorNames: effectiveCast.map(\.name)
                )
                if !stageText.isEmpty { parts.append(stageText) }
            }
        }
        if !shot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("场景光影：\(shot.sceneSetting)。")
        }
        if hasSceneReference {
            if isSameFramingContinuation {
                parts.append("【场景空间严格连续】必须与同场次基准图保持完全相同的室内装修布局、桌椅材质、背景陈设、窗外天气与整体色温光影，严禁更换成街头、校园或其他无关地点。")
            } else {
                parts.append("【仅继承空间与光影，必须按本镜新景别重新构图】参考图仅用于锁定同一房间装修、家具材质、窗外景致与整体色温；必须严格按本镜指定景别（\(shot.cameraFraming.label)）与新机位角度重新构图，严禁照搬上一镜的画面构图或人物静止姿势！")
            }
        }
        if !shot.cameraBlockingNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("【机位与视线调度】\(shot.cameraBlockingNote)。")
        }
        if effectiveCast.count == 1 {
            parts.append("【单人镜头·严禁多余人物】本镜画面内只允许出现「\(effectiveCast[0].name)」1 位人物！严禁在车内驾驶座、副驾驶座或背景中凭空添加剧本未写明的司机、保镖、乘客或路人！")
        } else if effectiveCast.count >= 2 {
            parts.append("【精确人数锁定】本镜画面内仅允许出现剧本指定的 \(effectiveCast.count) 位角色（\(effectiveCast.map(\.name).joined(separator: "、"))），严禁凭空增加剧本未写明的司机或路人！")
        }
        if !effectiveCast.isEmpty {
            let castLockLines = effectiveCast.map { c in
                let wardrobe = c.wardrobeTag.trimmingCharacters(in: .whitespacesAndNewlines)
                let extra = wardrobe.isEmpty ? "" : "；服装：\(wardrobe)"
                return "「\(c.name)」（固定外形：\(c.appearanceTag)\(extra)）"
            }.joined(separator: "、")
            parts.append("【全员严格锁脸锁装】画面中所有出镜角色必须与各自参考定妆照保持同一张脸、五官比例、肤色、发型与服装款式材质完全一致，禁止换脸、禁止串脸、禁止换装：\(castLockLines)。")
        }
        if let vehicleRule = vehicleAndPropContinuityDirective(for: shot, project: project) {
            parts.append(vehicleRule)
        }
        if !shot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("【首帧起始瞬间 t=0s（严禁提前画出动作结局）】仅定格本镜动作刚开始前的第 0 秒起始瞬间（参考本镜起点：\(shot.actionBeat)），严禁把动作结束后的状态提前画在首帧（例如“走近车门亮灯”的首帧人物应距车门数步正要走近、车门紧闭，绝不可提前画成已拉开车门或已离场，否则视频会产生穿模瞬移）！")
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
    /// reference-frame locking, scene staging, camera blocking, multi-speaker anti-lip-bleed rules, and native audio cues.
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
        if let asset = project.sceneAsset(for: shot) {
            segments.append("【场景库与固定站位锁定】场景「\(asset.name)」：布局=\(asset.layoutDescription)；固定站位=\(asset.stagingMap)；关键道具=\(asset.keyProps)；切特写再回全景时人物站位与道具位置严禁错乱！")
            if let stageMap = asset.stageMap {
                let stageText = WuMindProductionIntelligence.compileStageBlockingPrompt(
                    stageMap: stageMap,
                    cameraRig: shot.cameraRig,
                    appearingActorNames: effectiveCast.map(\.name)
                )
                if !stageText.isEmpty { segments.append(stageText) }
            }
        }
        let compiledCues = shot.performanceCues.isEmpty
            ? (effectiveCast.count >= 2 ? WuMindProductionIntelligence.ensureReactionCuesForSilentActors(shot: shot, characters: project.characters) : [])
            : shot.performanceCues
        let cuePrompt = WuMindProductionIntelligence.compilePerformanceDirectionPrompt(cues: compiledCues)
        if !cuePrompt.isEmpty {
            segments.append(cuePrompt)
        }
        if let fusion = shot.liveActionFusion {
            segments.append(WuMindWaveBProduction.buildLiveActionFusionPrompt(spec: fusion, shot: shot, project: project))
        }
        if let region = shot.regionEditSpec, !region.editInstruction.isEmpty {
            segments.append("【局部框选编辑·\(region.targetLabel)】(\(String(format: "%.1f-%.1fs", region.startSeconds, region.endSeconds))) 仅修改指定区域：\(region.editInstruction)\(region.preserveBackground ? "，严格保留其余人物与背景不变。" : "。")")
        }
        let cleanScene = shot.sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanScene.isEmpty {
            segments.append("场景与光影：\(cleanScene)。")
        }
        segments.append("【空间连续锁定】严格保持「\(resolvedSceneGroup)」同一空间陈设、桌椅布局与光影色温，禁止镜头途中跳变到其他无关地点。")
        if !shot.cameraBlockingNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            segments.append("【机位与视线调度】\(shot.cameraBlockingNote)。")
        }
        if effectiveCast.count == 1 {
            segments.append("【单人镜头·严禁多余人物】本镜画面内只允许出现「\(effectiveCast[0].name)」1 位人物！严禁在车内驾驶座、副驾驶座或背景中凭空添加剧本未写明的司机、保镖、乘客或路人！")
        } else if effectiveCast.count >= 2 {
            segments.append("【精确人数锁定】本镜画面内仅允许出现剧本指定的 \(effectiveCast.count) 位角色（\(effectiveCast.map(\.name).joined(separator: "、"))），严禁凭空增加剧本未写明的司机或路人！")
        }
        if !effectiveCast.isEmpty {
            let dna = effectiveCast.map { c in
                let wardrobe = c.wardrobeTag.trimmingCharacters(in: .whitespacesAndNewlines)
                return wardrobe.isEmpty ? "「\(c.name)」\(c.appearanceTag)" : "「\(c.name)」\(c.appearanceTag)（套装：\(wardrobe)）"
            }.joined(separator: "；")
            let header = effectiveCast.count == 1
                ? "【角色严格锁定｜禁止换脸换装】出镜角色固定外形："
                : "【全员角色严格锁定｜禁止换脸换装串脸】出镜角色固定外形："
            segments.append("\(header)\(dna)。")
        }
        if let vehicleRule = vehicleAndPropContinuityDirective(for: shot, project: project) {
            segments.append(vehicleRule)
        }
        if hasReferenceImage {
            segments.append("【首帧参考图锁定与防瞬移铁律】动作必须严格从首帧人物当前精确坐标与朝向平滑起动、单向推进，严禁人物走过目标后再瞬移回原位、严禁凭空消失闪现、严禁变脸、严禁服装/车型突变、严禁头部扭曲或双面双头。")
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
        } else if !shot.dialogueBeats.isEmpty {
            let beatLines = shot.dialogueBeats.map { beat in
                let timeTag = String(format: "%.1f-%.1fs", beat.startSeconds, beat.endSeconds)
                let modeTag = beat.isVoiceOver ? "画外音(画面人物闭口)" : "出镜开口"
                let emo = beat.emotionTone.isEmpty ? "" : "，情绪：\(beat.emotionTone)"
                let beatChar = project.characters.first(where: { $0.id == beat.characterID })
                    ?? project.characters.first(where: { $0.name == beat.speakerName })
                let voiceClause: String = {
                    guard let bc = beatChar else { return "" }
                    let genderPrefix = bc.voicePreset.genderLabel.map { "必须\($0)嗓音，" } ?? ""
                    return "，音色：\(genderPrefix)\(bc.voicePreset.nativePromptTimbre)"
                }()
                let listeners = beat.listenerCharacterIDs.compactMap { lid in
                    project.characters.first(where: { $0.id == lid })?.name
                }
                let listenerClause = listeners.isEmpty ? "" : "；同框「\(listeners.joined(separator: "、"))」严禁跟着张嘴"
                return "[\(timeTag)]「\(beat.speakerName)」(\(modeTag)\(emo)\(voiceClause))：“\(beat.text)”\(listenerClause)"
            }.joined(separator: "；")
            segments.append("【多角色分时对白、音色与防串嘴铁律】\(beatLines)。必须一字不差逐字说出指定中文台词，严禁改词、漏词、吞字或自由发挥，严禁男女声错配、严禁非说话人跟着张嘴。")
            if !cleanSFX.isEmpty {
                segments.append("环境音效：\(cleanSFX)（音量低于对白，无字幕水印）。")
            }
        } else if requestNativeAudio {
            if !cleanDialogue.isEmpty {
                let speaker = character?.name ?? "主角"
                let emotionClause = cleanEmotion.isEmpty ? "情绪自然贴合剧情" : "情绪：\(cleanEmotion)"
                let voiceLockClause: String = {
                    guard let c = character else { return "" }
                    let resolvedVoice = resolveVoicePreset(
                        raw: c.voicePreset.rawValue,
                        name: c.name,
                        roleSummary: c.roleSummary,
                        appearanceTag: c.appearanceTag
                    )
                    let genderPrefix = resolvedVoice.genderLabel.map { "必须使用\($0)嗓音，" } ?? ""
                    return "【音色与性别强制锁定：\(genderPrefix)\(resolvedVoice.nativePromptTimbre)，严禁男女声错配】"
                }()
                let effDur = targetDurationSeconds ?? shot.durationSeconds
                let audit = dialogueSpeechAudit(dialogue: cleanDialogue, shotSeconds: effDur)
                if effDur >= audit.estimatedSpeechSeconds + 3.0 {
                    segments.append("\(voiceLockClause)【正常语速对白】角色「\(speaker)」必须一字不差逐字说出唯一指定中文台词，以正常自然语速（约3.8字/秒）在镜头前半段清晰说出：“\(cleanDialogue)”（\(emotionClause)）；说完后立刻闭口保持眼神与动作表演，仅留环境音，严禁拖慢语速、严禁改词漏词吞字或自由发挥。")
                } else if hasReferenceImage {
                    segments.append("\(voiceLockClause)【精准口型对白】顺应首帧人物自然朝向，角色「\(speaker)」必须一字不差逐字说出唯一指定中文台词：“\(cleanDialogue)”（\(emotionClause)），口型与字音精准同步，严禁改词、漏词、吞字或自由发挥，严禁为面对镜头强行扭头或长出第二张脸。")
                } else {
                    segments.append("\(voiceLockClause)【精准口型对白】人物正对或微侧面对镜头，嘴唇清晰可见，角色「\(speaker)」必须一字不差逐字说出唯一指定中文台词：“\(cleanDialogue)”（\(emotionClause)），口型与字音精准同步，严禁改词、漏词、吞字或自由发挥。")
                }
                if effectiveCast.count >= 2 {
                    let listeners = effectiveCast.filter { $0.id != character?.id }.map(\.name).filter { !$0.isEmpty }
                    if !listeners.isEmpty {
                        segments.append("【防串嘴铁律】本镜仅「\(speaker)」开口说出上述台词，同框角色「\(listeners.joined(separator: "、"))」必须全程闭口倾听、以眼神与神态反应，严禁非说话人跟着张嘴动嘴！")
                    }
                }
            }
            if !cleanSFX.isEmpty {
                segments.append("环境音效：\(cleanSFX)（音量低于对白，无字幕水印）。")
            } else if cleanDialogue.isEmpty {
                segments.append("环境音效：真实贴合画面的电影级环境音与动作音效（无文字水印）。")
            }
        } else if !cleanDialogue.isEmpty {
            let voiceLockClause: String = {
                guard let c = character else { return "" }
                let resolvedVoice = resolveVoicePreset(
                    raw: c.voicePreset.rawValue,
                    name: c.name,
                    roleSummary: c.roleSummary,
                    appearanceTag: c.appearanceTag
                )
                let genderPrefix = resolvedVoice.genderLabel.map { "必须使用\($0)嗓音，" } ?? ""
                return "【音色与性别强制锁定：\(genderPrefix)\(resolvedVoice.nativePromptTimbre)，严禁男女声错配】"
            }()
            if hasReferenceImage {
                segments.append("\(voiceLockClause)顺应首帧人物自然朝向，口型自然贴合中文台词：“\(cleanDialogue)”（必须一字不差，画面无字幕水印）。")
            } else {
                segments.append("\(voiceLockClause)人物正对或微侧面对镜头，口型自然贴合中文台词：“\(cleanDialogue)”（必须一字不差，画面无字幕水印）。")
            }
        }
        segments.append("【严禁画面出现字幕与文字】画面必须为纯净原始电影画面，底部及全屏绝对禁止生成任何字幕、台词条、中英文字、花字或水印（字幕仅在后期叠加）。Clean raw cinema footage only, strictly NO subtitles, NO captions, NO burned-in text, NO on-screen Chinese characters, NO watermark.")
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
            target.updateSpokenLine(updatedDialogue)
        }

        target.preferredEngine = take.engine
        target.takes.append(take)
        target.activeTakeID = take.id
        target.qaReport = nil
        target.needsVisualReview = false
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
        if next.shots[idx].qaReport?.takeID != takeID {
            next.shots[idx].qaReport = nil
        }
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
        struct RawScene: Decodable {
            let name: String?
            let layoutDescription: String?
            let lightingAndPalette: String?
            let keyProps: String?
            let stagingMap: String?
        }
        struct RawDialogueBeat: Decodable {
            let speakerName: String?
            let text: String?
            let emotionTone: String?
            let startSeconds: Double?
            let endSeconds: Double?
            let isVoiceOver: Bool?
            let listenerNames: [String]?
        }
        struct RawCharacter: Decodable {
            let name: String?
            let roleSummary: String?
            let appearanceTag: String?
            let wardrobeTag: String?
            let expressionNotes: String?
            let voice: String?

            init(
                name: String? = nil,
                roleSummary: String? = nil,
                appearanceTag: String? = nil,
                wardrobeTag: String? = nil,
                expressionNotes: String? = nil,
                voice: String? = nil
            ) {
                self.name = name
                self.roleSummary = roleSummary
                self.appearanceTag = appearanceTag
                self.wardrobeTag = wardrobeTag
                self.expressionNotes = expressionNotes
                self.voice = voice
            }
        }
        struct RawShot: Decodable {
            let title: String?
            let storyBeatTag: String?
            let sceneGroup: String?
            let sceneSetting: String?
            let framing: String?
            let cameraMovement: String?
            let cameraPreset: String?
            let cameraBlockingNote: String?
            let transitionToNext: String?
            let actionBeat: String?
            let visualPrompt: String?
            let characterName: String?
            let appearingCharacters: [String]?
            let dialogue: String?
            let dialogueBeats: [RawDialogueBeat]?
            let emotionTone: String?
            let sfxCue: String?
            let durationSeconds: Double?

            private enum CodingKeys: String, CodingKey {
                case title, storyBeatTag, sceneGroup, sceneSetting, framing, cameraMovement, cameraPreset, cameraBlockingNote, transitionToNext
                case actionBeat, visualPrompt, characterName, appearingCharacters, dialogue, dialogueBeats, emotionTone, sfxCue, durationSeconds
            }

            init(
                title: String? = nil,
                storyBeatTag: String? = nil,
                sceneGroup: String? = nil,
                sceneSetting: String? = nil,
                framing: String? = nil,
                cameraMovement: String? = nil,
                cameraPreset: String? = nil,
                cameraBlockingNote: String? = nil,
                transitionToNext: String? = nil,
                actionBeat: String? = nil,
                visualPrompt: String? = nil,
                characterName: String? = nil,
                appearingCharacters: [String]? = nil,
                dialogue: String? = nil,
                dialogueBeats: [RawDialogueBeat]? = nil,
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
                self.cameraBlockingNote = cameraBlockingNote
                self.transitionToNext = transitionToNext
                self.actionBeat = actionBeat
                self.visualPrompt = visualPrompt
                self.characterName = characterName
                self.appearingCharacters = appearingCharacters
                self.dialogue = dialogue
                self.dialogueBeats = dialogueBeats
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
                cameraBlockingNote = try c.decodeIfPresent(String.self, forKey: .cameraBlockingNote)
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
                dialogueBeats = try? c.decodeIfPresent([RawDialogueBeat].self, forKey: .dialogueBeats)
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
        let sceneLibrary: [RawScene]?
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

        let scenesRaw = pickValue(in: container, keys: ["sceneLibrary", "scene_library", "场景库"]) as? [Any] ?? []
        let sceneLibrary: [RawDramaPayload.RawScene] = scenesRaw.compactMap { item in
            guard let sc = item as? [String: Any] else { return nil }
            let name = coerceString(pickValue(in: sc, keys: ["name", "scene_name", "sceneName", "场次", "名称"]))
            guard let validName = name, !validName.isEmpty else { return nil }
            return RawDramaPayload.RawScene(
                name: validName,
                layoutDescription: coerceString(pickValue(in: sc, keys: ["layoutDescription", "layout_description", "layout", "布局"])),
                lightingAndPalette: coerceString(pickValue(in: sc, keys: ["lightingAndPalette", "lighting_and_palette", "lighting", "光影"])),
                keyProps: coerceString(pickValue(in: sc, keys: ["keyProps", "key_props", "props", "道具"])),
                stagingMap: coerceString(pickValue(in: sc, keys: ["stagingMap", "staging_map", "staging", "站位"]))
            )
        }

        let charsRaw = pickValue(in: container, keys: ["characters", "cast", "roles", "角色", "人物"]) as? [Any] ?? []
        let characters: [RawDramaPayload.RawCharacter] = charsRaw.compactMap { item in
            guard let c = item as? [String: Any] else { return nil }
            let name = coerceString(pickValue(in: c, keys: ["name", "character_name", "characterName", "姓名", "角色名"]))
            guard let validName = name, !validName.isEmpty else { return nil }
            return RawDramaPayload.RawCharacter(
                name: validName,
                roleSummary: coerceString(pickValue(in: c, keys: ["roleSummary", "role_summary", "role", "identity", "定位", "角色定位"])),
                appearanceTag: coerceString(pickValue(in: c, keys: ["appearanceTag", "appearance_tag", "appearance", "look", "costume", "外形", "外貌"])),
                wardrobeTag: coerceString(pickValue(in: c, keys: ["wardrobeTag", "wardrobe_tag", "wardrobe", "outfit", "服装"])),
                expressionNotes: coerceString(pickValue(in: c, keys: ["expressionNotes", "expression_notes", "expression", "神态"])),
                voice: coerceString(pickValue(in: c, keys: ["voice", "voicePreset", "voice_preset", "音色"]))
            )
        }

        let shots: [RawDramaPayload.RawShot] = shotList.compactMap { item in
            guard let s = item as? [String: Any] else { return nil }
            let beatsRaw = pickValue(in: s, keys: ["dialogueBeats", "dialogue_beats", "beats"]) as? [Any]
            let parsedBeats: [RawDramaPayload.RawDialogueBeat]? = beatsRaw?.compactMap { bi in
                guard let b = bi as? [String: Any] else { return nil }
                return RawDramaPayload.RawDialogueBeat(
                    speakerName: coerceString(pickValue(in: b, keys: ["speakerName", "speaker_name", "speaker", "character"])),
                    text: coerceString(pickValue(in: b, keys: ["text", "line", "dialogue"])),
                    emotionTone: coerceString(pickValue(in: b, keys: ["emotionTone", "emotion_tone", "emotion"])),
                    startSeconds: coerceDouble(pickValue(in: b, keys: ["startSeconds", "start_seconds", "start"])),
                    endSeconds: coerceDouble(pickValue(in: b, keys: ["endSeconds", "end_seconds", "end"])),
                    isVoiceOver: pickValue(in: b, keys: ["isVoiceOver", "is_voice_over", "voiceOver"]) as? Bool,
                    listenerNames: coerceStringArray(pickValue(in: b, keys: ["listenerNames", "listener_names", "listeners"]))
                )
            }
            return RawDramaPayload.RawShot(
                title: coerceString(pickValue(in: s, keys: ["title", "shot_title", "shotTitle", "name", "标题"])),
                storyBeatTag: coerceString(pickValue(in: s, keys: ["storyBeatTag", "story_beat_tag", "storyBeat", "beat", "节拍"])),
                sceneGroup: coerceString(pickValue(in: s, keys: ["sceneGroup", "scene_group", "location", "place", "场次", "地点"])),
                sceneSetting: coerceString(pickValue(in: s, keys: ["sceneSetting", "scene_setting", "scene", "setting", "environment", "lighting", "场景", "场景与光影"])),
                framing: coerceString(pickValue(in: s, keys: ["framing", "shotType", "shot_type", "cameraFraming", "camera_framing", "景别"])),
                cameraMovement: coerceString(pickValue(in: s, keys: ["cameraMovement", "camera_movement", "movement", "camera", "运镜"])),
                cameraPreset: coerceString(pickValue(in: s, keys: ["cameraPreset", "camera_preset", "preset"])),
                cameraBlockingNote: coerceString(pickValue(in: s, keys: ["cameraBlockingNote", "camera_blocking_note", "blocking", "站位调度"])),
                transitionToNext: coerceString(pickValue(in: s, keys: ["transitionToNext", "transition_to_next", "transition", "转场"])),
                actionBeat: coerceString(pickValue(in: s, keys: ["actionBeat", "action_beat", "action", "performance", "动作", "表演"])),
                visualPrompt: coerceString(pickValue(in: s, keys: ["visualPrompt", "visual_prompt", "prompt", "visual", "description", "画面描述", "画面提示词"])),
                characterName: coerceString(pickValue(in: s, keys: ["characterName", "character_name", "speaker", "character", "角色"])),
                appearingCharacters: coerceStringArray(pickValue(in: s, keys: ["appearingCharacters", "appearing_characters", "cast", "charactersInFrame", "出镜角色"])),
                dialogue: coerceString(pickValue(in: s, keys: ["dialogue", "line", "lines", "speech", "subtitle", "台词"])),
                dialogueBeats: (parsedBeats?.isEmpty == false) ? parsedBeats : nil,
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
            sceneLibrary: sceneLibrary.isEmpty ? nil : sceneLibrary,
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

    public static func extractJSONObject(from text: String) -> String {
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
