import Foundation

// MARK: - Wave B.1：场次级长镜头合并（10–30s 连续段 + 时间轴拆镜）

public struct WuMindSceneMergeCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let sceneGroup: String
    public let shotIDs: [UUID]
    public let shotIndices: [Int]
    public let totalDurationSeconds: Double
    public let perShotCostYuan: Double
    public let mergedCostYuan: Double
    public let savingsYuan: Double
    public let modelLongTakePassRate: Double
    public let isRecommended: Bool
    public let advisoryReason: String
}

// MARK: - Wave B.2：实拍与生成融合（V2V 表演驱动）

public enum WuMindLiveActionFusionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case costumeAndSetSwap = "换装换布景"
    case backgroundReplace = "仅替换背景"
    case vfxEnhance = "特效氛围增强"
    case stylizedTransfer = "电影画风重绘"

    public var id: String { rawValue }
}

public struct WuMindLiveActionFusionSpec: Codable, Equatable, Sendable {
    public var localVideoFileName: String
    public var mode: WuMindLiveActionFusionMode
    public var preserveOriginalAudio: Bool
    public var stylePrompt: String
    public var motionStrength: Double

    public init(
        localVideoFileName: String,
        mode: WuMindLiveActionFusionMode = .costumeAndSetSwap,
        preserveOriginalAudio: Bool = true,
        stylePrompt: String = "",
        motionStrength: Double = 0.78
    ) {
        self.localVideoFileName = localVideoFileName
        self.mode = mode
        self.preserveOriginalAudio = preserveOriginalAudio
        self.stylePrompt = stylePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        self.motionStrength = max(0.1, min(1.0, motionStrength))
    }
}

// MARK: - Wave B.3：参考视频智能拆片

public struct WuMindReferenceBeat: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startSeconds: Double
    public var endSeconds: Double
    public var framing: String
    public var cameraMotion: String
    public var pacingNote: String
    public var conflictBeat: String

    public init(
        id: UUID = UUID(),
        index: Int,
        startSeconds: Double,
        endSeconds: Double,
        framing: String = "近景",
        cameraMotion: String = "缓慢推镜",
        pacingNote: String = "",
        conflictBeat: String = ""
    ) {
        self.id = id
        self.index = index
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds + 0.5, endSeconds)
        self.framing = framing
        self.cameraMotion = cameraMotion
        self.pacingNote = pacingNote
        self.conflictBeat = conflictBeat
    }

    private enum CodingKeys: String, CodingKey {
        case id, index, startSeconds, endSeconds, framing, cameraMotion, pacingNote, conflictBeat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            index: try c.decodeIfPresent(Int.self, forKey: .index) ?? 1,
            startSeconds: try c.decodeIfPresent(Double.self, forKey: .startSeconds) ?? 0,
            endSeconds: try c.decodeIfPresent(Double.self, forKey: .endSeconds) ?? 4,
            framing: try c.decodeIfPresent(String.self, forKey: .framing) ?? "近景",
            cameraMotion: try c.decodeIfPresent(String.self, forKey: .cameraMotion) ?? "缓慢推镜",
            pacingNote: try c.decodeIfPresent(String.self, forKey: .pacingNote) ?? "",
            conflictBeat: try c.decodeIfPresent(String.self, forKey: .conflictBeat) ?? ""
        )
    }
}

public struct WuMindReferenceBreakdown: Codable, Equatable, Sendable {
    public var sourceTitle: String
    public var totalDurationSeconds: Double
    public var avgShotLength: Double
    public var pacingStyle: String
    public var beats: [WuMindReferenceBeat]

    public init(
        sourceTitle: String = "参考视频拆片",
        totalDurationSeconds: Double = 0,
        avgShotLength: Double = 0,
        pacingStyle: String = "快节奏反转",
        beats: [WuMindReferenceBeat] = []
    ) {
        self.sourceTitle = sourceTitle
        self.totalDurationSeconds = totalDurationSeconds
        self.avgShotLength = avgShotLength
        self.pacingStyle = pacingStyle
        self.beats = beats
    }
}

// MARK: - Wave B.4：多语言短剧发行

public enum WuMindDistributionLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case enUS = "en-US"
    case jaJP = "ja-JP"
    case koKR = "ko-KR"
    case esES = "es-ES"
    case thTH = "th-TH"
    case idID = "id-ID"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .enUS: return "英语 (US)"
        case .jaJP: return "日语 (JP)"
        case .koKR: return "韩语 (KR)"
        case .esES: return "西班牙语 (ES)"
        case .thTH: return "泰语 (TH)"
        case .idID: return "印尼语 (ID)"
        }
    }

    /// Approximate spoken characters/words per second for timing budget verification.
    public var unitsPerSecond: Double {
        switch self {
        case .enUS: return 13.5 // chars/sec including spaces
        case .jaJP: return 5.8
        case .koKR: return 5.4
        case .esES: return 14.2
        case .thTH: return 7.5
        case .idID: return 13.0
        }
    }
}

public struct WuMindLocalizedShotTrack: Codable, Equatable, Sendable {
    public var languageCode: String
    public var translatedDialogue: String
    public var voicePresetRaw: String
    public var localAudioFileName: String?
    public var estimatedSpeechSeconds: Double
    public var withinTimingBudget: Bool

    public init(
        languageCode: String,
        translatedDialogue: String,
        voicePresetRaw: String,
        localAudioFileName: String? = nil,
        estimatedSpeechSeconds: Double,
        withinTimingBudget: Bool
    ) {
        self.languageCode = languageCode
        self.translatedDialogue = translatedDialogue
        self.voicePresetRaw = voicePresetRaw
        self.localAudioFileName = localAudioFileName
        self.estimatedSpeechSeconds = estimatedSpeechSeconds
        self.withinTimingBudget = withinTimingBudget
    }
}

// MARK: - Wave B.5：自动宣发制作包

public enum WuMindPromoCutKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case trailer15s = "15s爆款预告"
    case highlight30s = "30s剧情精华"
    case characterSpotlight = "角色高光剪"

    public var id: String { rawValue }

    public var targetSeconds: Double {
        switch self {
        case .trailer15s: return 15.0
        case .highlight30s: return 30.0
        case .characterSpotlight: return 18.0
        }
    }
}

public struct WuMindPromoPlan: Equatable, Sendable {
    public let cutKind: WuMindPromoCutKind
    public let selectedShotIDs: [UUID]
    public let targetDurationSeconds: Double
    public let hookHeadline: String
    public let subHeadline: String
    public let posterTagline: String
    public let platformSpecs: [String]
}

// MARK: - Wave B.6：视频内精确局部编辑（In-Video Region Mask）

public struct WuMindVideoRegionEditSpec: Codable, Equatable, Sendable {
    public var targetLabel: String
    public var normX: Double
    public var normY: Double
    public var normWidth: Double
    public var normHeight: Double
    public var startSeconds: Double
    public var endSeconds: Double
    public var editInstruction: String
    public var preserveBackground: Bool

    public init(
        targetLabel: String = "人物面部/表情",
        normX: Double = 0.25,
        normY: Double = 0.15,
        normWidth: Double = 0.50,
        normHeight: Double = 0.35,
        startSeconds: Double = 0.0,
        endSeconds: Double = 5.0,
        editInstruction: String = "",
        preserveBackground: Bool = true
    ) {
        self.targetLabel = targetLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.normX = max(0.0, min(0.95, normX))
        self.normY = max(0.0, min(0.95, normY))
        self.normWidth = max(0.05, min(1.0 - self.normX, normWidth))
        self.normHeight = max(0.05, min(1.0 - self.normY, normHeight))
        self.startSeconds = max(0.0, startSeconds)
        self.endSeconds = max(self.startSeconds + 0.5, endSeconds)
        self.editInstruction = editInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preserveBackground = preserveBackground
    }
}

public struct WuMindCapabilityValidationResult: Equatable, Sendable {
    public let supported: Bool
    public let reason: String?
    public let alternativeHint: String?
}

// MARK: - Wave B 引擎核心实现

public enum WuMindWaveBProduction {

    // MARK: 1. 场次级长镜头合并与拆镜

    public static func analyzeSceneMergeCandidates(
        project: WuMindShortDramaProject,
        modelLongTakePassRate: Double = 0.72,
        yuanPerSecond: Double = 0.85,
        allowedDurations: [Int] = [5, 10]
    ) -> [WuMindSceneMergeCandidate] {
        var candidates: [WuMindSceneMergeCandidate] = []
        let shots = project.shots
        guard shots.count >= 2 else { return [] }

        var start = 0
        while start < shots.count {
            let group = WuMindShortDramaEngine.normalizedSceneGroup(for: shots[start])
            var end = start
            var sumDur = shots[start].durationSeconds
            while end + 1 < shots.count {
                let nextGroup = WuMindShortDramaEngine.normalizedSceneGroup(for: shots[end + 1])
                if nextGroup == group && sumDur + shots[end + 1].durationSeconds <= 30.0 {
                    end += 1
                    sumDur += shots[end].durationSeconds
                } else {
                    break
                }
            }
            if end > start && sumDur >= 10.0 {
                let slice = Array(shots[start...end])
                let perShotBilled = slice.reduce(0.0) { acc, s in
                    acc + Double(WuMindShortDramaEngine.recommendedGenerationDuration(for: s, allowedDurations: allowedDurations))
                }
                let perShotCost = perShotBilled * yuanPerSecond
                let mergedCost = sumDur * yuanPerSecond
                let savings = max(0, perShotCost - mergedCost)
                let recommended = modelLongTakePassRate >= 0.65 && sumDur <= 22.0
                let advisory: String = {
                    if modelLongTakePassRate < 0.65 {
                        return "该模型长镜实测合格率偏低(\(Int((modelLongTakePassRate * 100).rounded()))%)，长段重拍成本高，建议保持逐镜拍摄。"
                    }
                    if sumDur > 22.0 {
                        return "连续时长 \(Int(sumDur.rounded()))s 偏长，建议控制在 10–20s 以内以降低漂移风险。"
                    }
                    return "同场「\(group)」连续 \(slice.count) 镜共 \(Int(sumDur.rounded()))s，合并可省约 ¥\(String(format: "%.2f", savings)) 并显著降低变脸与跳场。"
                }()
                candidates.append(WuMindSceneMergeCandidate(
                    id: "\(group)-\(start)-\(end)",
                    sceneGroup: group,
                    shotIDs: slice.map(\.id),
                    shotIndices: Array(start...end),
                    totalDurationSeconds: sumDur,
                    perShotCostYuan: perShotCost,
                    mergedCostYuan: mergedCost,
                    savingsYuan: savings,
                    modelLongTakePassRate: modelLongTakePassRate,
                    isRecommended: recommended,
                    advisoryReason: advisory
                ))
            }
            start = end + 1
        }
        return candidates
    }

    public static func splitLongTakeAcrossShots(
        project: WuMindShortDramaProject,
        shotIDs: [UUID],
        takeFileName: String,
        totalClipDuration: Double,
        modelID: String,
        costYuan: Double
    ) -> WuMindShortDramaProject {
        var next = project
        let indices = shotIDs.compactMap { id in next.shots.firstIndex(where: { $0.id == id }) }
        guard !indices.isEmpty else { return next }
        let requestedSum = max(1.0, indices.reduce(0.0) { $0 + next.shots[$1].durationSeconds })
        let safeTotal = max(Double(indices.count), totalClipDuration)
        let mergeGroupID = "SCENE-LT-\(UUID().uuidString.prefix(8))"
        let perShotCost = costYuan / Double(indices.count)
        var cursor = 0.0

        for (offset, shotIdx) in indices.enumerated() {
            let ratio = next.shots[shotIdx].durationSeconds / requestedSum
            let segDur = (offset == indices.count - 1) ? max(1.0, safeTotal - cursor) : max(1.0, safeTotal * ratio)
            let take = WuMindShotTake(
                takeNumber: next.shots[shotIdx].takes.count + 1,
                engine: .seedance,
                modelID: modelID,
                promptUsed: "场次级长镜头拆镜",
                revisionNote: String(format: "场次长镜 %.1f-%.1fs", cursor, cursor + segDur),
                videoFilename: takeFileName,
                durationSeconds: safeTotal,
                estimatedCostYuan: perShotCost,
                usedReferenceImage: false,
                billedSeconds: Int((safeTotal / Double(indices.count)).rounded()),
                actualCostYuan: perShotCost
            )
            next.shots[shotIdx].takes.append(take)
            next.shots[shotIdx].activeTakeID = take.id
            next.shots[shotIdx].userDidCustomTrim = true
            next.shots[shotIdx].trimStartSeconds = cursor
            next.shots[shotIdx].trimEndSeconds = min(safeTotal, cursor + segDur)
            next.shots[shotIdx].mergedSceneGroupID = mergeGroupID
            cursor += segDur
        }
        next.updatedAt = Date()
        return next
    }

    // MARK: 2. 实拍与生成融合（V2V）

    public static func validateV2VSupport(
        modelID: String,
        klingOfficialDirect: Bool
    ) -> WuMindCapabilityValidationResult {
        let lower = modelID.lowercased()
        if lower.contains("kling") {
            return WuMindCapabilityValidationResult(supported: true, reason: nil, alternativeHint: nil)
        }
        if klingOfficialDirect {
            return WuMindCapabilityValidationResult(
                supported: false,
                reason: "当前模型「\(modelID)」不支持实拍 V2V 表演驱动。",
                alternativeHint: "已开通可灵官方直连，请切换为 kling-v3-omni 或 kling-video-o1。"
            )
        }
        return WuMindCapabilityValidationResult(
            supported: false,
            reason: "当前模型「\(modelID)」不支持实拍 V2V 视频驱动。",
            alternativeHint: "请切换可灵系列模型或在后台开通可灵官方直连。"
        )
    }

    public static func buildLiveActionFusionPrompt(
        spec: WuMindLiveActionFusionSpec,
        shot: WuMindDramaShot,
        project: WuMindShortDramaProject
    ) -> String {
        let modeDirective: String = {
            switch spec.mode {
            case .costumeAndSetSwap: return "严格保留原实拍视频中演员的真实动作轨迹、微表情、眼神与口型节奏，仅将服装、发型与周围布景替换为目标剧作设定。"
            case .backgroundReplace: return "严格保留原视频演员本人形象、服装与表演，仅将背景环境替换为目标电影级场景并匹配自然光影。"
            case .vfxEnhance: return "保留原视频人物与空间构图，叠加电影级粒子、光效、烟雾或法术氛围。"
            case .stylizedTransfer: return "保留原视频动作与运镜节奏，整体统一转换为目标影视画风与色调。"
            }
        }()
        let style = spec.stylePrompt.isEmpty ? project.visualStyleAnchor : spec.stylePrompt
        return "【实拍V2V融合·\(spec.mode.rawValue)】\(modeDirective) 动作保持权重：\(String(format: "%.2f", spec.motionStrength))。场景：\(shot.sceneSetting)。画风：\(style)。"
    }

    // MARK: 3. 参考视频智能拆片

    public static func referenceDeconstructSystemPrompt(
        originalPremise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int
    ) -> String {
        return """
        你是专业影视剪辑拉片导演。请根据提供的参考视频抽帧画面（与转写信息），拆解其镜头节奏、景别变化、运镜与戏剧冲突点，严禁抄袭具体角色名或台词，仅提取可复用的叙事节奏结构。
        请严格输出 JSON（不要 markdown 代码块或额外解释）：
        {
          "sourceTitle": "参考片段节奏分析",
          "totalDurationSeconds": \(targetDurationSeconds),
          "avgShotLength": 5.0,
          "pacingStyle": "快节奏强反转",
          "beats": [
            { "index": 1, "startSeconds": 0, "endSeconds": 4, "framing": "特写", "cameraMotion": "急推", "pacingNote": "开场黄金钩子", "conflictBeat": "突发危机" }
          ]
        }
        参考原创题材方向：\(genre.rawValue)，原创梗概：\(originalPremise)。
        """
    }

    public static func parseReferenceBreakdown(from rawText: String) -> WuMindReferenceBreakdown? {
        let jsonStr = WuMindShortDramaEngine.extractJSONObject(from: rawText)
        guard !jsonStr.isEmpty,
              let data = jsonStr.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(WuMindReferenceBreakdown.self, from: data),
              !decoded.beats.isEmpty else {
            return nil
        }
        return decoded
    }

    public static func convertBreakdownToOriginalStoryboardPrompt(
        breakdown: WuMindReferenceBreakdown,
        originalPremise: String,
        genre: WuMindDramaGenre
    ) -> String {
        let rhythm = breakdown.beats.map { b in
            "第\(b.index)拍(\(Int(b.startSeconds))-\(Int(b.endSeconds))s)：\(b.framing)/\(b.cameraMotion)，节奏=\(b.pacingNote)，冲突=\(b.conflictBeat)"
        }.joined(separator: "；")
        return "严格借鉴以下原创影视节奏骨架（严禁照搬任何原作人物与台词）：\(rhythm)。请为原创\(genre.rawValue)短剧「\(originalPremise)」创作完整分镜剧本。"
    }

    // MARK: 4. 多语言短剧发行

    public static func multilingualTranslationSystemPrompt(
        project: WuMindShortDramaProject,
        language: WuMindDistributionLanguage
    ) -> String {
        let lines = project.shots.enumerated().map { idx, shot in
            let speaker = project.character(for: shot)?.name ?? "旁白"
            return "- 镜\(idx + 1)（目标时长 \(Int(shot.durationSeconds.rounded()))s，角色「\(speaker)」，情绪「\(shot.emotionTone)」）：\"\(shot.dialogue)\""
        }.joined(separator: "\n")
        return """
        你是专业微短剧出海本地化译制导演。请将下列中文对白精准翻译为自然地道的\(language.displayName)，保留人物情绪张力并严格适配每镜时长（禁止冗长超速）。
        仅输出严格 JSON：
        {
          "items": [
            { "shotIndex": 1, "translated": "..." }
          ]
        }
        对白清单：
        \(lines)
        """
    }

    public static func parseLocalizedDialogues(
        from rawText: String,
        project: WuMindShortDramaProject,
        language: WuMindDistributionLanguage
    ) -> [UUID: WuMindLocalizedShotTrack] {
        struct Item: Decodable {
            let shotIndex: Int
            let translated: String
        }
        struct Payload: Decodable {
            let items: [Item]
        }
        let jsonStr = WuMindShortDramaEngine.extractJSONObject(from: rawText)
        guard !jsonStr.isEmpty,
              let data = jsonStr.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return [:]
        }
        var out: [UUID: WuMindLocalizedShotTrack] = [:]
        for item in payload.items {
            let idx = item.shotIndex - 1
            guard project.shots.indices.contains(idx) else { continue }
            let shot = project.shots[idx]
            let clean = item.translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let est = Double(clean.count) / language.unitsPerSecond
            let voice = project.character(for: shot)?.voicePreset.rawValue ?? WuMindDramaVoicePreset.warmFemale.rawValue
            out[shot.id] = WuMindLocalizedShotTrack(
                languageCode: language.rawValue,
                translatedDialogue: clean,
                voicePresetRaw: voice,
                localAudioFileName: nil,
                estimatedSpeechSeconds: est,
                withinTimingBudget: est <= shot.durationSeconds + 0.6
            )
        }
        return out
    }

    // MARK: 5. 自动宣发制作包

    public static func buildPromoPlan(
        project: WuMindShortDramaProject,
        cutKind: WuMindPromoCutKind,
        focusActorName: String? = nil
    ) -> WuMindPromoPlan {
        let target = cutKind.targetSeconds
        let focus = focusActorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let scored: [(idx: Int, shot: WuMindDramaShot, score: Double)] = project.shots.enumerated().map { idx, shot in
            var s = 1.0
            if shot.isRendered { s += 5.0 }
            if shot.qaReport?.status == .passed { s += 4.0 }
            if shot.storyBeatTag.contains("钩子") || shot.storyBeatTag.contains("高潮") || shot.storyBeatTag.contains("反转") {
                s += 3.5
            }
            if !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s += 1.5 }
            if cutKind == .characterSpotlight && !focus.isEmpty {
                let cast = WuMindShortDramaEngine.appearingCharacters(in: shot, project: project).map(\.name)
                if cast.contains(focus) { s += 6.0 }
            }
            if idx == 0 { s += 2.0 }
            return (idx, shot, s)
        }

        let sortedByScore = scored.sorted { $0.score > $1.score }
        var pickedIndices: [Int] = []
        var accDuration = 0.0
        for item in sortedByScore {
            let clipDur = min(6.0, item.shot.effectiveExportDuration)
            if accDuration + clipDur > target + 2.5 && !pickedIndices.isEmpty {
                continue
            }
            pickedIndices.append(item.idx)
            accDuration += clipDur
            if accDuration >= target - 1.5 { break }
        }
        // Keep chronological order for narrative clarity in trailers
        pickedIndices.sort()
        let selectedIDs = pickedIndices.map { project.shots[$0].id }
        let hook = project.shots.first?.dialogue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let headline = hook.isEmpty ? "《\(project.seriesTitle)》高能预告" : String(hook.prefix(18))

        return WuMindPromoPlan(
            cutKind: cutKind,
            selectedShotIDs: selectedIDs,
            targetDurationSeconds: accDuration,
            hookHeadline: headline,
            subHeadline: "第 \(project.episodeNumber) 集 · \(project.genre.rawValue)高能反转",
            posterTagline: project.episodeSynopsis.isEmpty ? project.premise : String(project.episodeSynopsis.prefix(38)),
            platformSpecs: [
                "抖音 / 视频号竖版 9:16 (1080x1920)",
                "小红书封面 3:4 (1080x1440)",
                "YouTube Shorts / TikTok 9:16"
            ]
        )
    }

    // MARK: 6. 视频内精确局部编辑（In-Video Region Mask）

    public static func validateRegionEditSupport(
        modelID: String,
        klingOfficialDirect: Bool
    ) -> WuMindCapabilityValidationResult {
        if klingOfficialDirect && modelID.lowercased().contains("kling") {
            return WuMindCapabilityValidationResult(supported: true, reason: nil, alternativeHint: nil)
        }
        return WuMindCapabilityValidationResult(
            supported: false,
            reason: "当前模型/通道未实测支持视频内框选局部编辑（仅可灵官方直连支持掩码控制）。",
            alternativeHint: "建议在「管理后台 → 官方直连 API」配置可灵密钥，或使用「仅修配音/字幕 / 局部重拍」降低成本。"
        )
    }
}
