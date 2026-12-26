import Foundation

// MARK: - 1. 虚拟摄影棚（2.5D 舞台调度 + 180° 轴线防跳轴）

public enum WuMindStageHeightTier: String, CaseIterable, Codable, Identifiable, Sendable {
    case seated = "落座"
    case standing = "站立"
    case elevated = "高台"

    public var id: String { rawValue }
}

public struct WuMindStageActorPlacement: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var actorName: String
    /// Normalized room coordinates in 0...1 (x: left->right, y: back->front)
    public var x: Double
    public var y: Double
    /// Facing direction in degrees (0 = right/+x, 90 = front/+y, 180 = left/-x, 270 = back/-y)
    public var facingDegrees: Double
    public var heightTier: WuMindStageHeightTier

    public init(
        id: UUID = UUID(),
        actorName: String,
        x: Double = 0.5,
        y: Double = 0.5,
        facingDegrees: Double = 90,
        heightTier: WuMindStageHeightTier = .standing
    ) {
        self.id = id
        self.actorName = actorName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.x = max(0.05, min(0.95, x))
        self.y = max(0.05, min(0.95, y))
        self.facingDegrees = facingDegrees.truncatingRemainder(dividingBy: 360)
        self.heightTier = heightTier
    }
}

public struct WuMindStageProp: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var x: Double
    public var y: Double
    public var holderActorName: String?

    public init(
        id: UUID = UUID(),
        name: String,
        x: Double = 0.5,
        y: Double = 0.45,
        holderActorName: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.x = max(0.05, min(0.95, x))
        self.y = max(0.05, min(0.95, y))
        let clean = holderActorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.holderActorName = clean.isEmpty ? nil : clean
    }
}

public enum WuMindCameraAnglePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case eyeLevel = "平视"
    case lowAngle = "仰拍"
    case highAngle = "俯拍"
    case overShoulder = "过肩"
    case twoShot = "双人"
    case birdsEye = "鸟瞰"

    public var id: String { rawValue }

    public var promptTag: String {
        switch self {
        case .eyeLevel: return "平视机位（自然亲切）"
        case .lowAngle: return "低角度仰拍（气场压迫感）"
        case .highAngle: return "高角度俯拍（孤独弱势感）"
        case .overShoulder: return "过肩正反打（前景虚化肩背）"
        case .twoShot: return "双人关系全景/中景（站位清晰）"
        case .birdsEye: return "高空鸟瞰俯视（交代全局空间）"
        }
    }
}

public struct WuMindStageCameraRig: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var x: Double
    public var y: Double
    public var lookAtX: Double
    public var lookAtY: Double
    public var lensMM: Int
    public var anglePreset: WuMindCameraAnglePreset

    public init(
        id: UUID = UUID(),
        label: String = "主机位A",
        x: Double = 0.5,
        y: Double = 0.90,
        lookAtX: Double = 0.5,
        lookAtY: Double = 0.35,
        lensMM: Int = 50,
        anglePreset: WuMindCameraAnglePreset = .eyeLevel
    ) {
        self.id = id
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.x = max(0.02, min(0.98, x))
        self.y = max(0.02, min(0.98, y))
        self.lookAtX = max(0.05, min(0.95, lookAtX))
        self.lookAtY = max(0.05, min(0.95, lookAtY))
        self.lensMM = max(16, min(135, lensMM))
        self.anglePreset = anglePreset
    }
}

public struct WuMindSceneStageMap: Codable, Equatable, Sendable {
    public var actors: [WuMindStageActorPlacement]
    public var props: [WuMindStageProp]
    public var cameraRigs: [WuMindStageCameraRig]
    /// Key light direction in degrees (0 = right, 90 = front, 180 = left, 270 = back)
    public var keyLightDegrees: Double
    public var lightingMood: String

    public init(
        actors: [WuMindStageActorPlacement] = [],
        props: [WuMindStageProp] = [],
        cameraRigs: [WuMindStageCameraRig] = [],
        keyLightDegrees: Double = 45,
        lightingMood: String = "电影感侧逆光"
    ) {
        self.actors = actors
        self.props = props
        self.cameraRigs = cameraRigs
        self.keyLightDegrees = keyLightDegrees.truncatingRemainder(dividingBy: 360)
        self.lightingMood = lightingMood
    }
}

public struct WuMindAxisAuditResult: Equatable, Sendable {
    public let didCross180Axis: Bool
    public let warning: String?
    public let suggestedMirroredX: Double?
    public let suggestedMirroredY: Double?

    public init(
        didCross180Axis: Bool,
        warning: String? = nil,
        suggestedMirroredX: Double? = nil,
        suggestedMirroredY: Double? = nil
    ) {
        self.didCross180Axis = didCross180Axis
        self.warning = warning
        self.suggestedMirroredX = suggestedMirroredX
        self.suggestedMirroredY = suggestedMirroredY
    }
}

// MARK: - 2. 人物表演控制器（分角色表演节拍轨）

public enum WuMindFacialExpression: String, CaseIterable, Codable, Identifiable, Sendable {
    case neutral = "平静"
    case shocked = "震惊"
    case evasive = "闪躲"
    case smirk = "冷笑"
    case furious = "暴怒"
    case tearful = "含泪"
    case composed = "沉着"
    case pleading = "辩解"

    public var id: String { rawValue }
}

public enum WuMindGazeDirection: String, CaseIterable, Codable, Identifiable, Sendable {
    case atSpeaker = "注视说话人"
    case cameraLeft = "看向画左"
    case cameraRight = "看向画右"
    case downward = "低垂避视"
    case evasiveSide = "眼神闪躲"
    case directLens = "直视镜头"

    public var id: String { rawValue }
}

public enum WuMindBodyPosture: String, CaseIterable, Codable, Identifiable, Sendable {
    case upright = "挺立"
    case leaningForward = "前倾"
    case steppingBack = "后退"
    case kneeling = "下跪"
    case turningAway = "背身"
    case pointing = "抬手直指"
    case handsClasped = "抱拳拱手"

    public var id: String { rawValue }
}

public struct WuMindPerformanceCue: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var actorName: String
    public var startSeconds: Double
    public var endSeconds: Double
    public var expression: WuMindFacialExpression
    public var gaze: WuMindGazeDirection
    public var posture: WuMindBodyPosture
    public var actionNote: String
    public var isSpeaking: Bool

    public init(
        id: UUID = UUID(),
        actorName: String,
        startSeconds: Double = 0.0,
        endSeconds: Double = 3.0,
        expression: WuMindFacialExpression = .neutral,
        gaze: WuMindGazeDirection = .atSpeaker,
        posture: WuMindBodyPosture = .upright,
        actionNote: String = "",
        isSpeaking: Bool = false
    ) {
        self.id = id
        self.actorName = actorName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.startSeconds = max(0.0, startSeconds)
        self.endSeconds = max(self.startSeconds + 0.5, endSeconds)
        self.expression = expression
        self.gaze = gaze
        self.posture = posture
        self.actionNote = actionNote.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isSpeaking = isSpeaking
    }
}

// MARK: - 3. 剧情状态追踪系统（连续剧 Story Bible 账本）

public enum WuMindCharacterLifeStatus: String, CaseIterable, Codable, Identifiable, Sendable {
    case alive = "存活"
    case injured = "受伤"
    case imprisoned = "关押"
    case dead = "已故"
    case missing = "失踪"

    public var id: String { rawValue }
}

public struct WuMindCharacterLoreState: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var actorName: String
    public var status: WuMindCharacterLifeStatus
    public var location: String
    public var relationshipsSummary: String
    public var knownFacts: [String]
    public var hiddenSecrets: [String]

    public init(
        id: UUID = UUID(),
        actorName: String,
        status: WuMindCharacterLifeStatus = .alive,
        location: String = "",
        relationshipsSummary: String = "",
        knownFacts: [String] = [],
        hiddenSecrets: [String] = []
    ) {
        self.id = id
        self.actorName = actorName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.status = status
        self.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        self.relationshipsSummary = relationshipsSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.knownFacts = knownFacts
        self.hiddenSecrets = hiddenSecrets
    }
}

public struct WuMindPlotPropOwnership: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var propName: String
    public var ownerActorName: String
    public var conditionNote: String

    public init(
        id: UUID = UUID(),
        propName: String,
        ownerActorName: String,
        conditionNote: String = "完好"
    ) {
        self.id = id
        self.propName = propName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.ownerActorName = ownerActorName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conditionNote = conditionNote.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct WuMindStoryForeshadow: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var introducedEpisode: Int
    public var isResolved: Bool
    public var note: String

    public init(
        id: UUID = UUID(),
        title: String,
        introducedEpisode: Int = 1,
        isResolved: Bool = false,
        note: String = ""
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.introducedEpisode = max(1, introducedEpisode)
        self.isResolved = isResolved
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct WuMindStoryBible: Codable, Equatable, Sendable {
    public var seriesTitle: String
    public var timelineSummary: String
    public var characters: [WuMindCharacterLoreState]
    public var props: [WuMindPlotPropOwnership]
    public var foreshadows: [WuMindStoryForeshadow]
    public var episodeSummaries: [String]

    public init(
        seriesTitle: String = "",
        timelineSummary: String = "",
        characters: [WuMindCharacterLoreState] = [],
        props: [WuMindPlotPropOwnership] = [],
        foreshadows: [WuMindStoryForeshadow] = [],
        episodeSummaries: [String] = []
    ) {
        self.seriesTitle = seriesTitle
        self.timelineSummary = timelineSummary
        self.characters = characters
        self.props = props
        self.foreshadows = foreshadows
        self.episodeSummaries = episodeSummaries
    }
}

public enum WuMindLoreConflictSeverity: String, Codable, Equatable, Sendable {
    case error
    case warning
}

public struct WuMindLoreConflict: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let severity: WuMindLoreConflictSeverity
    public let shotIndex: Int?
    public let title: String
    public let detail: String
    public let suggestion: String

    public init(
        id: UUID = UUID(),
        severity: WuMindLoreConflictSeverity,
        shotIndex: Int? = nil,
        title: String,
        detail: String,
        suggestion: String
    ) {
        self.id = id
        self.severity = severity
        self.shotIndex = shotIndex
        self.title = title
        self.detail = detail
        self.suggestion = suggestion
    }
}

// MARK: - 4. 成本感知智能导演 + 每秒合格成片成本排行榜 + 跨模型指令编译器

public enum WuMindSceneCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case periodCostume = "古装权谋"
    case multiDialogue = "多人对白"
    case actionMotion = "动作冲突"
    case emotionalCloseup = "情绪特写"
    case romance = "情感甜宠"
    case establishing = "环境空镜"

    public var id: String { rawValue }
}

public struct WuMindModelQualityRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(modelID)|\(sceneCategory.rawValue)" }
    public var modelID: String
    public var sceneCategory: WuMindSceneCategory
    public var attempts: Int
    public var passedCount: Int
    public var averageQAScore: Double
    public var rawYuanPerSecond: Double

    public init(
        modelID: String,
        sceneCategory: WuMindSceneCategory,
        attempts: Int = 0,
        passedCount: Int = 0,
        averageQAScore: Double = 0.80,
        rawYuanPerSecond: Double = 0.85
    ) {
        self.modelID = modelID
        self.sceneCategory = sceneCategory
        self.attempts = max(0, attempts)
        self.passedCount = max(0, min(self.attempts, passedCount))
        self.averageQAScore = max(0.0, min(1.0, averageQAScore))
        self.rawYuanPerSecond = max(0.05, rawYuanPerSecond)
    }

    /// Bayesian smoothed pass rate so small samples don't wildly dominate routing.
    public var effectivePassRate: Double {
        let rate = (Double(passedCount) + 1.5) / (Double(attempts) + 2.0)
        return max(0.25, min(1.0, rate))
    }

    /// True qualified cost per second = billed price / effective pass rate.
    public var effectiveQualifiedYuanPerSecond: Double {
        rawYuanPerSecond / effectivePassRate
    }
}

public struct WuMindCandidateVideoModelSpec: Equatable, Sendable {
    public let modelID: String
    public let displayName: String
    public let yuanPerSecondByRes: [WuMindDramaResolution: Double]
    public let allowedDurations: [Int]
    public let supportsNativeAudio: Bool
    public let supportsInputReference: Bool
    public let supportsV2V: Bool
    public let supportsRegionMaskEdit: Bool

    public init(
        modelID: String,
        displayName: String,
        yuanPerSecondByRes: [WuMindDramaResolution: Double],
        allowedDurations: [Int] = [5, 6, 8, 10],
        supportsNativeAudio: Bool = true,
        supportsInputReference: Bool = true,
        supportsV2V: Bool = false,
        supportsRegionMaskEdit: Bool = false
    ) {
        self.modelID = modelID
        self.displayName = displayName
        self.yuanPerSecondByRes = yuanPerSecondByRes
        self.allowedDurations = allowedDurations.isEmpty ? [5, 6, 8, 10] : allowedDurations.sorted()
        self.supportsNativeAudio = supportsNativeAudio
        self.supportsInputReference = supportsInputReference
        self.supportsV2V = supportsV2V
        self.supportsRegionMaskEdit = supportsRegionMaskEdit
    }

    public func pricePerSecond(for resolution: WuMindDramaResolution) -> Double {
        if let exact = yuanPerSecondByRes[resolution] { return exact }
        if let hd = yuanPerSecondByRes[.hd720] { return hd }
        return yuanPerSecondByRes.values.first ?? 0.9
    }
}

public struct WuMindShotRoutingDecision: Identifiable, Equatable, Sendable {
    public var id: UUID { shotID }
    public let shotID: UUID
    public let sceneCategory: WuMindSceneCategory
    public let recommendedModelID: String
    public let recommendedResolution: WuMindDramaResolution
    public let recommendedDurationSeconds: Int
    public let rawEstimatedYuan: Double
    public let effectiveQualifiedYuan: Double
    public let rationale: String
}

public struct WuMindCompiledModelInstruction: Equatable, Sendable {
    public let modelID: String
    public let providerFamily: String
    public let compiledPrompt: String
    public let validatedDurationSeconds: Int
    public let validatedMaxRefs: Int
    public let supportsNativeAudio: Bool
    public let supportsV2V: Bool
    public let supportsRegionMaskEdit: Bool
    public let warnings: [String]
    public let blockingErrors: [String]

    public var isReadyToSubmit: Bool { blockingErrors.isEmpty }
}

// MARK: - 5. 非破坏性工程 + 变更影响图 + 分级局部修复

public enum WuMindRepairLevel: String, CaseIterable, Codable, Identifiable, Sendable {
    case subtitleOnly = "仅修字幕"
    case audioAndLipSync = "修配音/口型"
    case colorGradeOnly = "后期调色"
    case localVideoEdit = "局部重绘"
    case fullShotReshoot = "整镜重拍"

    public var id: String { rawValue }
}

public struct WuMindChangeImpactItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let scope: String
    public let description: String
    public let repairLevel: WuMindRepairLevel
    public let estimatedCostYuan: Double

    public init(
        id: UUID = UUID(),
        scope: String,
        description: String,
        repairLevel: WuMindRepairLevel,
        estimatedCostYuan: Double
    ) {
        self.id = id
        self.scope = scope
        self.description = description
        self.repairLevel = repairLevel
        self.estimatedCostYuan = max(0.0, estimatedCostYuan)
    }
}

public struct WuMindRepairComparison: Equatable, Sendable {
    public let recommendedLevel: WuMindRepairLevel
    public let localRepairCostYuan: Double
    public let fullReshootCostYuan: Double
    public let savingsYuan: Double
    public let impacts: [WuMindChangeImpactItem]
    public let summary: String
}

public struct WuMindProjectSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var label: String
    public var projectJSONData: Data

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        label: String,
        projectJSONData: Data
    ) {
        self.id = id
        self.createdAt = createdAt
        self.label = label
        self.projectJSONData = projectJSONData
    }
}

// MARK: - 6. 多风格剪辑 + 影视后期统一 + 自然语言导演台 + 素材检索

public enum WuMindDirectorCutStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case original = "原版节奏"
    case suspenseSlow = "悬疑慢燃"
    case fastHook = "爽剧快切"
    case sweetRomance = "甜宠情绪"

    public var id: String { rawValue }

    public var description: String {
        switch self {
        case .original: return "保留分镜默认时长与智能转场"
        case .suspenseSlow: return "保留呼吸停顿与情绪特写，配合暗黑悬疑叠化"
        case .fastHook: return "收紧首尾空白，加速正反打硬切提高完播"
        case .sweetRomance: return "柔和慢推与柔焦叠化，搭配浪漫配乐"
        }
    }
}

public enum WuMindPostGradePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case cinemaNeutral = "原片直出"
    case palaceGoldTeal = "古装金青"
    case noirSuspense = "冷峻悬疑"
    case warmRomance = "暖金甜宠"
    case crispModern = "清爽都市"

    public var id: String { rawValue }

    public var contrast: Float {
        switch self {
        case .cinemaNeutral: return 1.0
        case .palaceGoldTeal: return 1.08
        case .noirSuspense: return 1.14
        case .warmRomance: return 1.03
        case .crispModern: return 1.06
        }
    }

    public var saturation: Float {
        switch self {
        case .cinemaNeutral: return 1.0
        case .palaceGoldTeal: return 1.06
        case .noirSuspense: return 0.78
        case .warmRomance: return 1.10
        case .crispModern: return 1.04
        }
    }

    public var brightness: Float {
        switch self {
        case .cinemaNeutral: return 0.0
        case .palaceGoldTeal: return -0.02
        case .noirSuspense: return -0.05
        case .warmRomance: return 0.03
        case .crispModern: return 0.02
        }
    }

    /// Target color temperature in Kelvin for CITemperatureAndTint (6500 = neutral).
    public var temperatureKelvin: Float {
        switch self {
        case .cinemaNeutral: return 6500
        case .palaceGoldTeal: return 7100
        case .noirSuspense: return 5400
        case .warmRomance: return 7600
        case .crispModern: return 6300
        }
    }

    public var sharpness: Float {
        switch self {
        case .cinemaNeutral: return 0.0
        case .palaceGoldTeal: return 0.35
        case .noirSuspense: return 0.45
        case .warmRomance: return 0.15
        case .crispModern: return 0.40
        }
    }

    public var targetLoudnessLUFS: Double { -14.0 }
}

public enum WuMindNLDirectorAction: Equatable, Sendable {
    case extendShot(shotIndex: Int, deltaSeconds: Double)
    case trimShot(shotIndex: Int, newTrimStart: Double?, newTrimEnd: Double?)
    case updateDialogue(shotIndex: Int, newDialogue: String)
    case swapShots(indexA: Int, indexB: Int)
    case switchCutStyle(style: WuMindDirectorCutStyle)
    case switchPostGrade(preset: WuMindPostGradePreset)
    case flagShotForReshoot(shotIndex: Int, note: String)
}

public struct WuMindNLDirectorCommandPlan: Equatable, Sendable {
    public let originalInstruction: String
    public let summary: String
    public let repairLevel: WuMindRepairLevel
    public let estimatedCostYuan: Double
    public let actions: [WuMindNLDirectorAction]
    public let affectedShotIndices: [Int]
}

public struct WuMindAssetSearchHit: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let projectID: UUID
    public let projectTitle: String
    public let episodeNumber: Int
    public let shotID: UUID
    public let shotIndex: Int
    public let shotTitle: String
    public let dialogue: String
    public let durationSeconds: Double
    public let score: Int
    public let matchedReasons: [String]
    public let takeFileName: String?

    public init(
        id: UUID = UUID(),
        projectID: UUID,
        projectTitle: String,
        episodeNumber: Int,
        shotID: UUID,
        shotIndex: Int,
        shotTitle: String,
        dialogue: String,
        durationSeconds: Double,
        score: Int,
        matchedReasons: [String],
        takeFileName: String?
    ) {
        self.id = id
        self.projectID = projectID
        self.projectTitle = projectTitle
        self.episodeNumber = episodeNumber
        self.shotID = shotID
        self.shotIndex = shotIndex
        self.shotTitle = shotTitle
        self.dialogue = dialogue
        self.durationSeconds = durationSeconds
        self.score = score
        self.matchedReasons = matchedReasons
        self.takeFileName = takeFileName
    }
}

// MARK: - 智能制片引擎核心算法

public enum WuMindProductionIntelligence {

    // MARK: 1. 虚拟摄影棚 & 180° 轴线防跳轴

    /// Detects whether moving from `previousRig` to `currentRig` crosses the 180-degree line of action
    /// established by the two primary actors on `stageMap`.
    public static func audit180DegreeAxis(
        previousRig: WuMindStageCameraRig,
        currentRig: WuMindStageCameraRig,
        stageMap: WuMindSceneStageMap
    ) -> WuMindAxisAuditResult {
        guard stageMap.actors.count >= 2 else {
            return WuMindAxisAuditResult(didCross180Axis: false)
        }
        let a = stageMap.actors[0]
        let b = stageMap.actors[1]
        let vx = b.x - a.x
        let vy = b.y - a.y
        let lenSq = vx * vx + vy * vy
        guard lenSq > 0.0004 else {
            return WuMindAxisAuditResult(didCross180Axis: false)
        }

        let crossPrev = vx * (previousRig.y - a.y) - vy * (previousRig.x - a.x)
        let crossCurr = vx * (currentRig.y - a.y) - vy * (currentRig.x - a.x)
        let didCross = (crossPrev * crossCurr) < -0.0001
        guard didCross else {
            return WuMindAxisAuditResult(didCross180Axis: false)
        }

        // Reflect currentRig across the line passing through actor A along (vx, vy)
        let t = ((currentRig.x - a.x) * vx + (currentRig.y - a.y) * vy) / lenSq
        let projX = a.x + t * vx
        let projY = a.y + t * vy
        let mirX = max(0.05, min(0.95, 2.0 * projX - currentRig.x))
        let mirY = max(0.05, min(0.95, 2.0 * projY - currentRig.y))

        return WuMindAxisAuditResult(
            didCross180Axis: true,
            warning: "机位「\(currentRig.label)」已越过「\(a.actorName)–\(b.actorName)」180° 轴线，剪辑易跳轴",
            suggestedMirroredX: mirX,
            suggestedMirroredY: mirY
        )
    }

    /// Compiles deterministic screen-left/center/right, depth, lighting, and prop directives from the 2.5D stage map.
    public static func compileStageBlockingPrompt(
        stageMap: WuMindSceneStageMap,
        cameraRig: WuMindStageCameraRig?,
        appearingActorNames: [String]
    ) -> String {
        guard !stageMap.actors.isEmpty else { return "" }
        let cam = cameraRig ?? stageMap.cameraRigs.first ?? WuMindStageCameraRig()
        let fx = cam.lookAtX - cam.x
        let fy = cam.lookAtY - cam.y
        let flen = max(0.001, hypot(fx, fy))
        let fwdX = fx / flen
        let fwdY = fy / flen
        // Screen right vector (90° clockwise from forward in top-down screen-y-down room coords)
        let rightX = -fwdY
        let rightY = fwdX

        let filteredActors: [WuMindStageActorPlacement] = {
            if appearingActorNames.isEmpty { return stageMap.actors }
            let set = Set(appearingActorNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            let matched = stageMap.actors.filter { set.contains($0.actorName) }
            return matched.isEmpty ? stageMap.actors : matched
        }()

        let actorNotes = filteredActors.map { actor -> String in
            let dx = actor.x - cam.x
            let dy = actor.y - cam.y
            let lateral = dx * rightX + dy * rightY
            let depth = dx * fwdX + dy * fwdY
            let posLabel = lateral < -0.10 ? "画左" : (lateral > 0.10 ? "画右" : "画中")
            let depthLabel = depth < 0.35 ? "前景" : (depth > 0.65 ? "远景" : "中景")
            return "「\(actor.actorName)」位于\(posLabel)\(depthLabel)（\(actor.heightTier.rawValue)）"
        }.joined(separator: "；")

        var parts = [
            "虚拟摄影棚机位：\(cam.lensMM)mm \(cam.anglePreset.promptTag)",
            "空间站位：\(actorNotes)"
        ]
        if !stageMap.props.isEmpty {
            let propText = stageMap.props.map { p in
                if let holder = p.holderActorName { return "\(p.name)由「\(holder)」持有" }
                return "\(p.name)固定于场景中"
            }.joined(separator: "、")
            parts.append("道具定位：\(propText)")
        }
        parts.append("布光：主光\(Int(stageMap.keyLightDegrees))°·\(stageMap.lightingMood)")
        return parts.joined(separator: "；") + "。"
    }

    // MARK: 2. 人物表演控制器

    /// Automatically fills subtle listening/reaction cues for silent on-screen actors so nobody stands frozen or lip-bleeds.
    public static func ensureReactionCuesForSilentActors(
        shot: WuMindDramaShot,
        characters: [WuMindDramaCharacter]
    ) -> [WuMindPerformanceCue] {
        var result = shot.performanceCues
        let existingActors = Set(result.map(\.actorName))
        let speakerName = characters.first(where: { $0.id == shot.characterID })?.name ?? ""
        let castIDs = shot.appearingCharacterIDs.isEmpty
            ? (shot.characterID.map { [$0] } ?? [])
            : shot.appearingCharacterIDs
        let castMembers = castIDs.compactMap { id in characters.first(where: { $0.id == id }) }

        if !speakerName.isEmpty && !existingActors.contains(speakerName) && !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expr: WuMindFacialExpression = shot.emotionTone.contains("怒") ? .furious
                : (shot.emotionTone.contains("冷") ? .smirk
                    : (shot.emotionTone.contains("泪") || shot.emotionTone.contains("哭") ? .tearful : .composed))
            result.append(WuMindPerformanceCue(
                actorName: speakerName,
                startSeconds: 0.0,
                endSeconds: max(1.5, shot.durationSeconds),
                expression: expr,
                gaze: .cameraRight,
                posture: .upright,
                actionNote: shot.actionBeat.isEmpty ? "自然开口完成台词" : shot.actionBeat,
                isSpeaking: true
            ))
        }

        for member in castMembers where member.name != speakerName && !existingActors.contains(member.name) {
            result.append(WuMindPerformanceCue(
                actorName: member.name,
                startSeconds: 0.0,
                endSeconds: max(1.5, shot.durationSeconds),
                expression: .neutral,
                gaze: .atSpeaker,
                posture: .upright,
                actionNote: "全程闭口倾听，保持自然微表情与呼吸反应",
                isSpeaking: false
            ))
        }
        return result.sorted { ($0.startSeconds, $0.isSpeaking ? 0 : 1) < ($1.startSeconds, $1.isSpeaking ? 0 : 1) }
    }

    public static func compilePerformanceDirectionPrompt(cues: [WuMindPerformanceCue]) -> String {
        guard !cues.isEmpty else { return "" }
        let items = cues.sorted { $0.startSeconds < $1.startSeconds }.map { c in
            let speakFlag = c.isSpeaking ? "开口" : "闭口反应"
            let note = c.actionNote.isEmpty ? "" : "，\(c.actionNote)"
            return "[\(String(format: "%.1f-%.1fs", c.startSeconds, c.endSeconds))]「\(c.actorName)」(\(speakFlag))：表情=\(c.expression.rawValue)，眼神=\(c.gaze.rawValue)，姿态=\(c.posture.rawValue)\(note)"
        }.joined(separator: "；")
        return "【分角色表演时间轴】\(items)。"
    }

    // MARK: 3. 剧情状态追踪系统（Story Bible）

    public static func auditLoreConsistency(project: WuMindShortDramaProject) -> [WuMindLoreConflict] {
        var conflicts: [WuMindLoreConflict] = []
        let bible = project.storyBible

        // 1) Deceased characters appearing outside flashbacks
        for lore in bible.characters where lore.status == .dead {
            guard !lore.actorName.isEmpty else { continue }
            for (idx, shot) in project.shots.enumerated() {
                if WuMindShortDramaEngine.isFlashbackShot(shot) { continue }
                let castNames = WuMindShortDramaEngine.appearingCharacters(in: shot, project: project).map(\.name)
                if castNames.contains(lore.actorName) {
                    conflicts.append(WuMindLoreConflict(
                        severity: .error,
                        shotIndex: idx,
                        title: "已故角色穿帮出场",
                        detail: "第 \(idx + 1) 镜「\(shot.title)」非回忆镜头出现了已故角色「\(lore.actorName)」。",
                        suggestion: "标记为回忆闪回（sceneGroup 含「回忆」）或移出本镜演员。"
                    ))
                }
            }
        }

        // 2) Hidden secrets leaked in dialogue by unauthorized speakers
        for lore in bible.characters {
            for secret in lore.hiddenSecrets where secret.count >= 4 {
                let keyword = String(secret.prefix(6))
                for (idx, shot) in project.shots.enumerated() {
                    let speaker = project.character(for: shot)?.name ?? ""
                    guard !speaker.isEmpty && speaker != lore.actorName else { continue }
                    if shot.dialogue.contains(keyword) {
                        conflicts.append(WuMindLoreConflict(
                            severity: .warning,
                            shotIndex: idx,
                            title: "秘密情报提前泄露",
                            detail: "第 \(idx + 1) 镜「\(speaker)」台词提及「\(lore.actorName)」的隐藏秘密「\(secret)」。",
                            suggestion: "请核对「\(speaker)」是否已在前序剧情中得知该情报。"
                        ))
                    }
                }
            }
        }

        // 3) Prop ownership contradiction
        for prop in bible.props where prop.propName.count >= 2 && !prop.ownerActorName.isEmpty {
            for (idx, shot) in project.shots.enumerated() {
                let speaker = project.character(for: shot)?.name ?? ""
                guard !speaker.isEmpty && speaker != prop.ownerActorName else { continue }
                let text = shot.actionBeat + " " + shot.visualPrompt
                if text.contains(prop.propName) && (text.contains("掏出") || text.contains("取出") || text.contains("握着") || text.contains("拔出")) {
                    conflicts.append(WuMindLoreConflict(
                        severity: .warning,
                        shotIndex: idx,
                        title: "道具归属疑似冲突",
                        detail: "「\(prop.propName)」当前登记归属「\(prop.ownerActorName)」，但第 \(idx + 1) 镜由「\(speaker)」取出或持有。",
                        suggestion: "确认剧情已交代道具转交，或更新剧情账本归属。"
                    ))
                }
            }
        }

        // 4) Unresolved foreshadows reminder
        let unresolved = bible.foreshadows.filter { !$0.isResolved && project.episodeNumber >= $0.introducedEpisode + 2 }
        for f in unresolved {
            conflicts.append(WuMindLoreConflict(
                severity: .warning,
                shotIndex: nil,
                title: "跨集伏笔待回收",
                detail: "第 \(f.introducedEpisode) 集埋下的伏笔「\(f.title)」尚未回收。",
                suggestion: "可在本集高潮或结尾推进该伏笔。"
            ))
        }

        return conflicts
    }

    public static func storyBiblePromptContext(for project: WuMindShortDramaProject) -> String {
        let bible = project.storyBible
        var lines: [String] = []
        if !bible.timelineSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("- 时间线：\(bible.timelineSummary)")
        }
        if !bible.characters.isEmpty {
            let charLines = bible.characters.map { c in
                var bits = ["\(c.actorName)(\(c.status.rawValue))"]
                if !c.location.isEmpty { bits.append("位置:\(c.location)") }
                if !c.relationshipsSummary.isEmpty { bits.append("关系:\(c.relationshipsSummary)") }
                if !c.hiddenSecrets.isEmpty { bits.append("秘密:\(c.hiddenSecrets.joined(separator: "/"))") }
                return bits.joined(separator: "，")
            }.joined(separator: "；")
            lines.append("- 角色事实账本（严禁违背生死/关系/秘密）：\(charLines)")
        }
        if !bible.props.isEmpty {
            let propLines = bible.props.map { "\($0.propName)→\($0.ownerActorName)(\($0.conditionNote))" }.joined(separator: "；")
            lines.append("- 关键道具归属：\(propLines)")
        }
        let openForeshadows = bible.foreshadows.filter { !$0.isResolved }
        if !openForeshadows.isEmpty {
            lines.append("- 待回收伏笔：\(openForeshadows.map(\.title).joined(separator: "、"))")
        }
        return lines.isEmpty ? "" : "【连续剧 Story Bible 铁律】\n" + lines.joined(separator: "\n")
    }

    // MARK: 4. 成本感知智能导演 & 每秒合格成片成本排行榜

    public static func classifySceneCategory(
        for shot: WuMindDramaShot,
        project: WuMindShortDramaProject
    ) -> WuMindSceneCategory {
        let combined = "\(shot.title) \(shot.actionBeat) \(shot.visualPrompt) \(shot.dialogue)"
        let castCount = max(shot.appearingCharacterIDs.count, shot.characterID == nil ? 0 : 1)
        if combined.contains("拔剑") || combined.contains("冲") || combined.contains("打") || combined.contains("逃") || combined.contains("追") || combined.contains("摔") {
            return .actionMotion
        }
        if castCount >= 2 || shot.dialogueBeats.count >= 2 {
            return .multiDialogue
        }
        if project.genre == .ancient || combined.contains("金殿") || combined.contains("陛下") || combined.contains("丞相") || combined.contains("圣旨") {
            return .periodCostume
        }
        if project.genre == .romance || combined.contains("心动") || combined.contains("拥抱") || combined.contains("牵手") {
            return .romance
        }
        if shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (shot.cameraFraming == .wide || shot.cameraFraming == .medium) {
            return .establishing
        }
        return .emotionalCloseup
    }

    public static func recommendShotRouting(
        for project: WuMindShortDramaProject,
        availableModels: [WuMindCandidateVideoModelSpec],
        leaderboard: [WuMindModelQualityRecord],
        budgetCapYuan: Double? = nil
    ) -> [WuMindShotRoutingDecision] {
        guard !availableModels.isEmpty else { return [] }
        var scenePrimaryModel: [String: String] = [:]
        var decisions: [WuMindShotRoutingDecision] = []

        for shot in project.shots {
            let category = classifySceneCategory(for: shot, project: project)
            let sceneKey = WuMindShortDramaEngine.normalizedSceneGroup(for: shot)
            let castCount = max(shot.appearingCharacterIDs.count, shot.characterID == nil ? 0 : 1)
            let isComplex = category == .actionMotion || category == .multiDialogue || castCount >= 2 || shot.storyBeatTag.contains("高潮") || shot.storyBeatTag.contains("反转")
            let targetRes: WuMindDramaResolution = isComplex ? .hd720 : (project.resolution == .fhd1080 ? .fhd1080 : .hd720)

            var ranked: [(model: WuMindCandidateVideoModelSpec, billedSec: Int, rawCost: Double, effCost: Double, passRate: Double)] = []
            for model in availableModels {
                let billedSec = WuMindShortDramaEngine.recommendedGenerationDuration(for: shot, allowedDurations: model.allowedDurations)
                let unitPrice = model.pricePerSecond(for: targetRes)
                let rawCost = Double(billedSec) * unitPrice
                let stat = leaderboard.first(where: { $0.modelID == model.modelID && $0.sceneCategory == category })
                let passRate: Double = {
                    if let stat { return stat.effectivePassRate }
                    if isComplex && !model.supportsInputReference { return 0.45 }
                    if category == .multiDialogue && !model.supportsNativeAudio { return 0.55 }
                    return isComplex ? 0.72 : 0.85
                }()
                let effCost = rawCost / max(0.25, passRate)
                let sceneContinuityBonus = (scenePrimaryModel[sceneKey] == model.modelID) ? 0.92 : 1.0
                ranked.append((model, billedSec, rawCost, effCost * sceneContinuityBonus, passRate))
            }

            ranked.sort { $0.effCost < $1.effCost }
            guard let best = ranked.first else { continue }
            scenePrimaryModel[sceneKey] = best.model.modelID

            let finalRes: WuMindDramaResolution = {
                if let cap = budgetCapYuan, cap > 0, best.rawCost > cap / Double(max(1, project.shots.count)) {
                    return .hd720
                }
                return targetRes
            }()

            let rationale = "\(category.rawValue) · 预估合格率 \(Int((best.passRate * 100).rounded()))% · 有效成本 ¥\(String(format: "%.2f", best.effCost))"
            decisions.append(WuMindShotRoutingDecision(
                shotID: shot.id,
                sceneCategory: category,
                recommendedModelID: best.model.modelID,
                recommendedResolution: finalRes,
                recommendedDurationSeconds: best.billedSec,
                rawEstimatedYuan: best.rawCost,
                effectiveQualifiedYuan: best.effCost,
                rationale: rationale
            ))
        }
        return decisions
    }

    // MARK: 4b. 跨模型拍摄指令编译器

    public static func compileModelInstruction(
        shot: WuMindDramaShot,
        project: WuMindShortDramaProject,
        modelID: String,
        resolution: WuMindDramaResolution,
        durationSeconds: Int,
        requiresV2V: Bool = false,
        requiresRegionMask: Bool = false,
        klingOfficialDirect: Bool = false
    ) -> WuMindCompiledModelInstruction {
        let lower = modelID.lowercased()
        let family: String
        let allowedDurations: [Int]
        let maxRefs: Int
        let supportsAudio: Bool
        let supportsV2V: Bool
        let supportsRegionMask: Bool

        if lower.contains("kling") {
            family = "kling"
            allowedDurations = [5, 10]
            maxRefs = 4
            supportsAudio = true
            supportsV2V = true
            supportsRegionMask = klingOfficialDirect
        } else if lower.contains("seedance") || lower.contains("doubao") || lower.contains("jimeng") {
            family = "seedance"
            allowedDurations = [4, 5, 6, 8, 10, 12]
            maxRefs = lower.contains("1-0-fast") ? 2 : 3
            supportsAudio = !lower.contains("1-0-fast")
            supportsV2V = false
            supportsRegionMask = false
        } else if lower.contains("wan") {
            family = "wan"
            allowedDurations = [5, 10]
            maxRefs = 1 // First-frame only prevents Wan Janus two-head conflict
            supportsAudio = true
            supportsV2V = false
            supportsRegionMask = false
        } else {
            family = "veo"
            allowedDurations = [4, 6, 8]
            maxRefs = 3
            supportsAudio = true
            supportsV2V = false
            supportsRegionMask = false
        }

        var warnings: [String] = []
        var blockingErrors: [String] = []

        if requiresV2V && !supportsV2V {
            blockingErrors.append("当前模型「\(modelID)」不支持实拍 V2V 驱动，请切换可灵系列模型。")
        }
        if requiresRegionMask && !supportsRegionMask {
            blockingErrors.append("当前通道不支持视频内框选局部编辑（需启用可灵官方直连）。")
        }

        let snappedDuration = allowedDurations.min(by: { abs($0 - durationSeconds) < abs($1 - durationSeconds) }) ?? durationSeconds
        if snappedDuration != durationSeconds {
            warnings.append("时长 \(durationSeconds)s 已自动对齐「\(family)」合法档位 \(snappedDuration)s。")
        }
        if maxRefs == 1 && shot.appearingCharacterIDs.count >= 2 {
            warnings.append("「\(family)」建议仅传合成首帧锁脸，避免多图参考产生双面头伪影。")
        }

        let character = project.character(for: shot)
        let cast = WuMindShortDramaEngine.appearingCharacters(in: shot, project: project)
        var prompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: character,
            project: project,
            hasReferenceImage: shot.keyframeImageBase64 != nil,
            hasLastFrame: shot.endKeyframeImageBase64 != nil,
            requestNativeAudio: supportsAudio,
            targetDurationSeconds: Double(snappedDuration),
            appearingCharacters: cast
        )

        // Append provider-specific camera / syntax tuning
        if family == "kling" {
            prompt += " [Kling语法：自然物理惯性，人物面部稳定，无畸变多头]"
        } else if family == "seedance" {
            prompt += " [Seedance语法：保持高一致性镜头连续性与中文口型清晰同步]"
        } else if family == "wan" {
            prompt += " [Wan语法：严格单人或清晰分立人物轮廓，严禁前后双脸融合]"
        } else if family == "veo" {
            prompt += " [Veo语法：电影级自然布光与连贯运动轨迹]"
        }

        return WuMindCompiledModelInstruction(
            modelID: modelID,
            providerFamily: family,
            compiledPrompt: prompt,
            validatedDurationSeconds: snappedDuration,
            validatedMaxRefs: maxRefs,
            supportsNativeAudio: supportsAudio,
            supportsV2V: supportsV2V,
            supportsRegionMaskEdit: supportsRegionMask,
            warnings: warnings,
            blockingErrors: blockingErrors
        )
    }

    // MARK: 5. 非破坏性变更影响分析 & 分级局部修复

    public static func analyzeScriptEditImpact(
        oldShot: WuMindDramaShot,
        newShot: WuMindDramaShot,
        project: WuMindShortDramaProject,
        modelYuanPerSec: Double = 0.85
    ) -> WuMindRepairComparison {
        let reshootCost = max(2.0, Double(Int(newShot.durationSeconds.rounded())) * modelYuanPerSec)
        var impacts: [WuMindChangeImpactItem] = []

        let subChanged = oldShot.subtitleText != newShot.subtitleText
        let dialogueChanged = oldShot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines) != newShot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        let visualChanged = oldShot.visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines) != newShot.visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionChanged = oldShot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines) != newShot.actionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
        let sceneChanged = oldShot.sceneGroup != newShot.sceneGroup || oldShot.sceneSetting != newShot.sceneSetting
        let blockingChanged = oldShot.cameraRig != newShot.cameraRig || oldShot.cameraBlockingNote != newShot.cameraBlockingNote

        if visualChanged || actionChanged || sceneChanged || blockingChanged {
            impacts.append(WuMindChangeImpactItem(
                scope: "画面与调度",
                description: "景别、动作或场景发生变化，需要重绘首帧并重拍本镜。",
                repairLevel: .fullShotReshoot,
                estimatedCostYuan: reshootCost
            ))
            return WuMindRepairComparison(
                recommendedLevel: .fullShotReshoot,
                localRepairCostYuan: reshootCost,
                fullReshootCostYuan: reshootCost,
                savingsYuan: 0,
                impacts: impacts,
                summary: "检测到画面/动作变更，建议整镜重拍（约 ¥\(String(format: "%.2f", reshootCost))）。"
            )
        }

        if dialogueChanged {
            let dubCost = 0.15
            impacts.append(WuMindChangeImpactItem(
                scope: "配音与口型",
                description: "仅台词变更，画面无需重拍；优先使用独立配音 + 字幕更新。",
                repairLevel: .audioAndLipSync,
                estimatedCostYuan: dubCost
            ))
            let savings = max(0, reshootCost - dubCost)
            return WuMindRepairComparison(
                recommendedLevel: .audioAndLipSync,
                localRepairCostYuan: dubCost,
                fullReshootCostYuan: reshootCost,
                savingsYuan: savings,
                impacts: impacts,
                summary: "只需重配音轨与字幕（约 ¥\(String(format: "%.2f", dubCost))），比整镜重拍省 ¥\(String(format: "%.2f", savings))。"
            )
        }

        if subChanged {
            impacts.append(WuMindChangeImpactItem(
                scope: "字幕层",
                description: "仅字幕文本变动，零费用秒级更新成片字幕。",
                repairLevel: .subtitleOnly,
                estimatedCostYuan: 0
            ))
            return WuMindRepairComparison(
                recommendedLevel: .subtitleOnly,
                localRepairCostYuan: 0,
                fullReshootCostYuan: reshootCost,
                savingsYuan: reshootCost,
                impacts: impacts,
                summary: "仅修字幕（¥0），比整镜重拍省 ¥\(String(format: "%.2f", reshootCost))。"
            )
        }

        impacts.append(WuMindChangeImpactItem(
            scope: "无破坏变动",
            description: "当前未改动影响成片的实质内容，已保留现有素材。",
            repairLevel: .colorGradeOnly,
            estimatedCostYuan: 0
        ))
        return WuMindRepairComparison(
            recommendedLevel: .colorGradeOnly,
            localRepairCostYuan: 0,
            fullReshootCostYuan: reshootCost,
            savingsYuan: reshootCost,
            impacts: impacts,
            summary: "现有成片可直接复用（¥0）。"
        )
    }

    // MARK: 6. 智能导演多风格剪辑（零重拍费）

    public static func applyDirectorCutStyle(
        _ style: WuMindDirectorCutStyle,
        to project: WuMindShortDramaProject
    ) -> WuMindShortDramaProject {
        var next = project
        next.activeDirectorCutStyle = style
        switch style {
        case .original:
            next.transitionStyle = .smartAuto
            for i in next.shots.indices {
                next.shots[i].userDidCustomTrim = false
                next.shots[i].trimStartSeconds = 0
                next.shots[i].trimEndSeconds = next.shots[i].effectiveClipDuration
            }
        case .suspenseSlow:
            next.transitionStyle = .crossDissolve
            next.postGradePreset = .noirSuspense
            next.bgmTrackPreset = .suspensePulse
            next.bgmVolume = 0.34
            for i in next.shots.indices {
                next.shots[i].userDidCustomTrim = false
                next.shots[i].transitionToNext = .crossDissolve
            }
        case .fastHook:
            next.transitionStyle = .hardCut
            next.postGradePreset = .crispModern
            next.bgmTrackPreset = .urbanCinema
            for i in next.shots.indices {
                let dur = next.shots[i].effectiveClipDuration
                if dur > 4.2 {
                    next.shots[i].userDidCustomTrim = true
                    next.shots[i].trimStartSeconds = 0.25
                    next.shots[i].trimEndSeconds = max(2.2, dur - 0.55)
                }
                next.shots[i].transitionToNext = .hardCut
            }
        case .sweetRomance:
            next.transitionStyle = .crossDissolve
            next.postGradePreset = .warmRomance
            next.bgmTrackPreset = .warmAcoustic
            next.bgmVolume = 0.28
            for i in next.shots.indices {
                next.shots[i].userDidCustomTrim = false
                next.shots[i].transitionToNext = (i % 2 == 0) ? .crossDissolve : .smartAuto
            }
        }
        next.updatedAt = Date()
        return next
    }

    // MARK: 7. 自然语言导演台

    public static func parseNLDirectorCommand(
        _ instruction: String,
        project: WuMindShortDramaProject
    ) -> WuMindNLDirectorCommandPlan {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var actions: [WuMindNLDirectorAction] = []
        var affected: [Int] = []
        var repairLevel: WuMindRepairLevel = .subtitleOnly
        var estCost = 0.0
        var summaries: [String] = []

        func extractShotIndex(from text: String) -> Int? {
            let pattern = #"第\s*(\d+)\s*[镜个条]"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text),
               let num = Int(text[r]), num >= 1, num <= project.shots.count {
                return num - 1
            }
            for (idx, shot) in project.shots.enumerated() {
                if !shot.title.isEmpty && text.contains(shot.title) { return idx }
                if let name = project.character(for: shot)?.name, !name.isEmpty, text.contains(name) {
                    return idx
                }
            }
            return nil
        }

        func extractDoubleSeconds(from text: String) -> Double? {
            let pattern = #"(\d+(?:\.\d+)?)\s*秒"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text) {
                return Double(text[r])
            }
            return nil
        }

        // Swap two shots
        if trimmed.contains("调换") || trimmed.contains("交换") {
            let pattern = #"第\s*(\d+)\s*镜.*?第\s*(\d+)\s*镜"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let r1 = Range(m.range(at: 1), in: trimmed),
               let r2 = Range(m.range(at: 2), in: trimmed),
               let i1 = Int(trimmed[r1]), let i2 = Int(trimmed[r2]),
               i1 >= 1, i2 >= 1, i1 <= project.shots.count, i2 <= project.shots.count, i1 != i2 {
                actions.append(.swapShots(indexA: i1 - 1, indexB: i2 - 1))
                affected.append(contentsOf: [i1 - 1, i2 - 1])
                summaries.append("调换第 \(i1) 镜与第 \(i2) 镜顺序")
            }
        }

        // Cut style switch
        if trimmed.contains("悬疑") && (trimmed.contains("版") || trimmed.contains("剪")) {
            actions.append(.switchCutStyle(style: .suspenseSlow))
            summaries.append("切换为「悬疑慢燃」导演剪辑版")
        } else if trimmed.contains("快节奏") || trimmed.contains("爽剧") || trimmed.contains("快切") {
            actions.append(.switchCutStyle(style: .fastHook))
            summaries.append("切换为「爽剧快切」导演剪辑版")
        } else if trimmed.contains("甜宠") && (trimmed.contains("版") || trimmed.contains("剪")) {
            actions.append(.switchCutStyle(style: .sweetRomance))
            summaries.append("切换为「甜宠情绪」导演剪辑版")
        }

        // Post grade switch
        if trimmed.contains("暗黑") || trimmed.contains("冷峻") {
            actions.append(.switchPostGrade(preset: .noirSuspense))
            repairLevel = .colorGradeOnly
            summaries.append("后期调色切换为「冷峻悬疑」")
        } else if trimmed.contains("金青") || trimmed.contains("古风调色") {
            actions.append(.switchPostGrade(preset: .palaceGoldTeal))
            repairLevel = .colorGradeOnly
            summaries.append("后期调色切换为「古装金青」")
        } else if trimmed.contains("暖色") || trimmed.contains("暖金") {
            actions.append(.switchPostGrade(preset: .warmRomance))
            repairLevel = .colorGradeOnly
            summaries.append("后期调色切换为「暖金甜宠」")
        }

        // Dialogue edit
        if let idx = extractShotIndex(from: trimmed),
           (trimmed.contains("改为") || trimmed.contains("改成")) {
            let parts = trimmed.components(separatedBy: trimmed.contains("改为") ? "改为" : "改成")
            if let rawNew = parts.last?.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”「」。；;")), !rawNew.isEmpty {
                actions.append(.updateDialogue(shotIndex: idx, newDialogue: rawNew))
                affected.append(idx)
                repairLevel = .audioAndLipSync
                estCost += 0.15
                summaries.append("第 \(idx + 1) 镜台词改为「\(rawNew)」")
            }
        }

        // Extend / hold reaction longer
        if (trimmed.contains("保留") || trimmed.contains("延长") || trimmed.contains("多留") || trimmed.contains("慢")),
           let idx = extractShotIndex(from: trimmed) {
            let delta = extractDoubleSeconds(from: trimmed) ?? 1.5
            actions.append(.extendShot(shotIndex: idx, deltaSeconds: delta))
            affected.append(idx)
            summaries.append("第 \(idx + 1) 镜延长保留 \(String(format: "%.1f", delta)) 秒")
        }

        // Reshoot flag
        if (trimmed.contains("重拍") || trimmed.contains("重新生成")),
           let idx = extractShotIndex(from: trimmed) {
            actions.append(.flagShotForReshoot(shotIndex: idx, note: trimmed))
            affected.append(idx)
            repairLevel = .fullShotReshoot
            estCost += project.shots[idx].durationSeconds * 0.85
            summaries.append("标记第 \(idx + 1) 镜待重拍")
        }

        if actions.isEmpty {
            summaries.append("未直接命中快捷指令，可点击「AI 智能理解」解析复杂改片意图")
        }

        return WuMindNLDirectorCommandPlan(
            originalInstruction: trimmed,
            summary: summaries.joined(separator: "；"),
            repairLevel: repairLevel,
            estimatedCostYuan: estCost,
            actions: actions,
            affectedShotIndices: Array(Set(affected)).sorted()
        )
    }

    public static func applyNLDirectorCommand(
        _ plan: WuMindNLDirectorCommandPlan,
        to project: WuMindShortDramaProject
    ) -> WuMindShortDramaProject {
        var next = project
        for action in plan.actions {
            switch action {
            case .extendShot(let idx, let delta):
                guard next.shots.indices.contains(idx) else { continue }
                let newDur = min(30.0, next.shots[idx].durationSeconds + max(0.5, delta))
                next.shots[idx].durationSeconds = newDur
                next.shots[idx].trimEndSeconds = max(next.shots[idx].trimStartSeconds + 1.0, min(newDur, next.shots[idx].trimEndSeconds + delta))
            case .trimShot(let idx, let start, let end):
                guard next.shots.indices.contains(idx) else { continue }
                let s = start ?? next.shots[idx].trimStartSeconds
                let e = end ?? next.shots[idx].trimEndSeconds
                next = WuMindShortDramaEngine.updateTrim(project: next, shotID: next.shots[idx].id, trimStart: s, trimEnd: e)
            case .updateDialogue(let idx, let newDialogue):
                guard next.shots.indices.contains(idx) else { continue }
                next.shots[idx].dialogue = newDialogue
                next.shots[idx].subtitleText = newDialogue
            case .swapShots(let a, let b):
                guard next.shots.indices.contains(a), next.shots.indices.contains(b) else { continue }
                next.shots.swapAt(a, b)
            case .switchCutStyle(let style):
                next = applyDirectorCutStyle(style, to: next)
            case .switchPostGrade(let preset):
                next.postGradePreset = preset
            case .flagShotForReshoot(let idx, let note):
                guard next.shots.indices.contains(idx) else { continue }
                next.shots[idx].isLocked = false
                next.shots[idx].qaReport = WuMindShotQAReport(
                    status: .warning,
                    score: 55,
                    issues: ["导演指令待重拍：\(note)"],
                    checkedAt: Date()
                )
            }
        }
        next.updatedAt = Date()
        return next
    }

    // MARK: 8. 跨集素材语义检索

    public static func searchSeriesAssets(
        query: String,
        across projects: [WuMindShortDramaProject]
    ) -> [WuMindAssetSearchHit] {
        let tokens = query
            .lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 1 }
        let rawQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rawQuery.isEmpty else { return [] }

        var hits: [WuMindAssetSearchHit] = []
        for proj in projects {
            for (idx, shot) in proj.shots.enumerated() {
                let speaker = proj.character(for: shot)?.name ?? ""
                let haystack: [(label: String, text: String, weight: Int)] = [
                    ("标题", shot.title.lowercased(), 4),
                    ("角色", speaker.lowercased(), 5),
                    ("台词", shot.dialogue.lowercased(), 5),
                    ("情绪", shot.emotionTone.lowercased(), 4),
                    ("动作", shot.actionBeat.lowercased(), 3),
                    ("画面", shot.visualPrompt.lowercased(), 2),
                    ("场次", shot.sceneGroup.lowercased(), 2)
                ]
                var score = 0
                var reasons: [String] = []
                for field in haystack {
                    if field.text.contains(rawQuery) {
                        score += field.weight * 3
                        reasons.append("命中\(field.label)")
                    } else {
                        for t in tokens where t.count >= 2 && field.text.contains(t) {
                            score += field.weight
                            if !reasons.contains("命中\(field.label)") {
                                reasons.append("命中\(field.label)")
                            }
                        }
                    }
                }
                guard score > 0 else { continue }
                if shot.isRendered { score += 2 }
                hits.append(WuMindAssetSearchHit(
                    projectID: proj.id,
                    projectTitle: proj.title,
                    episodeNumber: proj.episodeNumber,
                    shotID: shot.id,
                    shotIndex: idx,
                    shotTitle: shot.title,
                    dialogue: shot.dialogue,
                    durationSeconds: shot.effectiveExportDuration,
                    score: score,
                    matchedReasons: reasons,
                    takeFileName: shot.activeTake?.videoFilename
                ))
            }
        }
        return hits.sorted { $0.score > $1.score }
    }

    // MARK: 9. 跨设备专业工程导出（FCPXML 1.10 & Universal JSON）

    public static func exportFCPXML(
        project: WuMindShortDramaProject,
        mediaDirectoryName: String = "media"
    ) -> String {
        func escapeXML(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let px = project.resolution.pixelSize(for: project.aspectRatio)
        var resources = ""
        var spineClips = ""
        var frames = 0

        for (idx, shot) in project.shots.enumerated() {
            let full = shot.effectiveClipDuration
            guard full.isFinite, full < 86400 else { continue }
            let dur = Int((shot.effectiveExportDuration * 30).rounded())
            let title = escapeXML("第\(idx + 1)镜·\(shot.title)")
            defer { frames += dur }
            guard let fileName = shot.activeTake?.videoFilename else {
                spineClips += "            <gap name=\"\(title)\" offset=\"\(frames)/30s\" duration=\"\(dur)/30s\"/>\n"
                continue
            }
            let fullFrames = Int((full * 30).rounded())
            let start = shot.userDidCustomTrim ? max(0, min(full - 1, shot.trimStartSeconds)) : 0
            let first = min(fullFrames - dur, Int((start * 30).rounded()))
            let resID = "r\(idx + 2)"
            let path = escapeXML(mediaDirectoryName + "/" + fileName)
            resources += "    <asset id=\"\(resID)\" name=\"\(escapeXML(shot.title))\" start=\"0s\" duration=\"\(fullFrames)/30s\" hasVideo=\"1\" format=\"r1\"><media-rep kind=\"original-media\" src=\"\(path)\"/></asset>\n"
            spineClips += "            <asset-clip name=\"\(title)\" ref=\"\(resID)\" offset=\"\(frames)/30s\" start=\"\(first)/30s\" duration=\"\(dur)/30s\"/>\n"
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
          <resources>
            <format id="r1" name="YongFormat" frameDuration="1/30s" width="\(px.width)" height="\(px.height)"/>
        \(resources)  </resources>
          <library>
            <event name="\(escapeXML(project.seriesTitle))">
              <project name="\(escapeXML(project.title))">
                <sequence format="r1" duration="\(frames)/30s">
                  <spine>
        \(spineClips)          </spine>
                </sequence>
              </project>
            </event>
          </library>
        </fcpxml>
        """
    }

    public static func exportUniversalTimelineJSON(project: WuMindShortDramaProject) -> String {
        struct ExportClip: Encodable {
            let index: Int
            let title: String
            let fileName: String?
            let sourceStartSeconds: Double
            let sceneGroup: String
            let dialogue: String
            let startSeconds: Double
            let durationSeconds: Double
            let transition: String
        }
        struct ExportPayload: Encodable {
            let engine: String
            let title: String
            let episodeNumber: Int
            let aspectRatio: String
            let resolution: String
            let postGradePreset: String
            let cutStyle: String
            let targetLoudnessLUFS: Double
            let clips: [ExportClip]
        }
        var cursor = 0.0
        let clips = project.shots.enumerated().map { idx, shot -> ExportClip in
            let dur = shot.effectiveExportDuration
            defer { cursor += dur }
            return ExportClip(
                index: idx + 1,
                title: shot.title,
                fileName: shot.activeTake?.videoFilename,
                sourceStartSeconds: shot.userDidCustomTrim ? max(0, min(shot.effectiveClipDuration - 1, shot.trimStartSeconds)) : 0,
                sceneGroup: WuMindShortDramaEngine.normalizedSceneGroup(for: shot),
                dialogue: shot.dialogue,
                startSeconds: cursor,
                durationSeconds: dur,
                transition: (shot.transitionToNext ?? project.transitionStyle).rawValue
            )
        }
        let payload = ExportPayload(
            engine: "Yong-WuMind-Intelligence-v1",
            title: project.title,
            episodeNumber: project.episodeNumber,
            aspectRatio: project.aspectRatio.rawValue,
            resolution: project.resolution.rawValue,
            postGradePreset: project.postGradePreset.rawValue,
            cutStyle: project.activeDirectorCutStyle.rawValue,
            targetLoudnessLUFS: project.postGradePreset.targetLoudnessLUFS,
            clips: clips
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }
}
